{
  description = "Reproducible build inputs and TDX artifacts for libkrun";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  inputs.rust-overlay.url = "github:oxalica/rust-overlay";
  inputs.rust-overlay.inputs.nixpkgs.follows = "nixpkgs";

  outputs = { self, nixpkgs, rust-overlay }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        overlays = [ (import rust-overlay) ];
      };
      rustToolchain = pkgs.rust-bin.stable."1.99.1".default;
      rustPlatform = pkgs.makeRustPlatform {
        rustc = rustToolchain;
        cargo = rustToolchain;
      };
      libkrunSource = pkgs.fetchzip {
        url = "https://github.com/edmundsong/libkrun/archive/20341c3a79869312107a833a924267428988ed3e.tar.gz";
        hash = "sha256-I/2mllHqDrTZ/TQCLqjlTDZCqARgM8j2lMijPxSGVy0=";
      };
      linuxSource = pkgs.fetchzip {
        url = "https://github.com/libkrun/linux/archive/b950734b8c1c191ad13e7e23e46eb1ac686a20b3.tar.gz";
        hash = "sha256-zmSxzCzw4KRLbbFr2miH65eb8klJqHRmYJjqBpfmPJ0=";
      };
      libkrunfwSource = pkgs.fetchzip {
        url = "https://github.com/libkrun/libkrunfw/archive/01b998d40d69b9386093a3d11bd75d19a988c463.tar.gz";
        hash = "sha256-yn67EBR65m6ta/qKT2eqZP9GwN39HNI9nvqM01VhnXU=";
      };
      tdShimArchive = pkgs.fetchurl {
        url = "https://github.com/confidential-containers/td-shim/archive/b86fa6b1987e26e26150673a366b3fcb86fb6d70.tar.gz";
        hash = "sha256-rscW+dJEFeRhRSkrC+17nQNMmHIWYaeJ7Xa3kqIUINU=";
      };
      ringArchive = pkgs.fetchurl {
        url = "https://github.com/briansmith/ring/archive/2723abbca9e83347d82b056d5b239c6604f786df.tar.gz";
        hash = "sha256-U7Bqe3rxa89BEXFaYOp69NN8FY+/uQtgMJIVuGTO594=";
      };
      tdShimSource = pkgs.runCommand "td-shim-source" {
        nativeBuildInputs = [ pkgs.gnutar pkgs.gzip ];
      } ''
        mkdir -p "$out" "$TMPDIR/ring"
        tar -xzf ${tdShimArchive} --strip-components=1 -C "$out"
        tar -xzf ${ringArchive} --strip-components=1 -C "$TMPDIR/ring"
        rm -rf "$out/library/ring"
        mv "$TMPDIR/ring" "$out/library/ring"
      '';
      tdShimRustToolchain = pkgs.rust-bin.stable."1.99.1".default.override {
        extensions = [ "rust-src" ];
        targets = [ "x86_64-unknown-none" ];
      };
      mkosiTools = pkgs.callPackage ./nix/mkosi-tools.nix { };
      initramfs = pkgs.callPackage ./nix/initramfs.nix { };
      workload = pkgs.callPackage ./nix/workload.nix {
        stdenv = pkgs.pkgsStatic.stdenv;
      };
      workloadInitramfs = pkgs.callPackage ./nix/initramfs-workload.nix { };
      workloadRootfs = pkgs.callPackage ./nix/rootfs.nix {
        inherit workload;
      };
      linux = pkgs.callPackage ./nix/linux.nix {
        inherit linuxSource;
        kernelConfig = ./configs/linux-tdx.config;
        ioapicPatch = ./tdx-companion/patches/libkrun-linux-tdx-ioapic-vmcalls.patch;
      };
      tdShim = pkgs.callPackage ./nix/td-shim.nix {
        inherit tdShimSource;
        rustToolchain = tdShimRustToolchain;
        tdShimCargoLock = ./inputs/td-shim-Cargo.lock;
        tdShimLayout = ./layouts/td-shim-32m.json;
      };
      libkrun = pkgs.callPackage ./nix/libkrun.nix {
        inherit rustPlatform libkrunSource;
      };
      qboot = pkgs.callPackage ./nix/qboot.nix {
        inherit libkrunfwSource linux;
      };
      libkrunfw = pkgs.callPackage ./nix/libkrunfw.nix {
        inherit libkrunfwSource linux qboot initramfs;
      };
      libkrunfwWorkload = pkgs.callPackage ./nix/libkrunfw.nix {
        inherit libkrunfwSource linux qboot;
        initramfs = workloadInitramfs;
        pname = "libkrunfw-tdx-workload";
      };
      artifacts = pkgs.runCommand "libkrun-tdx-artifacts" {
        nativeBuildInputs = [ pkgs.python3 ];
      } ''
        mkdir -p "$out/lib" "$out/bin" "$out/qboot"
        cp -a ${libkrun}/lib/. "$out/lib/"
        chmod -R u+w "$out/lib"
        cp -a ${libkrunfw}/lib/. "$out/lib/"
        install -m 0755 ${libkrun}/bin/launch-tee "$out/bin/launch-tee"
        install -m 0644 ${linux}/vmlinux "$out/vmlinux"
        install -m 0644 ${initramfs} "$out/initramfs.cpio.gz"
        install -m 0644 ${qboot} "$out/qboot/tdx-bios.bin"
        install -m 0644 ${tdShim}/td-shim.bin "$out/td-shim-32m.bin"
        install -m 0644 ${./configs/tdx-config-noattest.json} "$out/tdx-config-noattest.json"
        install -m 0644 ${./layouts/td-shim-32m.json} "$out/td-shim-32m.json"
        python ${./scripts/create-tdx-artifact-manifest.py} \
          --libkrun "$out/lib/libkrun-tdx.so.2.0.0" \
          --libkrunfw "$out/lib/libkrunfw-tdx.so.6.1.1" \
          --kernel "$out/vmlinux" \
          --initramfs "$out/initramfs.cpio.gz" \
          --qboot "$out/qboot/tdx-bios.bin" \
          --td-shim "$out/td-shim-32m.bin" \
          --layout "$out/td-shim-32m.json" \
          --launch-tee "$out/bin/launch-tee" \
          --config "$out/tdx-config-noattest.json" \
          --output "$out/manifest.json"
      '';
      workloadArtifacts = pkgs.runCommand "libkrun-tdx-workload-artifacts" {
        nativeBuildInputs = [ pkgs.python3 ];
      } ''
        mkdir -p "$out/lib" "$out/bin" "$out/qboot"
        cp -a ${libkrun}/lib/. "$out/lib/"
        chmod -R u+w "$out/lib"
        cp -a ${libkrunfwWorkload}/lib/. "$out/lib/"
        install -m 0755 ${libkrun}/bin/launch-tee "$out/bin/launch-tee"
        install -m 0644 ${linux}/vmlinux "$out/vmlinux"
        install -m 0644 ${workloadInitramfs} "$out/initramfs.cpio.gz"
        install -m 0644 ${workloadRootfs}/root.raw "$out/root.raw"
        install -m 0644 ${qboot} "$out/qboot/tdx-bios.bin"
        install -m 0644 ${tdShim}/td-shim.bin "$out/td-shim-32m.bin"
        install -m 0644 ${./configs/tdx-config-noattest.json} "$out/tdx-config-noattest.json"
        install -m 0644 ${./layouts/td-shim-32m.json} "$out/td-shim-32m.json"
        python ${./scripts/create-tdx-artifact-manifest.py} \
          --libkrun "$out/lib/libkrun-tdx.so.2.0.0" \
          --libkrunfw "$out/lib/libkrunfw-tdx.so.6.1.1" \
          --kernel "$out/vmlinux" \
          --initramfs "$out/initramfs.cpio.gz" \
          --rootfs "$out/root.raw" \
          --qboot "$out/qboot/tdx-bios.bin" \
          --td-shim "$out/td-shim-32m.bin" \
          --layout "$out/td-shim-32m.json" \
          --launch-tee "$out/bin/launch-tee" \
          --config "$out/tdx-config-noattest.json" \
          --output "$out/manifest.json"
      '';
      testTdx = pkgs.writeShellApplication {
        name = "test-tdx";
        runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.bash ];
        text = builtins.readFile ./scripts/test-tdx.sh;
        runtimeEnv = {
          LIBKRUN_TDX_ARTIFACTS = "${artifacts}";
        };
      };
      testTdxWorkload = pkgs.writeShellApplication {
        name = "test-tdx-workload";
        runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.bash ];
        text = builtins.readFile ./scripts/test-tdx-workload.sh;
        runtimeEnv = {
          LIBKRUN_TDX_ARTIFACTS = "${workloadArtifacts}";
        };
      };
    in {
      packages.${system} = {
        inherit initramfs workload workloadRootfs workloadInitramfs;
        kernel = linux;
        linux = linux;
        libkrun = libkrun;
        libkrunfw = libkrunfw;
        libkrunfw-workload = libkrunfwWorkload;
        qboot = qboot;
        td-shim = tdShim;
        tdx-artifacts = artifacts;
        tdx-workload-artifacts = workloadArtifacts;
        mkosi-tools = mkosiTools;
      };

      apps.${system} = {
        test-tdx = {
          type = "app";
          program = "${testTdx}/bin/test-tdx";
          meta.description = "Run the hardware-gated libkrun TDX boot smoke test";
        };
        test-tdx-workload = {
          type = "app";
          program = "${testTdxWorkload}/bin/test-tdx-workload";
          meta.description = "Run the hardware-gated libkrun TDX workload/TSI smoke test";
        };
      };

      checks.${system} = {
        inherit initramfs workload workloadRootfs workloadInitramfs
          linux libkrun libkrunfw libkrunfwWorkload;
        kernel = linux;
        td-shim = tdShim;
        tdx-artifacts = artifacts;
        tdx-workload-artifacts = workloadArtifacts;
        mkosi-tools = mkosiTools;
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [ mkosiTools pkgs.python3 rustToolchain ];
      };

      lib.${system} = {
        linux = args: pkgs.callPackage ./nix/linux.nix args;
        libkrun = args: pkgs.callPackage ./nix/libkrun.nix args;
        libkrunfw = args: pkgs.callPackage ./nix/libkrunfw.nix args;
        tdShim = args: pkgs.callPackage ./nix/td-shim.nix args;
      };
    };
}
