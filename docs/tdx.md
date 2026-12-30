# Intel TDX verification: qboot and TD-Shim

This document records an end-to-end verification of libkrun's existing Intel TDX
support along two boot paths: qboot and TD-Shim. It is not a new TDX
implementation or a new architecture. libkrun already carried TDX support and
both firmware handoff paths; the work here was to validate those paths on TDX
hardware, identify the gaps that prevented a complete guest workload from
running, and apply focused fixes based on the existing implementation.

The existing tree already contained most of the building blocks: TDX launch
support, firmware handoff, virtio device models, an MMIO bus, and a userspace
IOAPIC for the split-irqchip path. The verification found that several of these
pieces were incomplete or not connected for the tested TDX profiles, rather than
finding one missing feature. Depending on the boot path, the gaps included
virtio feature negotiation, TD-Shim ACPI/MADT and trampoline handoff, userspace
IOAPIC selection and MMIO VMCALL handling, feature-gated test builds, and
companion kernel/firmware packaging in libkrunfw.

The sections below separate what was verified, the focused fixes applied to
libkrun, the companion requirements outside libkrun, and the exact evidence used
to claim success.

All workload tests described here use disposable raw images. Never point the
launcher at an active QCOW2 or at a disk used by another VM.

## Verification outcome

The following disposable end-to-end TD-Shim checks pass:

- `/dev/vda` is available and the ext4 root mounts;
- the guest workload prints `TDX_SHIM_SMOKE_OK`;
- the TSI proxy returns `HTTP/1.1 200 Connection established`;
- the workload exits with status 0.

The diagnostic qboot path also completed the workload after correcting its
packaged kernel entry point, device map, and init path.

A zero VMM exit, `KVM_EXIT_SHUTDOWN`, or kernel boot by itself is not accepted as
proof of success. Verification requires the guest workload marker and a
successful TSI response.

## Host prerequisites

Required:

- an x86_64 Intel CPU/platform with TDX enabled;
- a TDX-capable host kernel and initialized TDX module;
- read/write access to `/dev/kvm`;
- Rust, rustfmt, clippy, and `x86_64-unknown-linux-musl`;
- a Linux kernel build toolchain for libkrunfw;
- Python 3 and `pyelftools` for libkrunfw;
- a compatible TD-Shim image;
- compatible disposable raw root and data images;
- a reachable TSI proxy for the network assertion.

Check the host:

```bash
grep -m1 -o 'tdx_host_platform' /proc/cpuinfo
test -r /dev/kvm && echo '/dev/kvm is accessible'
cat /sys/module/kvm_intel/parameters/tdx
uname -r
```

A reported CPU flag or `tdx=Y` alone does not prove that a TDX VM can boot. The
end-to-end smoke test is the final check.

## Build and install prerequisites

```bash
rustup component add rustfmt clippy
rustup target add x86_64-unknown-linux-musl
```

libkrunfw additionally needs the Linux kernel build toolchain, `flex`, `bison`,
and ELF development headers. For Debian/Ubuntu, the upstream libkrunfw guide
lists:

```bash
sudo apt install python3-pyelftools build-essential flex bison libelf-dev
```

## Build libkrun

From the libkrun repository:

```bash
make TDX=1
make TDX=1 PREFIX="$HOME/.local" install
```

This produces and installs `libkrun-tdx.so.2`. Keep `TDX=1` on both commands.

## Build libkrunfw

`libkrunfw-tdx.so.6` bundles the guest kernel, qboot, and initrd. It is not the
TD-Shim firmware image.

```bash
git clone --recurse-submodules https://github.com/libkrun/libkrunfw.git
cd libkrunfw
make -j2 TDX=1
make TDX=1 PREFIX="$HOME/.local" install
```

Verify the SONAME and ABI:

```bash
readelf -d "$HOME/.local/lib64/libkrunfw-tdx.so.6" | grep SONAME
python3 - <<'PY'
import ctypes
import os

path = os.path.expanduser("~/.local/lib64/libkrunfw-tdx.so.6")
get_version = ctypes.CDLL(path).krunfw_get_version
get_version.restype = ctypes.c_int
print("libkrunfw ABI", get_version())
PY
```

The expected SONAME is `libkrunfw-tdx.so.6`, and the expected ABI is 6. Use the
actual install directory on systems that do not use `lib64`.

