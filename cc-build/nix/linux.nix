{ stdenv, buildPackages, linuxSource, kernelConfig, ioapicPatch }:

stdenv.mkDerivation {
  pname = "libkrun-tdx-linux";
  version = "6.1.1-7.3.8";
  src = linuxSource;
  patches = [ ioapicPatch ];
  nativeBuildInputs = with buildPackages; [
    gcc gnumake bc bison flex perl pkg-config ncurses openssl elfutils pahole
  ];
  dontStrip = true;
  enableParallelBuilding = true;

  configurePhase = ''
    runHook preConfigure
    cp ${kernelConfig} .config
    make ARCH=x86_64 olddefconfig
    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    export KBUILD_BUILD_TIMESTAMP="2026-12-17 11:27:06 CET"
    export KBUILD_BUILD_USER=root
    export KBUILD_BUILD_HOST=libkrunfw
    export KBUILD_BUILD_VERSION=1
    make ARCH=x86_64 -j"$NIX_BUILD_CORES" vmlinux
    test -s vmlinux
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    install -m 0644 vmlinux "$out/vmlinux"
    sha256sum "$out/vmlinux" | cut -d ' ' -f1 > "$out/vmlinux.sha256"
    runHook postInstall
  '';

  meta = {
    description = "Linux vmlinux with TDX IOAPIC request-MMIO VMCALL support for libkrunfw";
    platforms = [ "x86_64-linux" ];
  };
}
