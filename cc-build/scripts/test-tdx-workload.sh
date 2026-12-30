#!/usr/bin/env bash
set -euo pipefail

artifact_dir="${LIBKRUN_TDX_ARTIFACTS:?LIBKRUN_TDX_ARTIFACTS is not set}"
use_qboot="${LIBKRUN_TDX_USE_QBOOT:-0}"
timeout_s="${LIBKRUN_TDX_BOOT_TIMEOUT:-30}"

if ! grep -q tdx_host_platform /proc/cpuinfo 2>/dev/null || [[ ! -r /dev/kvm ]]; then
  echo "TDX host is not available; skipping workload smoke test" >&2
  exit 0
fi

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
root_image="$workdir/root.raw"
install -m 0644 "$artifact_dir/root.raw" "$root_image"
data_image="$workdir/data.raw"
truncate -s 16M "$data_image"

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

if grep -q 'wait-init: root mount ok' "$log" &&
   grep -q 'TDX_SHIM_PROXY_RESPONSE: HTTP/1.1 200 Connection established' "$log" &&
   grep -q 'TDX_SHIM_SMOKE_OK' "$log" &&
   grep -q 'workload exit=exit status: 0' "$log"; then
  grep -E 'wait-init: root mount ok|TDX_SHIM_PROXY_RESPONSE|TDX_SHIM_SMOKE_OK|workload exit=' "$log"
  echo "workload/TSI smoke test passed (launcher status: $status)" >&2
  exit 0
fi

cat "$log" >&2
echo "guest did not produce the required workload/TSI markers" >&2
exit 1
