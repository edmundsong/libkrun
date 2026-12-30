# Confidential-computing build guide for libkrun TDX

This directory contains the pinned Nix and mkosi build for libkrun's Intel TDX
artifacts, a hardware-gated boot smoke test, and a hardware-gated full
workload/TSI test.

The build produces:

1. `libkrun-tdx.so.2.0.0` and the `launch-tee` example;
1. a patched TDX Linux `vmlinux` and the `libkrunfw-tdx.so.6` bundle;
1. a TDX qboot image whose embedded kernel entry is derived from that
   `vmlinux`;
1. a deterministic mkosi-derived initramfs;
1. a TD-Shim TDVF image with a 32 MiB Linux payload section;
1. a combined artifact directory with an integrity manifest and hashes;
1. a static workload binary, a minimal ext4 root image, and a workload initramfs
   that mounts the root image and runs the TSI HTTP CONNECT check;
1. a second combined artifact directory and manifest for the workload guest.

> **Status: experimental; verified only in the environment described below.**
> The Nix artifact build, `nix flake check`, hardware TDX boot smoke tests, and
> full workload/TSI tests for both the TD-Shim and qboot paths passed here. This
> does not establish cross-host reproducibility or provide attestation. The
> manifest is integrity metadata only, not a model of MRTD/RTMR measurements.
> The boot smoke test proves only that the guest reached the marker; the
> workload test additionally proves root mount, a `HTTP/1.1 200 Connection
> established` TSI response, `TDX_SHIM_SMOKE_OK`, and workload exit status 0.

## Expected layout

```text
cc-build/
├── README.md
├── flake.nix
├── flake.lock
├── nix/
│   ├── initramfs.nix
│   ├── initramfs-workload.nix
│   ├── libkrun.nix
│   ├── libkrunfw.nix
│   ├── linux.nix
│   ├── mkosi-tools.nix
│   ├── qboot.nix
│   ├── rootfs.nix
│   ├── td-shim.nix
│   └── workload.nix
├── mkosi/
│   ├── mkosi.conf
│   └── mkosi.extra/
│       ├── init
│       ├── init.krun
│       ├── dev/.keep
│       ├── proc/.keep
│       └── sys/.keep
├── configs/
│   ├── linux-tdx.config
│   └── tdx-config-noattest.json
├── layouts/
│   └── td-shim-32m.json
├── inputs/
│   └── td-shim-Cargo.lock
├── scripts/
│   ├── create-tdx-artifact-manifest.py
│   ├── make-initramfs.py
│   ├── test-tdx.sh
│   └── test-tdx-workload.sh
├── workload/
│   ├── init.sh
│   └── tdx-simple.c
└── tdx-companion/
    ├── README.md
    ├── SHA256SUMS
    ├── patches/
    │   └── libkrun-linux-tdx-ioapic-vmcalls.patch
    └── qboot/
        └── tdx-bios.bin
```

## Build responsibilities

| Artifact | Owner | Notes |
| --- | --- | --- |
| `libkrun-tdx.so` and `launch-tee` | `nix/libkrun.nix` | Pinned libkrun source, Rust 1.99.1, `tdx`/`ffi` features |
| Linux `vmlinux` | `nix/linux.nix` | Pinned libkrun/linux tag, libkrunfw TDX config, IOAPIC patch applied |
| qboot TDX image | `nix/qboot.nix` | Stock qboot from pinned libkrunfw, entry derived from Nix `vmlinux` |
| Guest initramfs | `nix/initramfs.nix` + `mkosi/` | Deterministic newc cpio.gz with static BusyBox and marker init |
| Workload binary | `workload/tdx-simple.c` + `nix/workload.nix` | Static musl workload that requests the TSI HTTP CONNECT tunnel |
| Workload root image | `nix/rootfs.nix` | 64 MiB ext4 image containing `/bin/tdx-simple` |
| Workload initramfs | `nix/initramfs-workload.nix` | BusyBox init mounts `/dev/vda`, runs the workload, and keeps the VM alive |
| `libkrunfw-tdx.so.6` | `nix/libkrunfw.nix` | Bundles Nix kernel, qboot, and initramfs via `bin2cbundle.py` |
| TD-Shim image | `nix/td-shim.nix` | Pinned TD-Shim revision and 32 MiB payload layout |
| Boot artifacts | `flake.nix` | Installs boot files and runs the manifest validator |
| Workload artifacts | `flake.nix` | Installs workload bundle, root image, boot files, and manifest |
| Boot smoke test | `apps.test-tdx` | Hardware-gated TDX boot test using disposable raw images |
| Workload/TSI test | `apps.test-tdx-workload` | Hardware-gated TDX root-mount, workload, and TSI test |

