{ stdenvNoCC, mkosi, cpio, gzip, findutils, coreutils, gnugrep, gawk, util-linux }:

stdenvNoCC.mkDerivation {
  pname = "libkrun-cc-mkosi-tools";
  version = "0.1.0";
  dontUnpack = true;
  nativeBuildInputs = [ mkosi cpio gzip findutils coreutils gnugrep gawk util-linux ];

  installPhase = ''
    mkdir -p "$out/bin"
    # Exporting PATH-like tool paths as a package is awkward; make a stable
    # symlink directory usable by mkosi helper scripts and the dev shell.
    for tool in mkosi cpio gzip find findmnt mount umount install stat; do
      path=$(command -v "$tool" || true)
      if [ -n "$path" ]; then
        ln -s "$path" "$out/bin/$tool"
      fi
    done
  '';
}
