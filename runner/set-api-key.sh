#!/usr/bin/env bash
#
# One command to set or rotate the model API key, entirely through the cluster.
#   runner/set-api-key.sh              # prompts for the key (hidden)
#   runner/set-api-key.sh --clipboard  # macOS: take the key from the clipboard
#   API_KEY=... runner/set-api-key.sh  # from an environment variable
#   KEEP_SECRET=true runner/set-api-key.sh   # keep the Secret afterwards
#
# What it does: stores the key in a Secret, runs a Job that gives it to the gateway, then
# deletes the Secret (the gateway keeps its own copy).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="${NAMESPACE:-openshell}"
SECRET_NAME="${SECRET_NAME:-maas-token}"
PROVIDER_NAME="${PROVIDER_NAME:-maas}"
KEEP_SECRET="${KEEP_SECRET:-false}"
JOB=openshell-set-api-key

# Get the key. Terminals in line mode cut input at ~1024 characters on macOS, and a MaaS token
# is longer than that, so switch the terminal to character mode while reading.
KEY="${API_KEY:-}"
if [[ "${1:-}" == "--clipboard" ]]; then
  KEY="$(pbpaste)"
elif [[ -z "$KEY" ]]; then
  if [[ -t 0 ]]; then
    OLD_STTY="$(stty -g)"
    trap 'stty "$OLD_STTY"' EXIT
    stty -icanon
    printf 'Paste the API key (hidden), then press Enter: '
    IFS= read -rs KEY
    stty "$OLD_STTY"; echo
  else
    IFS= read -r KEY
  fi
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

cleanup() { [[ "$KEEP_SECRET" == "true" ]] || oc -n "$NAMESPACE" delete secret "$SECRET_NAME" --ignore-not-found >/dev/null; }
trap cleanup EXIT

oc -n "$NAMESPACE" delete job "$JOB" --ignore-not-found >/dev/null
sed -e "s/maas-token/${SECRET_NAME}/" -e "s/value: \"maas\"/value: \"${PROVIDER_NAME}\"/" \
  "$HERE/job-set-api-key.yaml" | oc apply -f - >/dev/null

echo "==> Waiting for the Job"
for _ in $(seq 1 60); do
  s=$(oc -n "$NAMESPACE" get job "$JOB" -o jsonpath='{.status.succeeded}' 2>/dev/null || true)
  f=$(oc -n "$NAMESPACE" get job "$JOB" -o jsonpath='{.status.failed}' 2>/dev/null || true)
  [[ "$s" == "1" || -n "$f" ]] && break
  sleep 3
done
oc -n "$NAMESPACE" logs "job/$JOB" 2>&1 || true
[[ "$s" == "1" ]] && echo "Done: key set for provider '$PROVIDER_NAME'." || { echo "FAILED" >&2; exit 1; }
