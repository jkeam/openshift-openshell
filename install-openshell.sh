#!/usr/bin/env bash
#
# Install NVIDIA OpenShell on the OpenShift cluster you are currently logged in to.
#
# Steps:
#   1. Preflight checks (oc, helm, cluster-admin login)
#   2. Create the namespace
#   3. Install the Agent Sandbox CRDs + controller (kubernetes-sigs/agent-sandbox)
#   4. Install the OpenShell Helm chart (TLS off, evaluation setup)
#   5. Wait for the gateway to roll out
#
# Configuration is via environment variables (see README.md). Run with --help for the list.

set -euo pipefail

# ---- Configuration (override via environment) -------------------------------
NAMESPACE="${NAMESPACE:-openshell}"
RELEASE_NAME="${RELEASE_NAME:-openshell}"
CHART_REF="${CHART_REF:-oci://quay.io/ai-openshell/charts/openshell}"
CHART_VERSION="${CHART_VERSION:-0.1.12}"
AGENT_SANDBOX_VERSION="${AGENT_SANDBOX_VERSION:-v0.5.4}"
ALLOW_UNAUTHENTICATED="${ALLOW_UNAUTHENTICATED:-true}"   # evaluation only
GRANT_PRIVILEGED_SCC="${GRANT_PRIVILEGED_SCC:-false}"    # not needed per official docs
EXTERNAL_DB_SECRET="${EXTERNAL_DB_SECRET:-}"             # name of a secret holding key "uri"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-300s}"

AGENT_SANDBOX_URL="https://github.com/kubernetes-sigs/agent-sandbox/releases/download/${AGENT_SANDBOX_VERSION}/sandbox-with-extensions.yaml"

usage() {
  cat <<EOF
Usage: $(basename "$0") [--help]

Installs OpenShell into the OpenShift cluster your current 'oc' context points at.

Environment variables (defaults in brackets):
  NAMESPACE               [${NAMESPACE}]
  RELEASE_NAME            [${RELEASE_NAME}]
  CHART_REF               [${CHART_REF}]
  CHART_VERSION           [${CHART_VERSION}]
  AGENT_SANDBOX_VERSION   [${AGENT_SANDBOX_VERSION}]
  ALLOW_UNAUTHENTICATED   [${ALLOW_UNAUTHENTICATED}]  Allow unauthenticated users (evaluation only)
  GRANT_PRIVILEGED_SCC    [${GRANT_PRIVILEGED_SCC}]  Grant 'privileged' SCC to the openshell-sandbox SA
  EXTERNAL_DB_SECRET      [unset]  Secret (key 'uri') with a Postgres URI; switches to a Deployment
  ROLLOUT_TIMEOUT         [${ROLLOUT_TIMEOUT}]
EOF
}

log()  { printf '\n==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  "") ;;
  *) usage >&2; exit 2 ;;
esac

# ---- Preflight --------------------------------------------------------------
log "Preflight checks"
command -v oc   >/dev/null 2>&1 || die "'oc' not found in PATH"
command -v helm >/dev/null 2>&1 || die "'helm' not found in PATH (Helm 3.x required)"

oc whoami >/dev/null 2>&1 || die "Not logged in. Run 'oc login' first."
echo "Cluster: $(oc whoami --show-server)"
echo "User:    $(oc whoami)"

# Cluster-admin check: can this user do everything everywhere?
if [[ "$(oc auth can-i '*' '*' --all-namespaces 2>/dev/null || true)" != "yes" ]]; then
  die "Current user is not a cluster admin (needed to install CRDs and cluster-scoped resources)."
fi

if [[ -n "$EXTERNAL_DB_SECRET" ]]; then
  oc -n "$NAMESPACE" get secret "$EXTERNAL_DB_SECRET" >/dev/null 2>&1 \
    || die "EXTERNAL_DB_SECRET='$EXTERNAL_DB_SECRET' not found in namespace '$NAMESPACE'. Create it first:
  oc create secret generic $EXTERNAL_DB_SECRET -n $NAMESPACE --from-literal=uri='postgresql://user:pass@host:5432/dbname'"
fi

if ! oc get storageclass -o jsonpath='{range .items[*]}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}' | grep -q true; then
  echo "WARNING: no default StorageClass found. Set server.dataStorageClass and" >&2
  echo "         server.workspaceStorageClass yourself (edit the helm args in this script)." >&2
fi

# ---- Namespace --------------------------------------------------------------
log "Ensuring namespace '$NAMESPACE' exists"
if oc get project "$NAMESPACE" >/dev/null 2>&1; then
  echo "Namespace already exists, reusing it."
else
  oc new-project "$NAMESPACE" >/dev/null
  echo "Created."
fi

if [[ "$GRANT_PRIVILEGED_SCC" == "true" ]]; then
  log "Granting 'privileged' SCC to service account openshell-sandbox"
  oc adm policy add-scc-to-user privileged -z openshell-sandbox -n "$NAMESPACE"
fi

# ---- Agent Sandbox CRDs + controller ---------------------------------------
log "Installing Agent Sandbox ${AGENT_SANDBOX_VERSION} (CRDs + controller)"
oc apply -f "$AGENT_SANDBOX_URL"

# ---- OpenShell chart --------------------------------------------------------
log "Installing OpenShell chart ${CHART_VERSION} as release '${RELEASE_NAME}'"
HELM_ARGS=(
  --version "$CHART_VERSION"
  --namespace "$NAMESPACE"
  --set server.disableTls=true
  --set "server.auth.allowUnauthenticatedUsers=${ALLOW_UNAUTHENTICATED}"
  # Let OpenShift SCCs assign fsGroup / runAsUser
  --set podSecurityContext.fsGroup=null
  --set securityContext.runAsUser=null
)
WORKLOAD_KIND="statefulset"
if [[ -n "$EXTERNAL_DB_SECRET" ]]; then
  HELM_ARGS+=(--set "server.externalDbSecret=${EXTERNAL_DB_SECRET}" --set workload.kind=deployment)
  WORKLOAD_KIND="deployment"
fi

# 'upgrade --install' makes the script safe to re-run.
if ! helm upgrade --install "$RELEASE_NAME" "$CHART_REF" "${HELM_ARGS[@]}"; then
  cat >&2 <<HINT

ERROR: helm install/upgrade failed.
If the error mentions "updates to statefulset spec ... are forbidden", the new chart
version changes immutable StatefulSet fields and cannot be upgraded in place. Clean
reinstall (DELETES gateway state):
  helm uninstall ${RELEASE_NAME} -n ${NAMESPACE}
  oc -n ${NAMESPACE} delete pvc --all
  $(basename "$0")
HINT
  exit 1
fi

# ---- Wait -------------------------------------------------------------------
log "Waiting for ${WORKLOAD_KIND}/${RELEASE_NAME} to roll out"
# The workload may not exist for a moment right after helm returns.
for _ in $(seq 1 30); do
  oc -n "$NAMESPACE" get "$WORKLOAD_KIND/$RELEASE_NAME" >/dev/null 2>&1 && break
  sleep 2
done
oc -n "$NAMESPACE" rollout status "$WORKLOAD_KIND/$RELEASE_NAME" --timeout="$ROLLOUT_TIMEOUT"

log "Done! OpenShell is installed in namespace '${NAMESPACE}'."
cat <<EOF

Try it out (plaintext HTTP, evaluation only):

  # terminal 1
  oc -n ${NAMESPACE} port-forward svc/${RELEASE_NAME} 8080:8080

  # terminal 2 (needs the openshell CLI)
  openshell gateway add http://127.0.0.1:8080 --local --name openshift
  openshell status
EOF
