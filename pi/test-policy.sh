#!/usr/bin/env bash
#
# Demonstrates that an OpenShell sandbox policy is enforced. No model credentials needed.
#
# Creates a sandbox from the pi image with pi/policy.yaml, runs commands inside it, and asserts:
#   1. GET  api.github.com        -> allowed        (policy allows read-only)
#   2. POST api.github.com        -> blocked (403)  (L7 rule: read-only)
#   3. GET  example.com           -> blocked        (no rule = deny)
#   4. write to /usr              -> blocked        (read-only filesystem)
#   5. write to /tmp              -> allowed
#   6. the sandbox audit log records the denials
#
# Prereqs: install-openshell.sh done, pi image built (pi/build-image.sh), `openshell` CLI on PATH.
# Exits non-zero if any assertion fails.

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="${NAMESPACE:-openshell}"
POLICY="${POLICY:-$HERE/policy.yaml}"
IMAGE="${IMAGE:-image-registry.openshift-image-registry.svc:5000/${NAMESPACE}/pi-agent:latest}"
SANDBOX="${SANDBOX:-policy-test-$$}"
PORT="${PORT:-8080}"

PF_PID=""
cleanup() {
  openshell sandbox delete "$SANDBOX" >/dev/null 2>&1 || true
  [[ -n "$PF_PID" ]] && kill "$PF_PID" 2>/dev/null || true
}
trap cleanup EXIT

pass=0; fail=0
check() { # check "<description>" <condition-exit-code>
  if [[ "$2" -eq 0 ]]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s\n' "$1"; fail=$((fail+1)); fi
}
run() { openshell sandbox exec "$SANDBOX" -- "$@" 2>&1; }

command -v openshell >/dev/null || { echo "openshell CLI not found" >&2; exit 1; }

echo "==> Linting policy"
openshell policy lint "$POLICY" || exit 1

echo "==> Connecting to gateway"
if ! openshell status >/dev/null 2>&1; then
  oc -n "$NAMESPACE" port-forward svc/openshell "$PORT:8080" >/dev/null 2>&1 &
  PF_PID=$!
  sleep 4
  openshell gateway add "http://127.0.0.1:$PORT" --local --name openshift >/dev/null 2>&1 || true
  openshell status >/dev/null 2>&1 || { echo "Cannot reach gateway" >&2; exit 1; }
fi

echo "==> Creating sandbox '$SANDBOX' with policy $(basename "$POLICY")"
openshell sandbox create --name "$SANDBOX" --from "$IMAGE" --policy "$POLICY" -- sleep 600 >/tmp/"$SANDBOX".log 2>&1 &
for _ in $(seq 1 60); do
  openshell sandbox exec "$SANDBOX" -- true >/dev/null 2>&1 && break
  sleep 3
done
openshell sandbox exec "$SANDBOX" -- true >/dev/null 2>&1 || { echo "Sandbox never became ready:"; cat /tmp/"$SANDBOX".log; exit 1; }

echo "==> Running tests"
code=$(run curl -s -o /dev/null -w '%{http_code}' --max-time 20 https://api.github.com/zen)
[[ "$code" == "200" ]]; check "GET  api.github.com/zen is ALLOWED (http $code)" $?

code=$(run curl -s -o /dev/null -w '%{http_code}' --max-time 20 -X POST https://api.github.com/user)
[[ "$code" == "403" ]]; check "POST api.github.com/user is BLOCKED (http $code)" $?

run curl -s -o /dev/null --max-time 15 https://example.com >/dev/null
rc=$?; [[ "$rc" -ne 0 ]]; check "GET  example.com is BLOCKED (curl exit $rc)" $?

run touch /usr/should-fail >/dev/null
rc=$?; [[ "$rc" -ne 0 ]]; check "write to /usr is BLOCKED" $?

run touch /tmp/ok >/dev/null
rc=$?; [[ "$rc" -eq 0 ]]; check "write to /tmp is ALLOWED" $?

echo "==> Audit log"
sleep 2
LOGS=$(openshell logs "$SANDBOX" --since 10m --source sandbox 2>&1)
echo "$LOGS" | grep -E 'ALLOWED|DENIED' | cut -c1-230 | sed 's/^/    /'
echo "$LOGS" | grep -q 'DENIED POST https://api.github.com/user'; check "log shows POST api.github.com DENIED" $?
echo "$LOGS" | grep -q 'DENIED example.com';                      check "log shows example.com DENIED" $?

echo
echo "Result: $pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
