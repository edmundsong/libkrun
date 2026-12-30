#!/usr/bin/env bash
set -euo pipefail

artifact_dir="${LIBKRUN_TDX_ARTIFACTS:?LIBKRUN_TDX_ARTIFACTS is not set}"
root_image="${LIBKRUN_TDX_ROOT_IMAGE:-}"
data_image="${LIBKRUN_TDX_DATA_IMAGE:-}"
use_qboot="${LIBKRUN_TDX_USE_QBOOT:-0}"
timeout_s="${LIBKRUN_TDX_BOOT_TIMEOUT:-30}"

if ! grep -q tdx_host_platform /proc/cpuinfo 2>/dev/null || [[ ! -r /dev/kvm ]]; then
  echo "TDX host is not available; skipping runtime smoke test" >&2
  exit 0
fi

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
if [[ -z "$root_image" ]]; then
  root_image="$workdir/root.raw"
  truncate -s 64M "$root_image"
fi
if [[ -z "$data_image" ]]; then
  data_image="$workdir/data.raw"
  truncate -s 16M "$data_image"
fi

args=()
if [[ "$use_qboot" != "1" ]]; then
  args+=(--td-shim "$artifact_dir/td-shim-32m.bin")
fi

log="$workdir/guest.log"
set +e
timeout "${timeout_s}s" env LD_LIBRARY_PATH="$artifact_dir/lib" \
  "$artifact_dir/bin/launch-tee" "${args[@]}" \
  "$root_image" "$artifact_dir/tdx-config-noattest.json" "$data_image" \
  >"$log" 2>&1
status=$?
set -e

if grep -q 'TDX_BOOT_OK' "$log"; then
  echo "TDX_BOOT_OK"
  echo "runtime smoke test passed (launcher status: $status)" >&2
  exit 0
fi

cat "$log" >&2
echo "guest did not emit TDX_BOOT_OK" >&2
exit 1
