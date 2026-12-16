#!/usr/bin/env bash
#
# Build the images, set the model key, and run the demos against a gateway installed by
# shared-cluster/install.sh (or any gateway whose version you give in GATEWAY_VERSION).
#
#   shared-cluster/demo.sh build           build the pi and runner images in the namespace
#   shared-cluster/demo.sh key             set or rotate the model API key (add --clipboard on macOS)
#   shared-cluster/demo.sh run             run the policy test and the agent test as a Job; shows the logs
#   shared-cluster/demo.sh interactive     open interactive pi in a sandbox (then see interactive/README.md)
#   shared-cluster/demo.sh all             build, key, run
#
# Environment variables:
#   NAMESPACE         namespace of the gateway               (default: openshell-demo)
#   GATEWAY_VERSION   gateway version; the CLI is matched     (default: 0.0.116)
#   PI_BASE_URL       OpenAI-compatible model URL, e.g. https://host/path/v1   (needed by key, run, interactive)
#   PI_MODEL          model id                                                  (needed by run, interactive)
#   OPENSHELL_GATEWAY_ENDPOINT   only if the gateway is in another namespace
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export NAMESPACE="${NAMESPACE:-openshell-demo}"
GATEWAY_VERSION="${GATEWAY_VERSION:-0.0.116}"
# 0.0.x releases of the CLI live in the NVIDIA repo, newer ones in ai-openshell.
case "$GATEWAY_VERSION" in 0.0.*) DEFAULT_REPO=NVIDIA/OpenShell ;; *) DEFAULT_REPO=ai-openshell/openshell ;; esac
export OPENSHELL_VERSION="$GATEWAY_VERSION" OPENSHELL_REPO="${OPENSHELL_REPO:-$DEFAULT_REPO}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

need_model() {
  [[ -n "${PI_BASE_URL:-}" ]] || die "PI_BASE_URL is not set (the model's OpenAI-compatible URL, e.g. https://host/path/v1)."
  [[ -z "${1:-}" || -n "${PI_MODEL:-}" ]] || die "PI_MODEL is not set (the model id)."
  # The provider profile must name the same host the agent calls: derive it from the URL.
  hostport="${PI_BASE_URL#*://}"; hostport="${hostport%%/*}"
  MAAS_PORT=443; [[ "$PI_BASE_URL" == http://* ]] && MAAS_PORT=80
  if [[ "$hostport" == *:* ]]; then MAAS_PORT="${hostport##*:}"; hostport="${hostport%%:*}"; fi
  export MAAS_HOST="$hostport" MAAS_PORT
}

# runner/apply.sh reads NAMESPACE from the environment and sets env vars in the container.
overrides() {
  OV=("PI_BASE_URL=$PI_BASE_URL" "PI_MODEL=${PI_MODEL:-}")
  [[ -z "${OPENSHELL_GATEWAY_ENDPOINT:-}" ]] || OV+=("OPENSHELL_GATEWAY_ENDPOINT=$OPENSHELL_GATEWAY_ENDPOINT")
}

do_build() {
  [[ -n "${OPENSHELL_GATEWAY_ENDPOINT:-}" ]] || oc -n "$NAMESPACE" get statefulset/openshell >/dev/null 2>&1 \
    || echo "NOTE: no gateway found in '$NAMESPACE' (run shared-cluster/install.sh first, or set NAMESPACE)." >&2
  log "Building the pi image in $NAMESPACE"
  "$ROOT/pi/build-image.sh"
  log "Building the runner image in $NAMESPACE (CLI $OPENSHELL_VERSION from $OPENSHELL_REPO)"
  "$ROOT/runner/build-image.sh"
}

do_key() {
  need_model
  log "Setting the model key (provider profile host: $MAAS_HOST, port $MAAS_PORT)"
  "$ROOT/runner/set-api-key.sh" "$@"
}

do_run() {
  need_model model; overrides
  log "Running the demo Job in $NAMESPACE"
  oc -n "$NAMESPACE" delete job openshell-demo --ignore-not-found >/dev/null
  "$ROOT/runner/apply.sh" "$ROOT/runner/job.yaml" "${OV[@]}" >/dev/null
  for _ in $(seq 1 60); do
    [[ -n "$(oc -n "$NAMESPACE" get pod -l job-name=openshell-demo -o name 2>/dev/null)" ]] && break; sleep 2
  done
  oc -n "$NAMESPACE" wait --for=condition=ready pod -l job-name=openshell-demo --timeout=180s >/dev/null 2>&1 || true
  oc -n "$NAMESPACE" logs -f job/openshell-demo || true
  for _ in $(seq 1 30); do
    s="$(oc -n "$NAMESPACE" get job openshell-demo -o jsonpath='{.status.succeeded}' 2>/dev/null || true)"
    f="$(oc -n "$NAMESPACE" get job openshell-demo -o jsonpath='{.status.failed}' 2>/dev/null || true)"
    [[ -n "$s$f" ]] && break; sleep 2
  done
  [[ "${s:-}" == "1" ]] || die "The demo Job did not succeed. See the log above."
  echo; echo "Demo passed."
}

do_interactive() {
  need_model model; overrides
  log "Starting the toolbox pod in $NAMESPACE"
  "$ROOT/runner/apply.sh" "$ROOT/interactive/toolbox.yaml" "${OV[@]}" >/dev/null
  oc -n "$NAMESPACE" wait --for=condition=ready pod/toolbox --timeout=180s >/dev/null
  echo "Opening pi. Exit pi to come back. Policy changes, from another terminal: see interactive/README.md,"
  echo "using 'oc -n $NAMESPACE exec toolbox -- openshell ...'. Remove the toolbox with: oc -n $NAMESPACE delete pod toolbox"
  exec oc -n "$NAMESPACE" exec -it toolbox -- /opt/pi/start-sandbox.sh
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "$cmd" in
  build)       do_build ;;
  key)         do_key "$@" ;;
  run)         do_run ;;
  interactive) do_interactive ;;
  all)         do_build; do_key "$@"; do_run ;;
  *)           sed -n '3,17p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
