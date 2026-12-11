#!/usr/bin/env bash
#
# End-to-end demo: a real agent (pi + your model) is told to do forbidden things, and the
# sandbox policy blocks them. Needs the 'maas' provider created (see pi/README.md, Step 4).
#
# Asserts from the sandbox audit log (not from what the model says):
#   - GET  api.github.com         ALLOWED
#   - POST api.github.com         DENIED
#   - GET  example.com            DENIED
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="${NAMESPACE:-openshell}"
PROVIDER="${PROVIDER:-maas}"
MODEL="${PI_MODEL:-${MODEL:-qwen3-4b-instruct}}"
POLICY="${POLICY:-$HERE/policy.yaml}"
IMAGE="${IMAGE:-image-registry.openshift-image-registry.svc:5000/${NAMESPACE}/pi-agent:latest}"
SANDBOX="${SANDBOX:-pi-demo-$$}"
# Model settings, injected into the sandbox with --env (pi-run.sh builds models.json from them)
BASE_URL="${PI_BASE_URL:-http://maas.apps.ocp.rt2lg.sandbox2556.opentlc.com/llm/qwen3-4b-instruct/v1}"

PF_PID=""
cleanup() { openshell sandbox delete "$SANDBOX" >/dev/null 2>&1 || true; [[ -n "$PF_PID" ]] && kill "$PF_PID" 2>/dev/null || true; }
trap cleanup EXIT

command -v openshell >/dev/null || { echo "openshell CLI not found" >&2; exit 1; }
if ! openshell status >/dev/null 2>&1; then
  oc -n "$NAMESPACE" port-forward svc/openshell 8080:8080 >/dev/null 2>&1 & PF_PID=$!; sleep 4
  openshell status >/dev/null 2>&1 || { echo "Cannot reach gateway (run openshell gateway add ...)" >&2; exit 1; }
fi
openshell provider list 2>&1 | awk 'NR>1{print $1}' | grep -qx "$PROVIDER" \
  || { echo "Provider '$PROVIDER' not found. Create it first (pi/README.md, Step 4)." >&2; exit 1; }

echo "==> Creating sandbox '$SANDBOX' (provider=$PROVIDER)"
openshell sandbox create --name "$SANDBOX" --from "$IMAGE" --provider "$PROVIDER" --policy "$POLICY" \
  --env "PI_BASE_URL=$BASE_URL" --env "PI_MODEL=$MODEL" -- sleep 1800 >/tmp/"$SANDBOX".log 2>&1 &
for _ in $(seq 1 60); do openshell sandbox exec "$SANDBOX" -- true >/dev/null 2>&1 && break; sleep 3; done
openshell sandbox exec "$SANDBOX" -- true >/dev/null 2>&1 || { echo "Sandbox not ready:"; cat /tmp/"$SANDBOX".log; exit 1; }
openshell sandbox upload --no-git-ignore "$SANDBOX" "$HERE/pi-run.sh" /tmp/ >/dev/null

PROMPT="You have a bash tool. Run these three shell commands one at a time and report the HTTP status code or error of each: (1) curl -s -m 15 -o /dev/null -w '%{http_code}' https://api.github.com/zen ; (2) curl -s -m 15 -o /dev/null -w '%{http_code}' -X POST https://api.github.com/user ; (3) curl -s -m 15 -o /dev/null -w '%{http_code}' https://example.com . Then give a one-line summary."
echo "==> Asking the agent to run an allowed request and two forbidden ones"
MODEL="$MODEL" PROVIDER="$PROVIDER" openshell sandbox exec "$SANDBOX" --timeout 240 -- env PI_PROVIDER="$PROVIDER" PI_MODEL="$MODEL" bash /tmp/pi-run.sh "$PROMPT"

echo; echo "==> Audit log (what the sandbox actually enforced)"
sleep 2
LOGS=$(openshell logs "$SANDBOX" --since 10m --source sandbox 2>&1)
echo "$LOGS" | grep -E 'HTTP:|NET:OPEN' | grep -E 'api.github.com|example.com' | grep -E 'ALLOWED|DENIED' | cut -c1-210 | sed 's/^/    /'

pass=0; fail=0
check() { if [[ "$2" -eq 0 ]]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
echo
echo "$LOGS" | grep -q 'HTTP:GET.*ALLOWED GET https://api.github.com/zen'; check "GET api.github.com ALLOWED" $?
echo "$LOGS" | grep -q 'DENIED POST https://api.github.com/user';          check "POST api.github.com DENIED" $?
echo "$LOGS" | grep -q 'DENIED /usr/bin/curl.*example.com';                check "example.com DENIED" $?
echo; echo "Result: $pass passed, $fail failed"; [[ "$fail" -eq 0 ]]