The Nix build uses the pinned kernel configuration in `configs/`, the pinned
`tdx-companion` kernel patch, and a derived qboot entry so a rebuilt kernel does
not depend on a stale hard-coded qboot entry address. The configured static
virtio-MMIO command line assigns console IRQ 5, block IRQs 6 and 7, and vsock
IRQ 9, matching the runtime IRQ allocator (which reserves IRQ 8 for the RTC).

## Prerequisites

Artifact builds need:

- Linux on `x86_64`;
- Nix with flakes enabled;
- network access on the first build, unless the pinned inputs are already in the
  Nix store;
- enough disk space for the Nix inputs, kernel, Rust dependencies, and qboot.

A hardware TDX test additionally needs:

- Intel TDX-capable hardware and an initialized TDX module;
- a TDX-capable host kernel and `/dev/kvm` access;
- a reachable TSI proxy at `10.240.252.16:912` for the full workload test (the
  minimal boot marker test does not require it; the workload target is defined
  in `workload/tdx-simple.c`).

## Building with Nix

From the `cc-build` directory, once the flake files are tracked by Git (or use
`path:./cc-build --impure` before committing):

```bash
cd cc-build

# Inspect the locked build environment.
nix flake show

# Build the individual components.
nix build .#initramfs
nix build .#kernel
nix build .#qboot
nix build .#libkrun
nix build .#libkrunfw
nix build .#td-shim

# Build the workload binary, ext4 root image, and workload initramfs.
nix build .#workload
nix build .#workloadRootfs
nix build .#workloadInitramfs
nix build .#libkrunfw-workload

# Build the combined artifact directories and manifests.
nix build .#tdx-artifacts
nix build .#tdx-workload-artifacts

# Evaluate and build all declared checks.
nix flake check
```

If flakes are not enabled in `nix.conf`, add
`--extra-experimental-features 'nix-command flakes'` to each `nix` command. If
the new files are not committed yet, use `path:./cc-build` with `--impure`, for
example:

```bash
nix --extra-experimental-features 'nix-command flakes' \
  build --impure path:./cc-build#tdx-artifacts
```

Inspect the combined output:

```bash
nix build .#tdx-artifacts
python3 -m json.tool result/manifest.json
file result/lib/libkrun-tdx.so.2.0.0 \
  result/lib/libkrunfw-tdx.so.6.1.1 \
  result/vmlinux \
  result/td-shim-32m.bin
stat -c '%n %s bytes' result/*
```

The boot artifact output contains:

```text
result/
├── bin/launch-tee
├── lib/libkrun-tdx.so.2.0.0
├── lib/libkrunfw-tdx.so.6.1.1
├── vmlinux
├── initramfs.cpio.gz
├── qboot/tdx-bios.bin
├── td-shim-32m.bin
├── td-shim-32m.json
├── tdx-config-noattest.json
└── manifest.json
```

The workload artifact output from `nix build .#tdx-workload-artifacts` has the
same layout plus `root.raw` (the minimal ext4 workload root image), a workload
`initramfs.cpio.gz`, a `libkrunfw-tdx.so.6.1.1` built with that initramfs, and
a manifest that also records the root image digest and ext4 validation.

## mkosi and the development shell

The mkosi configuration in `mkosi/mkosi.conf` and `mkosi/mkosi.extra/` defines
the minimal guest userspace: BusyBox, `/init` and `/init.krun`, and the console
device nodes. The init script emits `TDX_BOOT_OK` and keeps the guest alive for
the smoke test.

Nix builds the deterministic cpio archive directly from the pinned static
BusyBox package and init script, with zero timestamps and fixed ownership; it
does not fetch live distribution packages during the artifact build. The mkosi
configuration is kept alongside it so the same minimal image can be inspected
or built with the mkosi toolchain:

```bash
nix develop
mkosi --version
```

## Hardware-gated smoke tests

From `cc-build`:

```bash
# Boot-only smoke test: TD-Shim path (default).
nix run .#test-tdx

# Boot-only smoke test: qboot path using the Nix-derived qboot entry.
LIBKRUN_TDX_USE_QBOOT=1 nix run .#test-tdx

# Full workload/TSI test: TD-Shim path (default).
nix run .#test-tdx-workload

# Full workload/TSI test: qboot path.
LIBKRUN_TDX_USE_QBOOT=1 nix run .#test-tdx-workload
```