## Reproducible Nix and mkosi build

The `cc-build/` directory also provides a pinned Nix flake and mkosi
configuration that build the TDX components reproducibly:

- `libkrun-tdx.so.2.0.0` and `examples/launch-tee`;
- a patched TDX Linux `vmlinux` and the `libkrunfw-tdx.so.6` bundle;
- a qboot image whose kernel entry is derived from the built `vmlinux`;
- a deterministic BusyBox/mkosi-derived initramfs;
- a TD-Shim TDVF image and a combined artifact directory with an integrity
  manifest;
- a static workload binary, a minimal ext4 workload root image, and a workload
  initramfs with a second combined artifact directory and manifest.

From `libkrun/cc-build/`:

```bash
nix build .#tdx-artifacts
nix build .#tdx-workload-artifacts
nix flake check
nix run .#test-tdx
LIBKRUN_TDX_USE_QBOOT=1 nix run .#test-tdx
nix run .#test-tdx-workload
LIBKRUN_TDX_USE_QBOOT=1 nix run .#test-tdx-workload
```

The default test path is TD-Shim; `LIBKRUN_TDX_USE_QBOOT=1` selects qboot.
Both minimal boot paths reached `TDX_BOOT_OK` with the Nix-built artifacts on
the TDX test host. The Nix kernel command line uses the runtime IRQ layout
(console 5, block devices 6 and 7, vsock 9, skipping RTC IRQ 8). Both workload
paths also reached root mount, received
`TDX_SHIM_PROXY_RESPONSE: HTTP/1.1 200 Connection established`, emitted
`TDX_SHIM_SMOKE_OK`, and reported workload exit status 0 using disposable raw
images. The workload init intentionally keeps the VM alive, so a launcher
timeout after the markers is expected. These tests do not include attestation.
See [`cc-build/README.md`](../cc-build/README.md) for the full build matrix,
pinning notes, artifact hashes, and disposable-image test instructions.

## Runtime setup

```bash
export LD_LIBRARY_PATH="$HOME/.local/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
LIBRARY_PATH="$HOME/.local/lib64${LIBRARY_PATH:+:$LIBRARY_PATH}" \
  make -C examples TDX=1
ldd examples/launch-tee
```

Confirm that `libkrun-tdx.so.2` resolves to the intended build.

Create disposable raw images:

```bash
cp --reflink=auto /path/to/base-root.raw /tmp/tdx-root.raw
cp --reflink=auto /path/to/base-data.raw /tmp/tdx-data.raw
```

The VMM opens block devices read-write. Ensure no other VM is using the copies.

## Run qboot

```bash
LD_LIBRARY_PATH="$HOME/.local/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
  examples/launch-tee \
    /tmp/tdx-root.raw \
    examples/tdx-config-noattest.json \
    /tmp/tdx-data.raw \
    > /tmp/qboot.stdout 2> /tmp/qboot.stderr
```

The verified qboot diagnostic required a corrected firmware bundle. The stock
bundle previously had these mismatches:

1. qboot jumped to a stale kernel entry address;
2. the forced virtio-MMIO command line did not match libkrun's runtime layout;
3. the kernel init path did not match the initrd contents.

The preferred durable fixes are to derive qboot's kernel entry from the packaged
ELF, generate or remove the forced device map, and package a matching initrd/init
path.

## Run TD-Shim

```bash
LD_LIBRARY_PATH="$HOME/.local/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
  examples/launch-tee \
    --td-shim /path/to/td-shim.bin \
    /tmp/tdx-root.raw \
    examples/tdx-config-noattest.json \
    /tmp/tdx-data.raw \
    > /tmp/tdshim.stdout 2> /tmp/tdshim.stderr
```

A diagnostic PID 1 may intentionally keep the VM alive. In that case, use a
timeout and validate the markers before the timeout. A timeout status is not a
workload failure if the required guest markers were emitted.

## Gaps found and fixes applied in libkrun

The changes below are targeted fixes to the existing TDX and boot-path code, not
a replacement implementation.

### Shared virtio TDX support (commit 1)

Files:

- `src/devices/src/virtio/block/device.rs`
- `src/devices/src/virtio/console/device.rs`
- `src/devices/src/virtio/console/mod.rs`
- `src/devices/src/virtio/vsock/device.rs`
- `src/devices/src/virtio/vsock/mod.rs`

