#!/usr/bin/env bash
# Build the runner image in-cluster as <ns>/openshell-runner:latest. Safe to re-run.
# Optional env vars (defaults live in runner/Dockerfile): NAMESPACE (default openshell),
# OPENSHELL_VERSION and OPENSHELL_REPO (CLI release to download; set these to match an existing gateway).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAMESPACE="${NAMESPACE:-openshell}"
CTX="$(mktemp -d)"; trap 'rm -rf "$CTX"' EXIT
cp "$ROOT/runner/run.sh" "$ROOT/runner/provider-setup.sh" "$ROOT/interactive/start-sandbox.sh" "$CTX/"
cp "$ROOT/pi/"{allow-model.sh,policy.yaml,test-policy.sh,test-agent.sh,pi-run.sh,provider-maas.yaml} "$CTX/"
# Binary builds ignore `oc start-build --build-arg`, so set the ARG defaults in the Dockerfile copy instead.
sed -e "s|^ARG OPENSHELL_VERSION=.*|ARG OPENSHELL_VERSION=${OPENSHELL_VERSION:-$(sed -n 's/^ARG OPENSHELL_VERSION=//p' "$ROOT/runner/Dockerfile")}|" \
    -e "s|^ARG OPENSHELL_REPO=.*|ARG OPENSHELL_REPO=${OPENSHELL_REPO:-$(sed -n 's/^ARG OPENSHELL_REPO=//p' "$ROOT/runner/Dockerfile")}|" \
    "$ROOT/runner/Dockerfile" > "$CTX/Dockerfile"
oc -n "$NAMESPACE" get bc/openshell-runner >/dev/null 2>&1 \
  || oc -n "$NAMESPACE" new-build --name openshell-runner --binary --strategy=docker
oc -n "$NAMESPACE" start-build openshell-runner --from-dir="$CTX" --follow --wait
