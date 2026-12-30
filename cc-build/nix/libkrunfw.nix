{ lib, stdenv, libkrunfwSource, linux, qboot, initramfs, python3, gcc, binutils, pname ? "libkrunfw-tdx" }:

let
  python = python3.withPackages (ps: [ ps.pyelftools ]);
in
stdenv.mkDerivation {
  inherit pname;
  version = "6.1.1";
  src = libkrunfwSource;
  nativeBuildInputs = [ python gcc binutils ];
  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    chmod -R u+w .
    mkdir -p linux-v6.1.1-7.3.8
    rm -f qboot/tdx/bios.bin initrd/initrd.gz
    install -m 0644 ${linux}/vmlinux linux-v6.1.1-7.3.8/vmlinux
    install -m 0644 ${qboot} qboot/tdx/bios.bin
    install -m 0644 ${initramfs} initrd/initrd.gz
    python3 bin2cbundle.py -t vmlinux linux-v6.1.1-7.3.8/vmlinux kernel.c
    python3 bin2cbundle.py -t qboot qboot/tdx/bios.bin qboot.c
    python3 bin2cbundle.py -t initrd initrd/initrd.gz initrd.c
    ${gcc}/bin/gcc -fPIC -DABI_VERSION=6 -shared \
      -Wl,-soname,libkrunfw-tdx.so.6 -Wl,--build-id=none \
      -o libkrunfw-tdx.so.6.1.1 kernel.c qboot.c initrd.c
    ${binutils}/bin/strip libkrunfw-tdx.so.6.1.1
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib"
    install -m 0755 libkrunfw-tdx.so.6.1.1 "$out/lib/"
    ln -s libkrunfw-tdx.so.6.1.1 "$out/lib/libkrunfw-tdx.so.6"
    ln -s libkrunfw-tdx.so.6 "$out/lib/libkrunfw-tdx.so"
    sha256sum "$out/lib/libkrunfw-tdx.so.6.1.1" | cut -d ' ' -f1 > "$out/libkrunfw-tdx.so.6.1.1.sha256"
    runHook postInstall
  '';

  meta = {
    description = "libkrunfw TDX bundle with patched kernel, qboot, and initramfs";
    platforms = [ "x86_64-linux" ];
  };
}