To use explicitly supplied disposable raw images:

```bash
LIBKRUN_TDX_ROOT_IMAGE=/path/to/disposable-root.raw \
LIBKRUN_TDX_DATA_IMAGE=/path/to/disposable-data.raw \
nix run .#test-tdx
```

The tests skip on a host without TDX support. The boot-only test succeeds when
the guest prints `TDX_BOOT_OK`; its init intentionally sleeps, so the launcher
timeout status is expected after the marker is emitted.

The workload test copies the artifact `root.raw` into a temporary writable
image, creates a temporary raw data image, mounts the root image read-only, and
requires all of these markers:

```text
wait-init: root mount ok
TDX_SHIM_PROXY_RESPONSE: HTTP/1.1 200 Connection established
TDX_SHIM_SMOKE_OK
wait-init: workload exit=exit status: 0
```

It also keeps the guest alive after the workload finishes, so `timeout` status
124 is expected after the markers. The test requires the TSI proxy configured
in `workload/tdx-simple.c` to be reachable from the host. Neither test touches
an active QCOW2 disk or any user-supplied disk image.

### Manual launch with the built artifacts

To launch directly with `launch-tee`, first resolve the artifact directory and
create disposable raw images:

```bash
ART=$(nix --extra-experimental-features 'nix-command flakes' \
  build --impure --no-link --print-out-paths path:./cc-build#tdx-artifacts | tail -n1)

WORK=$(mktemp -d)
truncate -s 64M "$WORK/root.raw"
truncate -s 16M "$WORK/data.raw"
```

TD-Shim path:

```bash
timeout 30s env LD_LIBRARY_PATH="$ART/lib" \
  "$ART/bin/launch-tee" \
  --td-shim "$ART/td-shim-32m.bin" \
  "$WORK/root.raw" \
  "$ART/tdx-config-noattest.json" \
  "$WORK/data.raw" > "$WORK/tdshim.log" 2>&1

grep 'TDX_BOOT_OK' "$WORK/tdshim.log"
```

qboot path (no `--td-shim` argument):

```bash
timeout 30s env LD_LIBRARY_PATH="$ART/lib" \
  "$ART/bin/launch-tee" \
  "$WORK/root.raw" \
  "$ART/tdx-config-noattest.json" \
  "$WORK/data.raw" > "$WORK/qboot.log" 2>&1

grep 'TDX_BOOT_OK' "$WORK/qboot.log"
```

Both commands were verified to print `TDX_BOOT_OK`; the launcher exits with the
`timeout` status after the marker because the minimal guest init sleeps. The
boot artifact initramfs does not mount a root filesystem or run the TSI
workload; use the workload artifacts below for that.

### Manual launch of the workload guest

Resolve the workload artifact directory and copy its root image to a temporary
writable location:

```bash
WART=$(nix --extra-experimental-features 'nix-command flakes' \
  build --impure --no-link --print-out-paths path:./cc-build#tdx-workload-artifacts | tail -n1)

WORK=$(mktemp -d)
install -m 0644 "$WART/root.raw" "$WORK/root-workload.raw"
truncate -s 16M "$WORK/data.raw"
```

TD-Shim path:

```bash
timeout 30s env LD_LIBRARY_PATH="$WART/lib" \
  "$WART/bin/launch-tee" \
  --td-shim "$WART/td-shim-32m.bin" \
  "$WORK/root-workload.raw" \
  "$WART/tdx-config-noattest.json" \
  "$WORK/data.raw" > "$WORK/workload-tdshim.log" 2>&1

grep -E 'root mount ok|TDX_SHIM_PROXY_RESPONSE|TDX_SHIM_SMOKE_OK|workload exit=' \
  "$WORK/workload-tdshim.log"
```

qboot path:

```bash
timeout 30s env LD_LIBRARY_PATH="$WART/lib" \
  "$WART/bin/launch-tee" \
  "$WORK/root-workload.raw" \
  "$WART/tdx-config-noattest.json" \
  "$WORK/data.raw" > "$WORK/workload-qboot.log" 2>&1

grep -E 'root mount ok|TDX_SHIM_PROXY_RESPONSE|TDX_SHIM_SMOKE_OK|workload exit=' \
  "$WORK/workload-qboot.log"
```

