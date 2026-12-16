#!/usr/bin/env bash
set -euo pipefail

work=$(mktemp -d)
fixture=${CLUSTER_MANAGER:-/opt/cluster_manager.py}
export CLUSTERS_FOLDER="$work/clusters"

cleanup() {
  timeout 5s python3 "$fixture" stop --prefix nightly >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

if ! timeout 15s python3 "$fixture" start -r 0 -p 6379 --prefix nightly >"$work/valkey-start.log" 2>&1; then
  cat "$work/valkey-start.log" >&2
  exit 70
fi

ulimit -c 0
ulimit -f 32
status=0
timeout -k 2s 12s ruby - >"$work/probe.out" 2>"$work/probe.err" || status=$?
cat "$work/probe.out"
cat "$work/probe.err" >&2
# Reserve 70 for fixture failures and 125–127 for Docker failures.
if [[ "$status" != 0 ]]; then
  echo "Ruby exit status: $status" >&2
  exit 1
fi
