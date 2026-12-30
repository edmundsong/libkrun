#!/usr/bin/env python3
"""Create a deterministic integrity manifest for libkrun TDX artifacts.

This records artifact hashes and structural checks. It is not a TDX quote or
an MRTD/RTMR measurement.
"""

import argparse
import gzip
import hashlib
import json
from pathlib import Path
import struct
import sys


EXPECTED_CPIO_ENTRIES = {
    "init": (0o100755, None),
    "init.krun": (0o100755, None),
    "bin/busybox": (0o100755, None),
    "bin/sh": (0o120777, None),
    "dev/console": (0o020600, (5, 1)),
    "dev/kmsg": (0o020600, (1, 11)),
    "dev/ttyS0": (0o020600, (4, 64)),
}
QBOOT_SIZE = 65536
ROOTFS_SIZE = 64 * 1024 * 1024
EXT4_SUPERBLOCK_MAGIC_OFFSET = 0x438
EXT4_SUPERBLOCK_MAGIC = b"\x53\xef"


class ManifestError(Exception):
    """Invalid TDX artifact input."""


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def artifact(path: Path) -> dict:
    if path.is_symlink() or not path.is_file():
        raise ManifestError(f"not a regular artifact file: {path}")
    return {"sha256": sha256(path), "size_bytes": path.stat().st_size}


def parse_newc(path: Path) -> dict[str, tuple[int, tuple[int, int]]]:
    try:
        archive = gzip.decompress(path.read_bytes())
    except (OSError, EOFError) as error:
        raise ManifestError("initramfs is not a valid gzip stream") from error

    entries = {}
    offset = 0
    while offset < len(archive):
        if archive[offset:offset + 6] != b"070701":
            raise ManifestError(f"invalid newc header at offset {offset}")
        header = archive[offset + 6:offset + 110]
        if len(header) != 104:
            raise ManifestError("truncated newc header")
        fields = [int(header[i:i + 8], 16) for i in range(0, 104, 8)]
        mode, filesize = fields[1], fields[6]
        rdev_major, rdev_minor, namesize = fields[9], fields[10], fields[11]
        name_start = offset + 110
        name_end = name_start + namesize
        if namesize < 1 or name_end > len(archive):
            raise ManifestError("invalid newc pathname length")
        raw_name = archive[name_start:name_end]
        if not raw_name.endswith(b"\0"):
            raise ManifestError("newc pathname is not NUL terminated")
        name = raw_name[:-1].decode("utf-8", errors="strict")
        data_start = (name_end + 3) & ~3
        data_end = data_start + filesize
        if data_end > len(archive):
            raise ManifestError(f"truncated newc entry: {name}")
        offset = (data_end + 3) & ~3
        if name.startswith("./"):
            name = name[2:]
        if name == "TRAILER!!!":
            break
        entries[name] = (mode, (rdev_major, rdev_minor))
    else:
        raise ManifestError("newc archive has no trailer")
    return entries


def validate_initramfs(path: Path) -> dict:
    entries = parse_newc(path)
    for name, (mode, device) in EXPECTED_CPIO_ENTRIES.items():
        if name not in entries:
            raise ManifestError(f"initramfs is missing required entry: {name}")
        actual_mode, actual_device = entries[name]
        if actual_mode != mode:
            raise ManifestError(
                f"initramfs entry {name} has mode {actual_mode:#o}; expected {mode:#o}")
        if device is not None and actual_device != device:
            raise ManifestError(
                f"initramfs device {name} is {actual_device}; expected {device}")
    return {"entry_count": len(entries), "required_entries": sorted(EXPECTED_CPIO_ENTRIES)}


def validate_rootfs(path: Path) -> dict:
    if path.stat().st_size != ROOTFS_SIZE:
        raise ManifestError(
            f"workload rootfs size is {path.stat().st_size}; expected {ROOTFS_SIZE}")
    with path.open("rb") as source:
        source.seek(EXT4_SUPERBLOCK_MAGIC_OFFSET)
        magic = source.read(2)
    if magic != EXT4_SUPERBLOCK_MAGIC:
        raise ManifestError(f"workload rootfs is not ext4: {path}")
    return {"format": "ext4", "size_bytes": ROOTFS_SIZE, "block_size_bytes": 4096}