libkrun already had virtio block, console, and vsock device models, but under
TDX a guest's memory is private by default and DMA-capable devices must follow
the TDX shared-memory rules. The virtio specification advertises this contract
with `VIRTIO_F_ACCESS_PLATFORM` (feature bit 33), which tells the guest driver
that the device uses platform DMA access rules.

The existing non-TDX device feature sets did not include this bit because
ordinary guests do not require it. During TDX verification, the guest kernel
refused to bind libkrun's virtio devices without it. The fix advertises
`VIRTIO_F_ACCESS_PLATFORM` for block, console, and vsock when the `tdx` feature
is enabled; non-TDX builds are unchanged. This gap is shared by qboot and
TD-Shim because both use the same virtio-MMIO device implementations.

This is kept separate from the IOAPIC/MMIO fix: it changes virtio feature
negotiation in the device models, while the TDX irqchip fix changes VMM exit
handling and interrupt-controller selection.

### TD-Shim platform handoff (commit 2)

Files:

- `src/arch/src/x86_64/acpi.rs`
- `src/arch/src/x86_64/mod.rs`
- `src/libkrun/src/vmm/linux/tee/tdshim.rs`
- TD-Shim portions of `src/libkrun/src/vmm/builder.rs`

The existing TD-Shim handoff path needed the following fixes:

- expose the generated x86_64 MADT to the TD-Shim path;
- serialize the MADT in an ACPI-table GUID HOB;
- include the IOAPIC entry at `0xfec00000`;
- validate HOB alignment and size;
- page-align the initrd trampoline after the initrd;
- verify that the trampoline ends before the kernel;
- calculate a checked `rel32` jump to the real kernel entry point.

The original trampoline immediately before `startup_64` overlapped live kernel
instructions and caused an `init_real_mode` fault. TD-Shim itself did not need a
source change; it consumes the ACPI-table HOB generated by libkrun.

### TDX userspace irqchip and MMIO VMCALL handling (commit 3)

Files:

- `src/libkrun/src/vmm/builder.rs`
- `src/libkrun/src/api/vmm_builder.rs`
- `src/libkrun/src/vmm/linux/vstate.rs`

In a normal KVM guest, the VMM can ask KVM to provide an in-kernel irqchip,
including an IOAPIC. With TDX, KVM does not provide that in-kernel IOAPIC, so the
userspace VMM must emulate it. QEMU and libkrun are alternative userspace VMMs;
in this work libkrun provides the userspace IOAPIC.

libkrun already had a userspace IOAPIC implementation for its split-irqchip
path, but the TDX path did not force that path and libkrun did not decode the
TDX request-MMIO exits. The fix:

- forces the userspace IOAPIC path for TDX via `effective_split_irqchip()`;
- decodes `KVM_EXIT_TDX` because the current `kvm-ioctls` reports it as an
  unsupported exit;
- handles GHCI request-MMIO (`0x30`);
- validates the VMCALL type, direction, and size;
- accepts widths of 1, 2, 4, and 8 bytes;
- strips the GPAW-48 shared bit;
- routes the request through the existing MMIO bus;
- returns read data and success/invalid-operand status.

The exit flow is:

```text
Guest Linux IOAPIC access
  -> request-MMIO VMCALL
  -> KVM exits to userspace with KVM_EXIT_TDX
  -> libkrun decodes the request
  -> libkrun userspace IOAPIC / MMIO bus
  -> result returned to guest
```

A unit test fixes the Linux UAPI structure layout and offsets.

### TDX test gating (commit 4)

Files:

- `src/libkrun/src/vmm/device_manager/kvm/mmio.rs`
- `src/libkrun/src/vmm/device_manager/kvm/pci.rs`
- `src/libkrun/src/vmm/resources.rs`
- test-gating portions of `src/libkrun/src/vmm/builder.rs` and `vstate.rs`

The `tdx` feature enables the shared `tee` feature (`tdx = [..., "tee", ...]`).
`tee` is the common confidential-computing infrastructure shared by TDX and AMD
SEV; it gates private-memory handling, TEE configuration, firmware fields, and
other non-ordinary-KVM paths.

