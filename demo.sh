#!/usr/bin/env bash
#
# Everything after the gateway is installed. Settings come from .env (copy .env.example) or your shell.
#
#   ./demo.sh build                build the pi and runner images inside the cluster
#   ./demo.sh key [--clipboard]    store the model API key (Secret maas-token): from MAAS_API_KEY if set,
#                                  else the clipboard (macOS) or a prompt
#   ./demo.sh run                  run the demo Job and show its log
#   ./demo.sh interactive          start the toolbox pod and open interactive pi (see docs/GUIDE.md)
#   ./demo.sh all [--clipboard]    build, key, run
#   ./demo.sh clean                delete the Job, toolbox pod, sandbox "demo" and the key Secret
#   ./demo.sh shared-install       install ONLY a gateway (chart 0.0.x) into $NAMESPACE, for a cluster that
#                                  already has the Agent Sandbox operator. Never touches cluster-wide parts.
#   ./demo.sh shared-cleanup [--yes]   remove that gateway and delete $NAMESPACE
set -euo pipefail
cd "$(dirname "$0")"

# Load .env without overriding variables already set in your shell.
if [[ -f .env ]]; then
  while IFS='=' read -r k v || [[ -n "$k" ]]; do
    [[ "$k" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && -z "${!k:-}" ]] || continue
    v="${v#[\"\']}"; v="${v%[\"\']}"; export "$k=$v"
  done < .env
fi
NAMESPACE="${NAMESPACE:-openshell}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %b\n' "$*" >&2; exit 1; }
hint() {
  case "$1" in
    PI_BASE_URL) echo "the model's OpenAI-compatible base URL, e.g. https://maas.apps.example.com/llm/my-model/v1" ;;
    PI_MODEL)    echo "the model id, e.g. qwen3-4b-instruct" ;;
  esac
}
# Stop at once if a required setting is missing, naming every missing one.
need() {
  local v miss=""
  for v in "$@"; do [[ -n "${!v:-}" ]] || miss="$miss\n  $v: $(hint "$v")"; done
  [[ -z "$miss" ]] || die "missing required setting(s):$miss\nSet them in .env (copy .env.example to .env) or export them in your shell."
}
need_key() { oc -n "$NAMESPACE" get secret maas-token >/dev/null 2>&1 || die "no model key in namespace '$NAMESPACE'. Run: ./demo.sh key"; }
esc() { printf %s "$1" | sed 's/[&|\\]/\\&/g'; }
# Fill the ${...} placeholders of a YAML file.
render() {
  sed -e "s|\${NAMESPACE}|$(esc "$NAMESPACE")|g" -e "s|\${PI_BASE_URL}|$(esc "${PI_BASE_URL:-}")|g" \
      -e "s|\${PI_MODEL}|$(esc "${PI_MODEL:-}")|g" "$1"
}
oc_ns() { oc -n "$NAMESPACE" "$@"; }

build_image() { # NAME DIR
  oc_ns get bc/"$1" >/dev/null 2>&1 || oc_ns new-build --name "$1" --binary --strategy=docker
  oc_ns start-build "$1" --from-dir="$2" --follow --wait
}

cmd_build() {
  # The runner's CLI must be the same version as the gateway (0.0.x releases live in another GitHub repo).
  local ver="${GATEWAY_VERSION:-0.1.12}" repo=ai-openshell/openshell ctx
  [[ "$ver" != 0.0.* ]] || repo=NVIDIA/OpenShell
  oc get project "$NAMESPACE" >/dev/null 2>&1 || die "namespace '$NAMESPACE' not found. Install the gateway first (./install-openshell.sh or ./demo.sh shared-install), or fix NAMESPACE."
  log "Building the pi image in $NAMESPACE"
  build_image pi-agent pi
  log "Building the runner image in $NAMESPACE (CLI $ver from $repo)"
  ctx="$(mktemp -d)"
  cp runner/run.sh pi/policy.yaml pi/pi-run.sh pi/provider-maas.yaml "$ctx/"
  sed -e "s|^ARG OPENSHELL_VERSION\$|ARG OPENSHELL_VERSION=$ver|" -e "s|^ARG OPENSHELL_REPO\$|ARG OPENSHELL_REPO=$repo|" \
    runner/Dockerfile > "$ctx/Dockerfile"
  build_image openshell-runner "$ctx"; rm -rf "$ctx"
}

