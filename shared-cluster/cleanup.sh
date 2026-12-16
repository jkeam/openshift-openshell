#!/usr/bin/env bash
#
# Remove everything shared-cluster/install.sh and demo.sh created: the gateway (helm release), the
# namespace with everything in it (images, builds, Jobs, sandboxes, secrets), and the cluster-scoped
# role the chart created. It never touches the Agent Sandbox operator or anything outside the namespace.
#
#   shared-cluster/cleanup.sh          asks for confirmation
#   shared-cluster/cleanup.sh --yes    no questions
#
# Environment variable: NAMESPACE (default: openshell-demo)
set -euo pipefail

NAMESPACE="${NAMESPACE:-openshell-demo}"
NAME=openshell
log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

command -v oc >/dev/null 2>&1 || die "'oc' not found in PATH"
oc whoami >/dev/null 2>&1 || die "Not logged in. Run 'oc login' first."
echo "Cluster:   $(oc whoami --show-server)"
echo "Namespace: $NAMESPACE   (this deletes the whole namespace, including its gateway state and images)"

if [[ "${1:-}" != "--yes" ]]; then
  read -r -p "Type the namespace name to confirm: " answer
  [[ "$answer" == "$NAMESPACE" ]] || die "Not confirmed. Nothing was changed."
fi

log "Removing the gateway release"
if command -v helm >/dev/null 2>&1 && helm status "$NAME" -n "$NAMESPACE" >/dev/null 2>&1; then
  helm uninstall "$NAME" -n "$NAMESPACE"
else
  echo "No helm release '$NAME' in $NAMESPACE."
fi

log "Deleting namespace $NAMESPACE"
oc delete namespace "$NAMESPACE" --ignore-not-found --wait=true --timeout=300s

# The chart's cluster-scoped objects normally go with the helm release. Remove them only if they are
# still ours (annotated with this namespace), so another install's role is never deleted.
owner="$(oc get clusterrole "$NAME-node-reader" -o jsonpath='{.metadata.annotations.meta\.helm\.sh/release-namespace}' 2>/dev/null || true)"
if [[ "$owner" == "$NAMESPACE" ]]; then
  log "Removing leftover cluster role and binding"
  oc delete clusterrole,clusterrolebinding "$NAME-node-reader" --ignore-not-found
fi

log "Done."
