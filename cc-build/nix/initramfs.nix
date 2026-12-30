{ runCommand, pkgsStatic, python3, gzip }:

let
  busybox = pkgsStatic.busybox;
in
runCommand "libkrun-tdx-initramfs.cpio.gz" {
  nativeBuildInputs = [ python3 gzip ];
} ''
  python ${./../scripts/make-initramfs.py} \
    ${busybox}/bin/busybox ${./../mkosi/mkosi.extra/init} "$TMPDIR/initramfs.cpio"
  gzip -n -9 -c "$TMPDIR/initramfs.cpio" > "$out"
''
