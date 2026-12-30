#!/usr/bin/env python3
"""Create a deterministic newc initramfs with the devices needed by /init."""

import stat
import sys


def write_entry(out, ino, name, mode, data=b"", rdev=(0, 0)):
    name_bytes = name.encode() + b"\0"
    fields = (
        ino,
        mode,
        0,  # uid
        0,  # gid
        1,  # nlink
        0,  # mtime
        len(data),
        0,  # dev major
        0,  # dev minor
        rdev[0],
        rdev[1],
        len(name_bytes),
        0,  # checksum
    )
    out.write(b"070701" + b"".join(f"{field:08x}".encode() for field in fields))
    out.write(name_bytes)
    out.write(b"\0" * (-out.tell() % 4))
    out.write(data)
    out.write(b"\0" * (-out.tell() % 4))


def main():
    busybox, init_script, output = sys.argv[1:]
    with open(busybox, "rb") as source:
        busybox_data = source.read()
    with open(init_script, "rb") as source:
        init_data = source.read()

    entries = [
        (".", stat.S_IFDIR | 0o755, b"", (0, 0)),
        ("bin", stat.S_IFDIR | 0o755, b"", (0, 0)),
        ("dev", stat.S_IFDIR | 0o755, b"", (0, 0)),
        ("proc", stat.S_IFDIR | 0o755, b"", (0, 0)),
        ("sys", stat.S_IFDIR | 0o755, b"", (0, 0)),
        ("bin/busybox", stat.S_IFREG | 0o755, busybox_data, (0, 0)),
        ("bin/sh", stat.S_IFLNK | 0o777, b"busybox", (0, 0)),
        ("init", stat.S_IFREG | 0o755, init_data, (0, 0)),
        ("init.krun", stat.S_IFREG | 0o755, init_data, (0, 0)),
        ("dev/console", stat.S_IFCHR | 0o600, b"", (5, 1)),
        ("dev/kmsg", stat.S_IFCHR | 0o600, b"", (1, 11)),
        ("dev/ttyS0", stat.S_IFCHR | 0o600, b"", (4, 64)),
    ]
    with open(output, "wb") as out:
        for ino, (name, mode, data, rdev) in enumerate(entries, 1):
            write_entry(out, ino, name, mode, data, rdev)
        write_entry(out, len(entries) + 1, "TRAILER!!!", 0)


if __name__ == "__main__":
    main()
