#!/usr/bin/env bash
#
# Install an OpenShell gateway into ONE namespace of a cluster that already has the Agent Sandbox
# operator (for example an OpenShift AI cluster). Safe to re-run. Undo with shared-cluster/cleanup.sh.
#
# Unlike ../install-openshell.sh this never touches cluster-wide components: it does not apply the
# Agent Sandbox CRDs or controller, so it cannot disturb other users of the cluster.
#
# Optional environment variables:
#   NAMESPACE         where the gateway goes            (default: openshell-demo)
#   GATEWAY_VERSION   NVIDIA chart/gateway version      (default: 0.0.116)
set -euo pipefail

NAMESPACE="${NAMESPACE:-openshell-demo}"
GATEWAY_VERSION="${GATEWAY_VERSION:-0.0.116}"
CHART=oci://ghcr.io/nvidia/openshell/helm-chart
NAME=openshell   # release name and fullname: the Service is "openshell", the cluster role "openshell-node-reader"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

log "Preflight checks"
for c in oc helm openssl; do command -v "$c" >/dev/null 2>&1 || die "'$c' not found in PATH"; done
oc whoami >/dev/null 2>&1 || die "Not logged in. Run 'oc login' first."
echo "Cluster: $(oc whoami --show-server)"
echo "User:    $(oc whoami)"
[[ "$(oc auth can-i create clusterroles 2>/dev/null || true)" == "yes" ]] \
  || die "You need permission to create cluster roles (the chart creates one). Ask a cluster admin."

oc get crd sandboxes.agents.x-k8s.io >/dev/null 2>&1 \
  || die "The Agent Sandbox CRDs are not installed. This script deliberately does not install them (they are cluster-wide). Ask a cluster admin to install the Agent Sandbox operator, or use ../install-openshell.sh on a cluster you own."
[[ -n "$(oc get deploy -A -o name 2>/dev/null | grep agent-sandbox-controller || true)" ]] \
  || echo "WARNING: no agent-sandbox-controller Deployment found. Sandboxes will not start without it." >&2

# The chart creates a cluster-scoped ClusterRole "<name>-node-reader". Don't clobber another install's.
owner="$(oc get clusterrole "$NAME-node-reader" -o jsonpath='{.metadata.annotations.meta\.helm\.sh/release-namespace}' 2>/dev/null || true)"
if oc get clusterrole "$NAME-node-reader" >/dev/null 2>&1 && [[ "$owner" != "$NAMESPACE" ]]; then
  die "ClusterRole $NAME-node-reader already exists and belongs to another install (namespace '${owner:-unknown}'). Two gateways with the same name can't coexist on one cluster."
fi

if [[ -z "$(oc get storageclass -o jsonpath='{range .items[*]}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}' | grep true || true)" ]]; then
  echo "WARNING: no default StorageClass found; the gateway's volume may stay Pending." >&2
fi

log "Ensuring namespace '$NAMESPACE' exists"
oc get project "$NAMESPACE" >/dev/null 2>&1 || oc create namespace "$NAMESPACE" >/dev/null

log "Ensuring the JWT signing key Secret exists"
# The gateway signs sandbox tokens with this key. It must exist before the gateway starts and is
# never regenerated: replacing it would invalidate the tokens of running sandboxes.
if oc -n "$NAMESPACE" get secret "$NAME-jwt-keys" >/dev/null 2>&1; then
  echo "Secret $NAME-jwt-keys already exists, leaving it alone."
else
  K="$(mktemp -d)"; trap 'rm -rf "$K"' EXIT
  openssl genpkey -algorithm ed25519 -out "$K/signing.pem" 2>/dev/null
  openssl pkey -in "$K/signing.pem" -pubout -out "$K/public.pem"
  openssl pkey -pubin -in "$K/public.pem" -outform DER -out "$K/public.der"
  # kid = base64url(sha256(public key DER)), the format the gateway expects
  openssl dgst -sha256 -binary "$K/public.der" | base64 | tr '+/' '-_' | tr -d '=\n' > "$K/kid"
  oc -n "$NAMESPACE" create secret generic "$NAME-jwt-keys" \
    --from-file=signing.pem="$K/signing.pem" --from-file=public.pem="$K/public.pem" --from-file=kid="$K/kid" >/dev/null
  echo "Created Secret $NAME-jwt-keys."
fi

log "Installing the OpenShell chart ${GATEWAY_VERSION}"
# TLS and login are off: evaluation only. fsGroup/runAsUser=null lets OpenShift SCCs assign IDs.
helm upgrade --install "$NAME" "$CHART" --version "$GATEWAY_VERSION" --namespace "$NAMESPACE" \
  --set fullnameOverride="$NAME" --set pkiInitJob.enabled=false \
  --set server.disableTls=true --set server.auth.allowUnauthenticatedUsers=true \
  --set podSecurityContext.fsGroup=null --set securityContext.runAsUser=null

log "Letting sandbox pods run"
# Without this, SCC admission refuses sandbox pods and a sandbox sits in "Requesting compute".
# It is a RoleBinding in this namespace only.
oc -n "$NAMESPACE" create rolebinding "$NAME-sandbox-privileged-scc" \
  --clusterrole=system:openshift:scc:privileged --serviceaccount="$NAMESPACE:$NAME-sandbox" \
  --dry-run=client -o yaml | oc apply -f - >/dev/null

log "Waiting for the gateway to roll out"
for _ in $(seq 1 30); do oc -n "$NAMESPACE" get statefulset/"$NAME" >/dev/null 2>&1 && break; sleep 2; done
oc -n "$NAMESPACE" rollout status statefulset/"$NAME" --timeout=300s

log "Done! The gateway is at http://$NAME.$NAMESPACE.svc.cluster.local:8080"
cat <<EOF

Next (see shared-cluster/README.md):
  export NAMESPACE=$NAMESPACE PI_BASE_URL=https://<model host>/<path>/v1 PI_MODEL=<model id>
  shared-cluster/demo.sh all
EOF
