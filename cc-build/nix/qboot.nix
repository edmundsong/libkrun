{ stdenvNoCC, python3, libkrunfwSource, linux }:

stdenvNoCC.mkDerivation {
  pname = "libkrun-tdx-qboot";
  version = "6.1.1";
  dontUnpack = true;
  nativeBuildInputs = [ python3 ];

  buildPhase = ''
    runHook preBuild
    cat > patch-qboot.py <<'PY'
from pathlib import Path
import struct

qboot = bytearray(Path("${libkrunfwSource}/qboot/tdx/bios.bin").read_bytes())
if len(qboot) != 65536:
    raise SystemExit(f"unexpected qboot size: {len(qboot)}")
if qboot[20:24] != bytes.fromhex("48c745f8"):
    raise SystemExit("unexpected qboot entry instruction prefix")

vmlinux = Path("${linux}/vmlinux").read_bytes()
if vmlinux[:4] != b"\x7fELF" or vmlinux[4:6] != b"\x02\x01":
    raise SystemExit("kernel is not a 64-bit little-endian ELF")
entry = struct.unpack_from("<Q", vmlinux, 24)[0]
if entry > 0xffffffff:
    raise SystemExit(f"kernel entry does not fit qboot immediate: 0x{entry:x}")
qboot[24:28] = struct.pack("<I", entry)
Path("tdx-bios.bin").write_bytes(qboot)
print(f"qboot kernel entry: 0x{entry:x}")
PY
    python3 patch-qboot.py
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -m 0644 tdx-bios.bin "$out"
    runHook postInstall
  '';

  meta = {
    description = "TDX qboot firmware with kernel entry derived from the built vmlinux";
    platforms = [ "x86_64-linux" ];
  };
}
