#!/usr/bin/env bash
# Usage: utils/run-modules-ci-locally.sh
#
# Runs the module tests against the same image and Search settings as CI's module-tests job
# (.github/workflows/ci.yml). Keep IMAGE, ENGINE_VERSION, and SEARCH_MODULE_ARGS in sync with it.
#
# Environment variables:
#   CLUSTER_PORT_START  First of six cluster ports (default 8101)
#   STANDALONE_PORT     Standalone port (default 6489)
#
# Required tools: docker (on macOS, Docker Desktop with host networking enabled), valkey-cli.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH_DIR="${REPO_ROOT}/.module-ci-local-scratch"
mkdir -p "$SCRATCH_DIR"

IMAGE="valkey/valkey-bundle:9.2.0"
ENGINE_VERSION="9.2"
SEARCH_MODULE_ARGS="--emulate-release 1.3.0"
CLUSTER_PORT_START="${CLUSTER_PORT_START:-8101}"
STANDALONE_PORT="${STANDALONE_PORT:-6489}"

cleanup() {
    echo "=== Tearing down module containers ==="
    docker rm -f valkey-rb-modules-standalone >/dev/null 2>&1 || true
    for port in $(seq "$CLUSTER_PORT_START" "$((CLUSTER_PORT_START + 5))"); do
        docker rm -f "valkey-rb-modules-cluster-${port}" >/dev/null 2>&1 || true
    done
}
trap cleanup EXIT

echo "=== Starting module servers (IMAGE=${IMAGE}, SEARCH_MODULE_ARGS=${SEARCH_MODULE_ARGS}) ==="
export IMAGE ENGINE_VERSION SEARCH_MODULE_ARGS CLUSTER_PORT_START STANDALONE_PORT SCRATCH_DIR
ENV_CAPTURE="${SCRATCH_DIR}/env-capture"
GITHUB_ENV="$ENV_CAPTURE" "${REPO_ROOT}/utils/start-valkey-docker-modules.sh"
# shellcheck disable=SC1090
source "$ENV_CAPTURE"
rm -f "$ENV_CAPTURE"

echo "=== Liveness: valkey_version, MODULE LIST, search.emulate-release ==="
for port in "$STANDALONE_PORT" $(seq "$CLUSTER_PORT_START" "$((CLUSTER_PORT_START + 5))"); do
    echo "--- port $port ---"
    valkey-cli -p "$port" INFO server | grep -i valkey_version
    valkey-cli -p "$port" MODULE LIST
    valkey-cli -p "$port" CONFIG GET search.emulate-release
done

echo "=== Running module tests ==="
cd "$REPO_ROOT"
MODULES_STANDALONE_ENDPOINT="$MODULES_STANDALONE_ENDPOINT" \
    MODULES_CLUSTER_ENDPOINTS="$MODULES_CLUSTER_ENDPOINTS" \
    bundle exec rake test:modules
