#!/usr/bin/env bash
#
# One command to set or rotate the model API key, entirely through the cluster.
#   runner/set-api-key.sh              # prompts for the key (hidden)
#   runner/set-api-key.sh --clipboard  # macOS: take the key from the clipboard
#
# Stores the key in a temporary Secret, runs a Job that gives it to the gateway, then deletes
# the Secret (the gateway keeps its own copy).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="${NAMESPACE:-openshell}"   # export NAMESPACE (and MAAS_HOST, MAAS_PORT, OPENSHELL_GATEWAY_ENDPOINT) to target an existing OpenShell install; see runner/README.md
SECRET_NAME=maas-token
JOB=openshell-set-api-key

# Get the key. Terminals in line mode cut input at ~1024 characters on macOS, and a MaaS token
# is longer than that, so switch the terminal to character mode while reading.
KEY=""
if [[ "${1:-}" == "--clipboard" ]]; then
  KEY="$(pbpaste)"
elif [[ -t 0 ]]; then
  OLD_STTY="$(stty -g)"
  trap 'stty "$OLD_STTY"' EXIT
  stty -icanon
  printf 'Paste the API key (hidden), then press Enter: '
  IFS= read -rs KEY
  stty "$OLD_STTY"; echo
else
  IFS= read -r KEY
fi
KEY="$(printf %s "$KEY" | tr -d '[:space:]')"
[[ -n "$KEY" ]] || { echo "No key entered." >&2; exit 1; }
echo "Got a key of ${#KEY} characters."
if [[ "$KEY" == eyJ* && "$(printf %s "$KEY" | tr -cd . | wc -c | tr -d ' ')" != "2" ]]; then
  echo "WARNING: this looks like a JWT but is incomplete (it should have 2 dots). It may have been truncated." >&2
fi

# --from-file=/dev/stdin keeps the key out of the process arguments
printf %s "$KEY" | oc -n "$NAMESPACE" create secret generic "$SECRET_NAME" \
  --from-file=token=/dev/stdin --dry-run=client -o yaml | oc apply -f - >/dev/null
unset KEY

trap 'oc -n "$NAMESPACE" delete secret "$SECRET_NAME" --ignore-not-found >/dev/null' EXIT

oc -n "$NAMESPACE" delete job "$JOB" --ignore-not-found >/dev/null
ENVS=()
[[ -n "${MAAS_HOST:-}" ]] && ENVS+=("MAAS_HOST=$MAAS_HOST")
[[ -n "${MAAS_PORT:-}" ]] && ENVS+=("MAAS_PORT=$MAAS_PORT")
[[ -n "${OPENSHELL_GATEWAY_ENDPOINT:-}" ]] && ENVS+=("OPENSHELL_GATEWAY_ENDPOINT=$OPENSHELL_GATEWAY_ENDPOINT")
"$HERE/apply.sh" "$HERE/job-set-api-key.yaml" ${ENVS[@]+"${ENVS[@]}"} >/dev/null

echo "==> Waiting for the Job"
for _ in $(seq 1 60); do
  s=$(oc -n "$NAMESPACE" get job "$JOB" -o jsonpath='{.status.succeeded}' 2>/dev/null || true)
  f=$(oc -n "$NAMESPACE" get job "$JOB" -o jsonpath='{.status.failed}' 2>/dev/null || true)
  [[ "$s" == "1" || -n "$f" ]] && break
  sleep 3
done
oc -n "$NAMESPACE" logs "job/$JOB" 2>&1 || true
[[ "$s" == "1" ]] && echo "Done: key set." || { echo "FAILED" >&2; exit 1; }
