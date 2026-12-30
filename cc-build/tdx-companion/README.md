# TDX companion artifacts

This directory stores the `libkrunfw` companion artifacts used during the
libkrun Intel TDX verification. They are **local staging/reference artifacts**,
not part of the libkrun runtime patch series.

## Contents

```text
cc-build/tdx-companion/
├── README.md
├── SHA256SUMS
├── patches/
│   └── libkrun-linux-tdx-ioapic-vmcalls.patch
└── qboot/
    └── tdx-bios.bin
```

### `patches/libkrun-linux-tdx-ioapic-vmcalls.patch`

Guest-kernel patch for:

```text
arch/x86/kernel/apic/io_apic.c
```

It makes TDX guest IOAPIC accesses use explicit GHCI request-MMIO VMCALLs for
IOAPIC index, data, and EOI accesses. The GPA includes the shared bit through
`cc_mkdec(gpa)`. Non-TDX guests keep the ordinary `readl`/`writel` path.

This patch belongs in the **libkrun/linux** kernel fork used by libkrunfw, not
in the libkrun repository. It applies against the branch/tag that libkrunfw
currently uses:

```text
repository: https://github.com/libkrun/linux.git
branch:     libkrunfw-linux-7.3.8
tag:        v6.1.1-7.3.8
```

Apply and commit it in a clean `libkrun/linux` checkout. Run these commands from
the libkrun repository root and store the Linux checkout alongside it:

```bash
LIBKRUN_ROOT=$(pwd)
git clone --branch libkrunfw-linux-7.3.8 \
  https://github.com/libkrun/linux.git ../libkrun-linux
cd ../libkrun-linux

PATCH="$LIBKRUN_ROOT/cc-build/tdx-companion/patches/libkrun-linux-tdx-ioapic-vmcalls.patch"
git apply --check "$PATCH"
git apply "$PATCH"

git add arch/x86/kernel/apic/io_apic.c
git commit -s -m "x86/apic: use TDX request-MMIO hypercalls for IOAPIC access"
```

Submit that commit as a PR to `libkrun/linux`. After it lands in a new kernel
branch/tag, update libkrunfw's kernel tag/version and rebuild libkrunfw.

### `qboot/tdx-bios.bin`

Modified diagnostic TDX qboot firmware used by the qboot verification path. It
differs from the stock libkrunfw blob in four bytes that update the embedded
kernel entry address to:

```text
0x02309090
```

This value is specific to the verified kernel layout and is not a general qboot
fix. The source for libkrunfw's TDX qboot blob is not included in the libkrunfw
repository; libkrunfw tracks only the prebuilt `qboot/tdx/bios.bin` payload. For
a durable qboot fix, derive the kernel entry from the packaged ELF kernel in the
qboot source repository (or stop overriding the kernel command line/init path as
appropriate) and rebuild the qboot binary.

To use this blob in a local libkrunfw build, run the copy command from the
libkrun repository root:

```bash
cp cc-build/tdx-companion/qboot/tdx-bios.bin \
  /path/to/libkrunfw/qboot/tdx/bios.bin

cd /path/to/libkrunfw
make TDX=1
```

`tdx-bios.bin` only addresses the qboot kernel-entry mismatch. The verified qboot
smoke test also used a matching kernel command-line layout and diagnostic initrd
(`/init`); do not treat this binary as a complete drop-in production fix.

## Verification summary

The guest-kernel patch and TD-Shim path were verified on a TDX host with
disposable raw images:

```text
IOAPIC[0]: apic_id 2, version 32, address 0xfec00000, GSI 0-23
wait-init: root mount ok
TDX_SHIM_PROXY_RESPONSE: HTTP/1.1 200 Connection established
TDX_SHIM_SMOKE_OK
wait-init: workload exit=exit status: 0
```

The qboot path was verified with the corrected diagnostic firmware bundle and
produced the workload marker and successful TSI response. A zero VMM exit,
`KVM_EXIT_SHUTDOWN`, or kernel boot alone is not sufficient proof of success.
