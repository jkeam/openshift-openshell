#!/usr/bin/env bash
#
# Install NVIDIA OpenShell on the OpenShift cluster you are currently logged in to (as cluster admin).
# Safe to re-run.
#
# Optional environment variables:
#   CHART_VERSION           OpenShell Helm chart version   (default below)
#   AGENT_SANDBOX_VERSION   Agent Sandbox release          (default below)

set -euo pipefail

CHART_VERSION="${CHART_VERSION:-0.1.12}"
AGENT_SANDBOX_VERSION="${AGENT_SANDBOX_VERSION:-v0.5.4}"

NAMESPACE=openshell
CHART=oci://quay.io/ai-openshell/charts/openshell
AGENT_SANDBOX_URL="https://github.com/kubernetes-sigs/agent-sandbox/releases/download/${AGENT_SANDBOX_VERSION}/sandbox-with-extensions.yaml"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

log "Preflight checks"
command -v oc   >/dev/null 2>&1 || die "'oc' not found in PATH"
command -v helm >/dev/null 2>&1 || die "'helm' not found in PATH (Helm 3.x required)"
oc whoami >/dev/null 2>&1 || die "Not logged in. Run 'oc login' first."
echo "Cluster: $(oc whoami --show-server)"
echo "User:    $(oc whoami)"
[[ "$(oc auth can-i '*' '*' --all-namespaces 2>/dev/null || true)" == "yes" ]] \
  || die "Current user is not a cluster admin (needed to install CRDs and cluster-scoped resources)."

if ! oc get storageclass -o jsonpath='{range .items[*]}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}' | grep -q true; then
  echo "WARNING: no default StorageClass found. Set server.dataStorageClass and" >&2
  echo "         server.workspaceStorageClass yourself (edit the helm args in this script)." >&2
fi

log "Ensuring namespace '$NAMESPACE' exists"
oc get project "$NAMESPACE" >/dev/null 2>&1 || oc create namespace "$NAMESPACE" >/dev/null

log "Installing Agent Sandbox ${AGENT_SANDBOX_VERSION} (CRDs + controller)"
oc apply -f "$AGENT_SANDBOX_URL"

log "Installing OpenShell chart ${CHART_VERSION}"
# TLS and login are off: evaluation only. fsGroup/runAsUser=null lets OpenShift SCCs assign IDs.
if ! helm upgrade --install openshell "$CHART" \
    --version "$CHART_VERSION" --namespace "$NAMESPACE" \
    --set server.disableTls=true \
    --set server.auth.allowUnauthenticatedUsers=true \
    --set podSecurityContext.fsGroup=null \
    --set securityContext.runAsUser=null; then
  cat >&2 <<HINT

ERROR: helm install/upgrade failed.
If the error mentions "updates to statefulset spec ... are forbidden", the new chart
version changes immutable StatefulSet fields and cannot be upgraded in place. Clean
reinstall (DELETES gateway state):
  helm uninstall openshell -n ${NAMESPACE}
  oc -n ${NAMESPACE} delete pvc --all
  $(basename "$0")
HINT
  exit 1
fi

log "Waiting for the gateway to roll out"
# The StatefulSet may not exist for a moment right after helm returns.
for _ in $(seq 1 30); do
  oc -n "$NAMESPACE" get statefulset/openshell >/dev/null 2>&1 && break
  sleep 2
done
oc -n "$NAMESPACE" rollout status statefulset/openshell --timeout=300s

log "Done! OpenShell is installed in namespace '${NAMESPACE}'."
cat <<EOF

Next steps (see README.md):
  pi/build-image.sh                   # the agent image
  runner/build-image.sh               # the image that runs the demos
  runner/set-api-key.sh --clipboard   # store your model API key
  oc apply -f runner/job.yaml && oc -n ${NAMESPACE} logs -f job/openshell-demo
EOF
