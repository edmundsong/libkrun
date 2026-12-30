{ rustPlatform, tdShimSource, tdShimCargoLock, tdShimLayout, rustToolchain, nasm, clang, llvmPackages, perl }:

rustPlatform.buildRustPackage {
  pname = "libkrun-td-shim-image";
  version = "b86fa6b";
  src = tdShimSource;
  cargoLock.lockFile = tdShimCargoLock;
  cargoBuildFlags = [ "-p" "xtask" ];
  strictDeps = true;
  nativeBuildInputs = [ rustToolchain nasm clang llvmPackages.clang llvmPackages.bintools perl ];
  dontCargoCheck = true;

  postPatch = ''
    cd library/ring
    patch -p1 < ../patches/ring.diff
    patch -p1 < ../patches/0002-Disable-checks-for-SSE-and-SSE2.patch
    cd ../..
  '';

  buildPhase = ''
    runHook preBuild
    export CC_x86_64_unknown_uefi=${clang}/bin/clang
    export AR_x86_64_unknown_uefi=${llvmPackages.bintools}/bin/llvm-ar
    export AS=${nasm}/bin/nasm
    export RING_PREGENERATE_ASM=1
    cargo xtask image --release --payload-type linux --layout ${tdShimLayout} --output "$TMPDIR/td-shim.bin"
    test "$(stat -c %s "$TMPDIR/td-shim.bin")" -eq 50331648
    runHook postBuild
  '';

  installPhase = ''
    mkdir -p "$out"
    install -m 0644 "$TMPDIR/td-shim.bin" "$out/td-shim.bin"
    sha256sum "$out/td-shim.bin" | cut -d ' ' -f1 > "$out/td-shim.bin.sha256"
  '';

  meta = {
    description = "TD-Shim TDVF image with 32 MiB Linux payload section for libkrun TDX";
    platforms = [ "x86_64-linux" ];
  };
}
