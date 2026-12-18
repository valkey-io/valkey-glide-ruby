#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || ! -f "$1" ]]; then
  printf 'Usage: %s <path-to-glide.gem> [docker-build-options...]\n' "$0" >&2
  exit 2
fi

gem=$1
shift
skill_scripts=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
context=$(mktemp -d)
trap 'rm -rf "$context"' EXIT

cp -- "$gem" "$context/client.gem"
cp -- "$skill_scripts/run-probe.sh" "$context/"
docker build --tag nightly-bug-bash --file "$skill_scripts/Dockerfile" "$@" "$context"
