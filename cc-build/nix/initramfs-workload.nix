{ runCommand, pkgsStatic, python3, gzip }:

let
  busybox = pkgsStatic.busybox;
in
runCommand "libkrun-tdx-workload-initramfs.cpio.gz" {
  nativeBuildInputs = [ python3 gzip ];
} ''
  python ${./../scripts/make-initramfs.py} \
    ${busybox}/bin/busybox ${./../workload/init.sh} "$TMPDIR/initramfs.cpio"
  gzip -n -9 -c "$TMPDIR/initramfs.cpio" > "$out"
''