# The key goes into a Secret; the Job/toolbox hand it to the gateway (the sandbox only ever sees a placeholder).
cmd_key() {
  local key="" old
  if [[ -n "${MAAS_API_KEY:-}" ]]; then
    key="$MAAS_API_KEY"                      # from .env or your shell
  elif [[ "${1:-}" == "--clipboard" ]]; then
    key="$(pbpaste)"
  elif [[ -t 0 ]]; then
    # Terminals in line mode cut input at ~1024 characters on macOS, and a MaaS token is longer.
    old="$(stty -g)"; trap 'stty "$old"' EXIT
    stty -icanon; printf 'Paste the API key (hidden), then press Enter: '
    IFS= read -rs key; stty "$old"; echo
  else
    IFS= read -r key
  fi
  key="$(printf %s "$key" | tr -d '[:space:]')"
  [[ -n "$key" ]] || die "no key entered."
  echo "Got a key of ${#key} characters."
  if [[ "$key" == eyJ* && "$(printf %s "$key" | tr -cd . | wc -c | tr -d ' ')" != 2 ]]; then
    echo "WARNING: this looks like a JWT but is incomplete (it should have 2 dots). It may be truncated." >&2
  fi
  # --from-file=/dev/stdin keeps the key out of the process arguments
  printf %s "$key" | oc_ns create secret generic maas-token --from-file=token=/dev/stdin --dry-run=client -o yaml | oc apply -f - >/dev/null
  echo "Stored in Secret maas-token in namespace $NAMESPACE."
}

cmd_run() {
  need PI_BASE_URL PI_MODEL; need_key
  log "Running the demo Job in $NAMESPACE"
  oc_ns delete job openshell-demo --ignore-not-found >/dev/null
  render runner/job.yaml | oc apply -f - >/dev/null
  for _ in $(seq 1 60); do [[ -n "$(oc_ns get pod -l job-name=openshell-demo -o name 2>/dev/null)" ]] && break; sleep 2; done
  oc_ns wait --for=condition=ready pod -l job-name=openshell-demo --timeout=180s >/dev/null 2>&1 || true
  oc_ns logs -f job/openshell-demo || true
  for _ in $(seq 1 30); do
    s="$(oc_ns get job openshell-demo -o jsonpath='{.status.succeeded}' 2>/dev/null || true)"
    f="$(oc_ns get job openshell-demo -o jsonpath='{.status.failed}' 2>/dev/null || true)"
    [[ -n "$s$f" ]] && break; sleep 2
  done
  [[ "${s:-}" == "1" ]] || die "the demo Job did not succeed. See the log above."
  echo; echo "Demo passed."
}

cmd_interactive() {
  need PI_BASE_URL PI_MODEL; need_key
  log "Starting the toolbox pod in $NAMESPACE"
  oc_ns delete pod toolbox --ignore-not-found >/dev/null
  render runner/toolbox.yaml | oc apply -f - >/dev/null
  oc_ns wait --for=condition=ready pod/toolbox --timeout=180s >/dev/null
  echo "Opening pi. Exit pi to come back. For the policy change, use a second terminal: see docs/GUIDE.md."
  exec oc -n "$NAMESPACE" exec -it toolbox -- /opt/pi/run.sh interactive
}

cmd_clean() {
  oc_ns exec toolbox -- openshell sandbox delete demo >/dev/null 2>&1 || true
  oc_ns delete job/openshell-demo pod/toolbox secret/maas-token --ignore-not-found
}

# ---- Shared cluster: a gateway only, in one namespace (chart 0.0.x) ----
GATEWAY_RELEASE=openshell   # release and fullname: the Service is "openshell", the cluster role "openshell-node-reader"

