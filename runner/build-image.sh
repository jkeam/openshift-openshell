#!/usr/bin/env bash
# Build the runner image in-cluster as <ns>/openshell-runner:latest. Safe to re-run.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAMESPACE=openshell
CTX="$(mktemp -d)"; trap 'rm -rf "$CTX"' EXIT
cp "$ROOT/runner/Dockerfile" "$ROOT/runner/run.sh" "$ROOT/runner/provider-setup.sh" "$ROOT/interactive/start-sandbox.sh" "$CTX/"
cp "$ROOT/pi/"{policy.yaml,test-policy.sh,test-agent.sh,pi-run.sh,provider-maas.yaml} "$CTX/"
oc -n "$NAMESPACE" get bc/openshell-runner >/dev/null 2>&1 \
  || oc -n "$NAMESPACE" new-build --name openshell-runner --binary --strategy=docker
oc -n "$NAMESPACE" start-build openshell-runner --from-dir="$CTX" --follow