def validate_elf(path: Path, expected_types: set[int]) -> dict:
    data = path.read_bytes()[:64]
    if len(data) < 64 or data[:4] != b"\x7fELF":
        raise ManifestError(f"not an ELF file: {path}")
    if data[4] != 2 or data[5] != 1:
        raise ManifestError(f"not a 64-bit little-endian ELF: {path}")
    e_type, e_machine = struct.unpack_from("<HH", data, 16)
    if e_machine != 62:
        raise ManifestError(f"not an x86-64 ELF file: {path}")
    if e_type not in expected_types:
        raise ManifestError(f"unexpected ELF type {e_type} for {path}")
    entry = struct.unpack_from("<Q", data, 24)[0]
    return {
        "format": "x86_64-elf",
        "elf_type": e_type,
        "entry_point": f"0x{entry:x}",
    }


def validate_layout(firmware: Path, layout_path: Path) -> dict:
    try:
        layout = json.loads(layout_path.read_text(encoding="utf-8"))
        payload_bytes = int(layout["Payload"], 16)
        image_bytes = int(layout["ImageSize"], 16)
    except (OSError, UnicodeError, json.JSONDecodeError, KeyError, TypeError, ValueError) as error:
        raise ManifestError("TD-Shim layout is invalid") from error
    if firmware.stat().st_size != image_bytes:
        raise ManifestError(
            f"TD-Shim size {firmware.stat().st_size} does not match layout ImageSize {image_bytes}")
    return {
        "image_size_bytes": image_bytes,
        "payload_size_bytes": payload_bytes,
    }


def build_manifest(args: argparse.Namespace) -> dict:
    if args.qboot.stat().st_size != QBOOT_SIZE:
        raise ManifestError(
            f"qboot size is {args.qboot.stat().st_size}; expected {QBOOT_SIZE}")
    libkrun_validation = validate_elf(args.libkrun, {3})
    libkrunfw_validation = validate_elf(args.libkrunfw, {3})
    kernel_validation = validate_elf(args.kernel, {2, 3})
    launch_tee_validation = validate_elf(args.launch_tee, {2, 3})
    initramfs_validation = validate_initramfs(args.initramfs)
    layout_validation = validate_layout(args.td_shim, args.layout)
    rootfs_validation = validate_rootfs(args.rootfs) if args.rootfs else None
    artifacts = {
        "libkrun_tdx_shared_object": artifact(args.libkrun),
        "libkrunfw_tdx_shared_object": artifact(args.libkrunfw),
        "linux_vmlinux": artifact(args.kernel),
        "initramfs_cpio_gzip": artifact(args.initramfs),
        "qboot_tdx_bios": artifact(args.qboot),
        "td_shim": artifact(args.td_shim),
        "launch_tee": artifact(args.launch_tee),
        "tee_config_noattest": artifact(args.config),
    }
    validation = {
        "libkrun_tdx": libkrun_validation,
        "libkrunfw_tdx": libkrunfw_validation,
        "linux_vmlinux": kernel_validation,
        "initramfs": initramfs_validation,
        "td_shim_layout": layout_validation,
        "launch_tee": launch_tee_validation,
    }
    if args.rootfs is not None:
        artifacts["workload_rootfs_ext4"] = artifact(args.rootfs)
        validation["workload_rootfs"] = rootfs_validation
    return {
        "schema": "org.libkrun.cc-build.tdx-artifact-manifest",
        "schema_version": 1,
        "scope": {
            "kind": "artifact-integrity-only",
            "tdx_measurements_included": False,
            "note": (
                "SHA-256 artifact digests are not MRTD/RTMR values. "
                "This manifest is not a quote, attestation, or launch-measurement prediction."
            ),
        },
        "artifacts": artifacts,
        "validation": validation,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--libkrun", type=Path, required=True)
    parser.add_argument("--libkrunfw", type=Path, required=True)
    parser.add_argument("--kernel", type=Path, required=True)
    parser.add_argument("--initramfs", type=Path, required=True)
    parser.add_argument("--rootfs", type=Path)
    parser.add_argument("--qboot", type=Path, required=True)
    parser.add_argument("--td-shim", type=Path, required=True)
    parser.add_argument("--layout", type=Path, required=True)
    parser.add_argument("--launch-tee", type=Path, required=True)
    parser.add_argument("--config", type=Path, required=True)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args(argv)

    try:
        result = build_manifest(args)
        encoded = json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n"
        if args.output:
            args.output.write_text(encoded, encoding="utf-8")
        else:
            sys.stdout.write(encoded)
    except (ManifestError, OSError, UnicodeError, ValueError) as error:
        parser.error(str(error))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