cmd_shared_install() {
  local ver="${GATEWAY_VERSION:-0.0.116}" owner k
  for c in oc helm openssl; do command -v "$c" >/dev/null 2>&1 || die "'$c' not found in PATH"; done
  log "Preflight checks"
  echo "Cluster: $(oc whoami --show-server)   User: $(oc whoami)"
  [[ "$(oc auth can-i create clusterroles 2>/dev/null || true)" == "yes" ]] \
    || die "you need permission to create cluster roles (the chart creates one). Ask a cluster admin."
  oc get crd sandboxes.agents.x-k8s.io >/dev/null 2>&1 \
    || die "the Agent Sandbox CRDs are not installed. This deliberately does not install them (they are cluster-wide). Ask a cluster admin, or use ./install-openshell.sh on a cluster you own."
  oc get deploy -A -o name 2>/dev/null | grep -q agent-sandbox-controller \
    || echo "WARNING: no agent-sandbox-controller Deployment found. Sandboxes will not start without it." >&2
  # The chart creates a cluster-scoped ClusterRole. Don't clobber another install's.
  owner="$(oc get clusterrole "$GATEWAY_RELEASE-node-reader" -o jsonpath='{.metadata.annotations.meta\.helm\.sh/release-namespace}' 2>/dev/null || true)"
  if oc get clusterrole "$GATEWAY_RELEASE-node-reader" >/dev/null 2>&1 && [[ "$owner" != "$NAMESPACE" ]]; then
    die "ClusterRole $GATEWAY_RELEASE-node-reader belongs to another install (namespace '${owner:-unknown}'). Two gateways with this name can't coexist; use the existing one."
  fi
  oc get project "$NAMESPACE" >/dev/null 2>&1 || oc create namespace "$NAMESPACE" >/dev/null

  # The gateway signs sandbox tokens with this key. It must exist before the gateway starts and is never
  # regenerated: replacing it would invalidate the tokens of running sandboxes.
  if ! oc_ns get secret "$GATEWAY_RELEASE-jwt-keys" >/dev/null 2>&1; then
    log "Creating the JWT signing key Secret"
    k="$(mktemp -d)"
    openssl genpkey -algorithm ed25519 -out "$k/signing.pem" 2>/dev/null
    openssl pkey -in "$k/signing.pem" -pubout -out "$k/public.pem"
    openssl pkey -pubin -in "$k/public.pem" -outform DER -out "$k/public.der"
    # kid = base64url(sha256(public key DER)), the format the gateway expects
    openssl dgst -sha256 -binary "$k/public.der" | base64 | tr '+/' '-_' | tr -d '=\n' > "$k/kid"
    oc_ns create secret generic "$GATEWAY_RELEASE-jwt-keys" \
      --from-file=signing.pem="$k/signing.pem" --from-file=public.pem="$k/public.pem" --from-file=kid="$k/kid" >/dev/null
    rm -rf "$k"
  fi

  log "Installing the OpenShell chart $ver into $NAMESPACE"
  # TLS and login are off: evaluation only. fsGroup/runAsUser=null lets OpenShift SCCs assign IDs.
  helm upgrade --install "$GATEWAY_RELEASE" oci://ghcr.io/nvidia/openshell/helm-chart --version "$ver" --namespace "$NAMESPACE" \
    --set fullnameOverride="$GATEWAY_RELEASE" --set pkiInitJob.enabled=false \
    --set server.disableTls=true --set server.auth.allowUnauthenticatedUsers=true \
    --set podSecurityContext.fsGroup=null --set securityContext.runAsUser=null

  # Without this, SCC admission refuses sandbox pods ("Requesting compute" forever). A RoleBinding in this namespace only.
  oc_ns create rolebinding "$GATEWAY_RELEASE-sandbox-privileged-scc" \
    --clusterrole=system:openshift:scc:privileged --serviceaccount="$NAMESPACE:$GATEWAY_RELEASE-sandbox" \
    --dry-run=client -o yaml | oc apply -f - >/dev/null

  log "Waiting for the gateway to roll out"
  for _ in $(seq 1 30); do oc_ns get statefulset/"$GATEWAY_RELEASE" >/dev/null 2>&1 && break; sleep 2; done
  oc_ns rollout status statefulset/"$GATEWAY_RELEASE" --timeout=300s
  echo "Done. Next: set GATEWAY_VERSION=$ver in .env, then ./demo.sh all"
}

cmd_shared_cleanup() {
  # Removes the helm release and the namespace. Never touches the Agent Sandbox operator.
  echo "Cluster:   $(oc whoami --show-server)"
  echo "Namespace: $NAMESPACE   (this deletes the whole namespace: gateway state, images, Jobs, sandboxes, secrets)"
  if [[ "${1:-}" != "--yes" ]]; then
    read -r -p "Type the namespace name to confirm: " answer
    [[ "$answer" == "$NAMESPACE" ]] || die "not confirmed. Nothing was changed."
  fi
  if command -v helm >/dev/null 2>&1 && helm status "$GATEWAY_RELEASE" -n "$NAMESPACE" >/dev/null 2>&1; then
    helm uninstall "$GATEWAY_RELEASE" -n "$NAMESPACE"
  fi
  oc delete namespace "$NAMESPACE" --ignore-not-found --wait=true --timeout=300s
  # Remove the chart's cluster role only if it is still ours (annotated with this namespace).
  if [[ "$(oc get clusterrole "$GATEWAY_RELEASE-node-reader" -o jsonpath='{.metadata.annotations.meta\.helm\.sh/release-namespace}' 2>/dev/null || true)" == "$NAMESPACE" ]]; then
    oc delete clusterrole,clusterrolebinding "$GATEWAY_RELEASE-node-reader" --ignore-not-found
  fi
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "$cmd" in build|key|run|interactive|all|clean|shared-install|shared-cleanup) ;; *) sed -n '3,14p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;; esac
command -v oc >/dev/null 2>&1 || die "'oc' not found in PATH"
oc whoami >/dev/null 2>&1 || die "not logged in. Run 'oc login' first."
case "$cmd" in
  build)           cmd_build ;;
  key)             cmd_key "$@" ;;
  run)             cmd_run ;;
  interactive)     cmd_interactive ;;
  all)             cmd_build; cmd_key "$@"; cmd_run ;;
  clean)           cmd_clean ;;
  shared-install)  cmd_shared_install ;;
  shared-cleanup)  cmd_shared_cleanup "$@" ;;
esac