Enabling `tdx`/`tee` changed which runtime types and struct fields exist, but
the existing test code was not fully gated for those configurations. As a
result, `cargo test --features tdx` failed to compile or tried to run tests that
assume an ordinary KVM VM/irqchip. This commit is test-only: it disables those
tests for TEE builds, initializes TEE/TDX-gated fixture fields, and keeps
TDX-specific tests enabled with `feature = "tdx"`. It does not change runtime
behavior.

## Why the guest IOAPIC VMCALL is needed

The tested TD reports `SEPT_VE_DISABLE`. Standard Linux requires this to avoid
SEPT #VEs on normal private memory. Therefore an ordinary IOAPIC `readl`/`writel`
does not necessarily become a request-MMIO VMCALL through the #VE handler.

The following alternatives were checked:

- removing `SEPT_VE_DISABLE` is incompatible with standard Linux TDX;
- a shared memslot at `0xfec00000` is rejected by KVM with `EEXIST`;
- removing the IOAPIC from both MADT and MP table leaves Linux without a valid
  IRQ domain and virtio block probes fail with `-EINVAL`;
- PCI/MSI-X is not a drop-in replacement for this profile because the guest
  reports no usable PCI config-space access method.

For the current virtio-MMIO plus TD-Shim profile, the guest kernel must explicitly
issue request-MMIO VMCALLs for IOAPIC access. A different TDX-compatible device or
interrupt model could remove this requirement in the future, but the current
profile cannot.

## Required libkrunfw and guest-kernel changes

The libkrun fixes are necessary but not sufficient for a working TD-Shim boot.
The verification showed that the companion firmware bundle must also carry a
compatible kernel/initrd/qboot set and a guest-kernel patch in:

```text
arch/x86/kernel/apic/io_apic.c
```

For TDX guests, use GHCI request-MMIO VMCALLs for:

- IOAPIC index register writes;
- IOAPIC data-window reads and writes;
- IOAPIC EOI writes.

The GPA in `R14` must include the shared bit. The kernel should use its CoCo helper
(`cc_mkdec(gpa)`). Non-TDX guests retain ordinary `readl`/`writel` accesses.

This guest-kernel change was validated in a local patched libkrunfw tree and a
rebuilt diagnostic `libkrunfw-tdx.so.6` bundle. The stock libkrunfw bundle does
not carry this fix yet; upstreaming and versioned packaging are still required
for a generally usable TD-Shim setup.

TD-Shim itself did not require a source patch for the verified path. It consumed
libkrun's ACPI and payload HOB data correctly.

### Local staged companion artifacts

The companion verification artifacts are staged locally in
[`cc-build/tdx-companion/`](../cc-build/tdx-companion/), with usage instructions
in [`cc-build/tdx-companion/README.md`](../cc-build/tdx-companion/README.md):

```text
cc-build/tdx-companion/
├── README.md
├── SHA256SUMS
├── patches/libkrun-linux-tdx-ioapic-vmcalls.patch
└── qboot/tdx-bios.bin
```

[`patches/libkrun-linux-tdx-ioapic-vmcalls.patch`](../cc-build/tdx-companion/patches/libkrun-linux-tdx-ioapic-vmcalls.patch)
contains the guest-kernel `io_apic.c` fix above. It applies to `libkrun/linux`
branch `libkrunfw-linux-7.3.8` (tag `v6.1.1-7.3.8`) and must be committed and
submitted there, not in libkrun. The
[README](../cc-build/tdx-companion/README.md) records the exact commands to apply
the patch, commit it with DCO sign-off, and rebuild libkrunfw.

[`qboot/tdx-bios.bin`](../cc-build/tdx-companion/qboot/tdx-bios.bin) is the
modified diagnostic TDX qboot firmware used by the qboot verification path. It
updates the embedded kernel entry address to
`0x02309090`, which is specific to the verified kernel layout. The qboot path
also requires matching kernel command-line and initrd contents, so this blob is
not a complete production fix. The qboot source itself is not present in
libkrunfw; libkrunfw only stores the prebuilt `qboot/tdx/bios.bin` payload. For a
durable fix, make the change in the qboot source repository and update the
libkrunfw binary payload after rebuilding.

These artifacts are local verification material and must not be mixed into the
libkrun runtime commit series. They belong to separate companion submissions in
`libkrun/linux` and `libkrunfw`.

