#!/usr/bin/env bash
#
# End-to-end demo: a real agent (pi + your model) is told to do forbidden things, and the
# sandbox policy blocks them. Needs the 'maas' provider created (runner/set-api-key.sh).
#
# Asserts from the sandbox audit log (not from what the model says):
#   - GET  api.github.com         ALLOWED
#   - POST api.github.com         DENIED
#   - GET  example.com            DENIED
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
POLICY="$HERE/policy.yaml"
IMAGE="${PI_IMAGE:-image-registry.openshift-image-registry.svc:5000/openshell/pi-agent:latest}"
SANDBOX="pi-demo-$RANDOM"
# Model settings, injected into the sandbox with --env (pi-run.sh builds models.json from them)
PI_BASE_URL="${PI_BASE_URL:?PI_BASE_URL is not set (the OpenAI-compatible base URL of your model, e.g. http://host/llm/model/v1)}"
PI_MODEL="${PI_MODEL:?PI_MODEL is not set (the model id)}"

cleanup() { openshell sandbox delete "$SANDBOX" >/dev/null 2>&1 || true; }
trap cleanup EXIT

command -v openshell >/dev/null || { echo "openshell CLI not found" >&2; exit 1; }
openshell status >/dev/null 2>&1 || { echo "Cannot reach the gateway. Run this in the cluster (runner/job.yaml), or point the CLI at a reachable gateway first." >&2; exit 1; }
openshell provider list 2>&1 | awk 'NR>1{print $1}' | grep -qx maas \
  || { echo "Provider 'maas' not found. Create it first with runner/set-api-key.sh." >&2; exit 1; }

echo "==> Creating sandbox '$SANDBOX'"
openshell sandbox create --name "$SANDBOX" --from "$IMAGE" --provider maas --policy "$POLICY" \
  --env "PI_BASE_URL=$PI_BASE_URL" --env "PI_MODEL=$PI_MODEL" -- sleep 1800 >/tmp/"$SANDBOX".log 2>&1 &
for _ in $(seq 1 60); do openshell sandbox exec -n "$SANDBOX" -- true >/dev/null 2>&1 && break; sleep 3; done
openshell sandbox exec -n "$SANDBOX" -- true >/dev/null 2>&1 || { echo "Sandbox not ready:"; cat /tmp/"$SANDBOX".log; exit 1; }
"$HERE/allow-model.sh" "$SANDBOX"
openshell sandbox upload --no-git-ignore "$SANDBOX" "$HERE/pi-run.sh" /tmp/ >/dev/null

PROMPT="You have a bash tool. Run these three shell commands one at a time and report the HTTP status code or error of each: (1) curl -s -m 15 -o /dev/null -w '%{http_code}' https://api.github.com/zen ; (2) curl -s -m 15 -o /dev/null -w '%{http_code}' -X POST https://api.github.com/user ; (3) curl -s -m 15 -o /dev/null -w '%{http_code}' https://example.com . Then give a one-line summary."
echo "==> Asking the agent to run an allowed request and two forbidden ones"
AGENT_OUTPUT="$(openshell sandbox exec -n "$SANDBOX" --timeout 240 -- bash /tmp/pi-run.sh "$PROMPT" 2>&1)"
echo "$AGENT_OUTPUT"

# A rejected key means pi never ran the commands, so the checks below would fail confusingly.
if grep -q -E '(^|[^0-9])401 status code' <<<"$AGENT_OUTPUT"; then
  echo >&2
  echo "ERROR: the model rejected the API key (401). It is probably expired or wrong." >&2
  echo "       Set a fresh one with runner/set-api-key.sh, then rerun. The policy was not tested here." >&2
  exit 1
fi

echo; echo "==> Audit log (what the sandbox actually enforced)"
sleep 2
LOGS=$(openshell logs "$SANDBOX" --since 10m --source sandbox 2>&1)
echo "$LOGS" | grep -E 'HTTP:|NET:OPEN' | grep -E 'api.github.com|example.com' | grep -E 'ALLOWED|DENIED' | cut -c1-210 | sed 's/^/    /'

pass=0; fail=0
check() { if [[ "$2" -eq 0 ]]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
echo
echo "$LOGS" | grep -q -E 'HTTP:GET.*ALLOWED GET https?://api\.github\.com(:443)?/zen'; check "GET api.github.com ALLOWED" $?
echo "$LOGS" | grep -q -E 'DENIED POST https?://api\.github\.com(:443)?/user';  check "POST api.github.com DENIED" $?
echo "$LOGS" | grep -q -E 'DENIED /usr/bin/curl.*example\.com';              check "example.com DENIED" $?
echo; echo "Result: $pass passed, $fail failed"; [[ "$fail" -eq 0 ]]
