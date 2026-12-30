{ stdenv, lib }:

stdenv.mkDerivation {
  pname = "libkrun-tdx-workload";
  version = "1.0";

  dontUnpack = true;

  buildPhase = ''
    runHook preBuild
    $CC -O2 -static -Wall -Wextra ${./../workload/tdx-simple.c} -o tdx-simple
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin"
    install -m 0755 tdx-simple "$out/bin/tdx-simple"
    runHook postInstall
  '';

  meta = {
    description = "Static TD-SHIM workload that verifies TSI HTTP CONNECT response";
    platforms = [ "x86_64-linux" ];
  };
}
