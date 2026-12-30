{ lib, stdenv, rustPlatform, libkrunSource, pkg-config, perl, gcc, zstd }:

rustPlatform.buildRustPackage {
  pname = "libkrun-tdx";
  version = "2.0.0";
  src = libkrunSource;
  cargoLock.lockFile = "${libkrunSource}/Cargo.lock";
  cargoBuildFlags = [ "--package" "libkrun" "--features" "tdx,ffi" ];
  dontCargoCheck = true;
  nativeBuildInputs = [ pkg-config perl ];
  buildInputs = [ zstd ];

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib" "$out/bin" "$out/include"
    libkrun_so=$(find target -type f -name libkrun.so | head -n 1)
    test -n "$libkrun_so"
    install -m 0755 "$libkrun_so" "$out/lib/libkrun-tdx.so.2.0.0"
    ln -s libkrun-tdx.so.2.0.0 "$out/lib/libkrun-tdx.so.2"
    ln -s libkrun-tdx.so.2 "$out/lib/libkrun-tdx.so"
    install -m 0644 include/libkrun.h include/libkrun_init.h "$out/include/"
    ${gcc}/bin/gcc -O2 -Iinclude examples/launch-tee.c \
      -L"$out/lib" -Wl,-rpath,"$out/lib" -lkrun-tdx -o "$out/bin/launch-tee"
    runHook postInstall
  '';

  meta = {
    description = "libkrun TDX/FFI library and launch-tee example";
    platforms = [ "x86_64-linux" ];
  };
}