### qboot packaging requirements

libkrunfw must additionally:

- derive qboot's kernel handoff entry from the packaged ELF kernel;
- align the kernel's virtio-MMIO command line with libkrun's runtime layout, or
  stop overriding it;
- align the kernel init path with the initrd contents;
- package and version the kernel, qboot, and initrd as one tested bundle.

The tested runtime layout was console IRQ 5, block IRQs 6 and 7, and vsock IRQ 9;
IRQ 8 is reserved for the RTC.

Generated `kernel.c`, `qboot.c`, and `initrd.c` should be rebuilt by the existing
libkrunfw tools rather than hand-edited.

## FFI support required by the clean base (commit 5)

FFI is libkrun's Foreign Function Interface: the C-compatible API layer generated
by `ffier` and exposed in headers such as `include/libkrun.h`. TDX does not
intrinsically require FFI, but the `Makefile` enables FFI by default (`FFI ?= 1`)
so installed libraries carry the C API, and the `examples/launch-tee` smoke
launcher uses that C API. Thus `make TDX=1` builds libkrun with both `tdx` and
`ffi`.

On the clean base, the FFI build required:

- `Cargo.toml`
- `Cargo.lock`
- `vendor/ffier-impl/`

The registry `ffier-impl` did not correctly preserve outer feature-gated library
entries such as the TEE-disabled balloon enum. Because `tdx` enables `tee`, the
balloon module is absent, but the macro still tried to emit its FFI metadata.
The vendored implementation makes `#[cfg(not(feature = "tee"))]` work during
TDX+FFI schema generation.

This is a general FFI/code-generation fix, not a TDX runtime change. It was found
while verifying `make TDX=1` on the clean base and should remain a separate
commit from the TDX fixes.

## Verification

Run from libkrun:

```bash
cargo fmt -- --check
git diff --check
cargo test -p libkrun --features tdx tdx_
cargo clippy --locked -p libkrun --features tdx -- -D warnings
make TDX=1
```

For a TD-Shim smoke run, verify:

```bash
grep -E 'root mount ok|EXT4-fs.*mounted' /tmp/tdshim.stderr /tmp/tdshim.stdout
grep 'TDX_SHIM_SMOKE_OK' /tmp/tdshim.stderr /tmp/tdshim.stdout
grep 'HTTP/1.1 200 Connection established' /tmp/tdshim.stderr /tmp/tdshim.stdout
```

Useful diagnostic checks:

```bash
grep 'IOAPIC\[0\]' /tmp/tdshim.stdout
grep 'ioapic: read: IOAPIC version' /tmp/tdshim.stderr
grep 'Run /init as init process' /tmp/tdshim.stdout /tmp/tdshim.stderr
grep 'workload exit=exit status: 0' /tmp/tdshim.stderr
```

Expected IOAPIC result:

```text
IOAPIC[0]: apic_id 2, version 32, address 0xfec00000, GSI 0-23
```

Observed disposable TD-Shim success:

```text
wait-init: /dev/vda appeared after 0 ms
wait-init: root mount ok
TDX_SHIM_PROXY_RESPONSE: HTTP/1.1 200 Connection established
TDX_SHIM_SMOKE_OK
wait-init: workload exit=exit status: 0
```

The diagnostic VM remained alive intentionally, so a final timeout after these
markers is not a workload failure.


## Known limitations

- The verified TD-Shim setup currently needs the explicit guest-kernel IOAPIC
  VMCALL behavior carried by a locally patched libkrunfw bundle; the stock
  `libkrunfw-tdx.so.6` does not include this fix yet.
- The VMM parser assumes GPAW 48 and masks bit 47; GPAW 52 support requires
  propagating the negotiated shared mask.
- The qboot result verifies a corrected diagnostic bundle, not an untouched stock
  firmware artifact. The modified qboot blob is tied to the verified kernel
  layout and is not a general qboot source fix.
- A separate MMIO resource HOB was not required for the verified path.
- No active QCOW2 disk was used in the tests.

## Further reading

- [Building and installing libkrun](building.md)
- [Workload models](workloads.md)
- [Guest init subsystem](init.md)
- [Bindings generation](bindings-generation.md)
- [libkrunfw](https://github.com/libkrun/libkrunfw)
