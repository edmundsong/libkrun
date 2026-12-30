{ stdenvNoCC, e2fsprogs, workload }:

stdenvNoCC.mkDerivation {
  pname = "libkrun-tdx-workload-rootfs";
  version = "1.0";

  dontUnpack = true;
  nativeBuildInputs = [ e2fsprogs ];

  buildPhase = ''
    runHook preBuild
    mkdir -p rootdir/bin
    install -m 0755 ${workload}/bin/tdx-simple rootdir/bin/tdx-simple
    find rootdir -exec touch -h -d '@0' {} +
    truncate -s 64M root.raw
    export E2FSPROGS_FAKE_TIME=0
    export SOURCE_DATE_EPOCH=0
    mke2fs -q -F -t ext4 -b 4096 -I 256 \
      -U 11111111-2222-3333-4444-555555555555 \
      -E hash_seed=11111111-2222-3333-4444-555555555555,root_owner=0:0 \
      -d rootdir root.raw
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    install -m 0644 root.raw "$out/root.raw"
    runHook postInstall
  '';

  meta = {
    description = "Deterministic ext4 root image containing the TDX workload";
    platforms = [ "x86_64-linux" ];
  };
}
