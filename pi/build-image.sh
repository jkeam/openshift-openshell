#!/usr/bin/env bash
# Build the pi agent image inside the cluster (OpenShift binary build) and push it to the
# internal registry as <ns>/pi-agent:latest. Builds on the cluster's CPU architecture, so no
# local Docker/Podman is needed. Safe to re-run.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="${NAMESPACE:-openshell}"
PI_VERSION="${PI_VERSION:-latest}"

oc -n "$NAMESPACE" get bc/pi-agent >/dev/null 2>&1 \
  || oc -n "$NAMESPACE" new-build --name pi-agent --binary --strategy=docker
oc -n "$NAMESPACE" start-build pi-agent --from-dir="$HERE" \
  --build-arg "PI_VERSION=${PI_VERSION}" --follow
echo
echo "Image: image-registry.openshift-image-registry.svc:5000/${NAMESPACE}/pi-agent:latest"