Both commands were verified to emit the root mount, TSI 200 response,
`TDX_SHIM_SMOKE_OK`, and workload exit status 0 markers. The launcher exits with
the `timeout` status after the markers because the workload init sleeps after
running the workload. Use disposable raw images and never point the launcher at
an active QCOW2 disk.

## Pinning and repeatability

`flake.lock` pins nixpkgs and rust-overlay. `flake.nix` also pins:

- the libkrun source archive used for `libkrun-tdx.so`;
- the libkrun/linux tag `v6.1.1-7.3.8` archive;
- the libkrunfw source archive;
- the TD-Shim and `ring` archives;
- the Linux TDX configuration, kernel patch, TD-Shim layout, and Cargo lock.

Kernel build metadata uses a fixed `KBUILD_BUILD_TIMESTAMP`. The initramfs has
zero mtimes, fixed ownership, and deterministic gzip output (`gzip -n`). The
qboot entry is derived from the built `vmlinux` rather than a hard-coded
diagnostic value. Rebuild hashes are recorded in `manifest.json`.

These are evidence of repeatability for this exact input set in this builder
environment—not a guarantee across arbitrary Nix versions, hosts, or changed
inputs. Preserve `flake.lock`, `inputs/td-shim-Cargo.lock`, and the pinned
config/patch inputs when reproducing a result.

> **Note**: the flake currently pins the `libkrunSource` archive to commit
> `20341c3a79869312107a833a924267428988ed3e`. After changing libkrun runtime
> source, update that commit URL and hash and regenerate the artifact manifest.

## Latest test result and limitations

The Nix artifact build completed, `nix flake check` passed, both
`nix run .#test-tdx` paths (TD-Shim and qboot) reached `TDX_BOOT_OK`, and both
`nix run .#test-tdx-workload` paths completed the root mount and TSI workload
on a TDX-enabled host:

```text
TDX_BOOT_OK
runtime smoke test passed (launcher status: 124)

wait-init: root mount ok
TDX_SHIM_PROXY_RESPONSE: HTTP/1.1 200 Connection established
TDX_SHIM_SMOKE_OK
wait-init: workload exit=exit status: 0
workload/TSI smoke test passed (launcher status: 124)
```

Observed boot-artifact manifest SHA-256 digests for this input set:

| Artifact | Size | SHA-256 |
| --- | ---: | --- |
| `libkrun-tdx.so.2.0.0` | 4,777,040 bytes | `62173cd1f0373fda50b8bd910a2c5fac524bb6e6af7de887e57fcb412d9ee7ea` |
| `libkrunfw-tdx.so.6.1.1` | 25,495,264 bytes | `a423ea6b8f8eac8124a8b454a01b35d365af9c5f2146c34b0bf86d8370f59b14` |
| `vmlinux` | 30,845,584 bytes | `688a80e7b13684968fa3d5b616341f8fc7c281fee2cd891389acae35f8136606` |
| `initramfs.cpio.gz` | 811,203 bytes | `9dd84f1a5cceb52b88798bbd3a3d84ea137336a843aabe96dd2c78f7a6cf28c5` |
| `qboot/tdx-bios.bin` | 65,536 bytes | `4bd6b04ec8ff4b24c8f4febd2f09eb94c23363b922cdede2dd9dff4b579bf7fb` |
| `td-shim-32m.bin` | 50,331,648 bytes | `914a96a47a39ba3b224c0802d8e248bc432a96e7a19a58e4442f4f3f43736261` |

The workload artifact manifest additionally records
`workload_rootfs_ext4` (67,108,864 bytes, SHA-256
`f26664df037a076df64b58fdb84521051ab0c54d928288d057c592ce3e38571f`) and its
ext4 validation.

Limitations:

- The boot smoke test validates the boot marker only. Use
  `nix run .#test-tdx-workload` (or the manual workload commands above) for the
  root-mount, workload, and TSI assertion; it requires the fixed TSI proxy
  endpoint configured in `workload/tdx-simple.c`.
- The manifest records artifact hashes, not TDX quotes or MRTD/RTMR values.
- The qboot binary remains a prebuilt blob in libkrunfw; the Nix build derives
  its kernel-entry field from the built `vmlinux`, but qboot source-level fixes
  still belong in the qboot source repository.
- The libkrun/linux kernel patch remains a companion submission and is not part
  of the libkrun runtime commits.
