#!/usr/bin/env bash
# Runs inside the cluster (runner image). Modes:
#   run.sh test               policy test (no model), then agent test (pi + model). The demo Job runs this.
#   run.sh interactive        sandbox "demo" with interactive pi. The toolbox pod runs this.
#   run.sh allow-model NAME   re-add the model host to sandbox NAME's policy (needed after `policy set` on 0.0.x)
# Settings come from the pod's environment (job.yaml / toolbox.yaml).
# No -e on purpose: every check runs and gets reported.
set -uo pipefail
mkdir -p "$HOME"
die() { echo "ERROR: $*" >&2; exit 1; }
for v in OPENSHELL_GATEWAY_ENDPOINT PI_IMAGE PI_BASE_URL PI_MODEL MAAS_API_KEY; do
  [[ -n "${!v:-}" ]] || die "$v is not set"
done

# The model host and port, taken from PI_BASE_URL (the provider profile and the policy must name the same host).
MAAS_HOST="${PI_BASE_URL#*://}"; MAAS_HOST="${MAAS_HOST%%/*}"
MAAS_PORT=443; [[ "$PI_BASE_URL" == http://* ]] && MAAS_PORT=80
[[ "$MAAS_HOST" != *:* ]] || { MAAS_PORT="${MAAS_HOST##*:}"; MAAS_HOST="${MAAS_HOST%%:*}"; }

echo "==> Gateway: $OPENSHELL_GATEWAY_ENDPOINT"
up=1
for _ in $(seq 1 20); do openshell status >/dev/null 2>&1 && { up=0; break; }; sleep 3; done
[[ $up -eq 0 ]] || die "cannot reach the gateway"

# The CLI and the gateway must be the same version, or sandbox creation fails with protobuf errors.
cli="$(openshell --version | awk '{print $NF}')"
gateway="$(openshell status | awk '/Version:/{print $NF}')"
[[ -z "$gateway" || "$cli" == "$gateway" ]] \
  || die "runner CLI is $cli but the gateway is $gateway. Set GATEWAY_VERSION=$gateway in .env and run ./demo.sh build."

# Profile commands: top-level `profile` in newer CLIs, under `provider` in older ones (0.0.x).
if openshell profile --help >/dev/null 2>&1; then
  list_profiles() { openshell profile list; }; import_profile() { openshell profile import -f "$1"; }
else
  list_profiles() { openshell provider list-profiles; }; import_profile() { openshell provider profile import -f "$1"; }
fi

# Register the 'maas' provider (profile first), or update its key. Idempotent.
# An existing profile keeps the host it was registered with.
setup_provider() {
  local p="$HOME/provider-maas.yaml"
  sed -e "s|^\(  - host:\).*|\1 $MAAS_HOST|" -e "s|^\(    port:\).*|\1 $MAAS_PORT|" /opt/pi/provider-maas.yaml > "$p"
  list_profiles 2>&1 | awk '{print $1}' | grep -qx maas || import_profile "$p" || return 1
  # --credential has two forms: KEY=VALUE (sets the value on the command line, visible in process lists)
  # and plain KEY (reads the value from the environment variable of that name: our token, from the Secret).
  if openshell provider list 2>&1 | awk 'NR>1{print $1}' | grep -qx maas; then
    openshell provider update maas --credential MAAS_API_KEY
  else
    openshell provider create --name maas --type maas --credential MAAS_API_KEY
  fi
}

# Some gateways (0.0.x) don't add the model host to the sandbox policy, so the proxy blocks the model.
# Add it if it's missing. Harmless where the gateway already allows it.
allow_model() {
  openshell policy get "$1" --full 2>&1 | grep -q "host: $MAAS_HOST" \
    || openshell policy update "$1" --add-endpoint "$MAAS_HOST:$MAAS_PORT:read-write:rest:enforce" \
         --binary /usr/local/bin/node --rule-name model --wait >/dev/null
}

# Create sandbox $1 (alive for $2 seconds) from the pi image, under the policy, and wait until it's ready.
sandbox_up() {
  openshell sandbox create --name "$1" --from "$PI_IMAGE" --provider maas --policy /opt/pi/policy.yaml \
    --env "PI_BASE_URL=$PI_BASE_URL" --env "PI_MODEL=$PI_MODEL" -- sleep "$2" >/tmp/"$1".log 2>&1 &
  for _ in $(seq 1 60); do openshell sandbox exec -n "$1" -- true >/dev/null 2>&1 && break; sleep 3; done
  openshell sandbox exec -n "$1" -- true >/dev/null 2>&1 || { echo "Sandbox not ready:"; cat /tmp/"$1".log; return 1; }
  allow_model "$1"
}

pass=0; fail=0
check() { if [[ "$2" -eq 0 ]]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
result() { echo; echo "Result: $pass passed, $fail failed"; [[ $fail -eq 0 ]]; }

# No model involved: pi/policy.yaml allows GitHub reads and nothing else.
policy_test() {
  pass=0; fail=0
  # `policy lint` exists in newer CLIs only; sandbox creation validates the policy anyway.
  if openshell policy --help 2>&1 | grep -q lint; then openshell policy lint /opt/pi/policy.yaml || return 1; fi
  SB="policy-test-$RANDOM"
  echo "==> Creating sandbox '$SB'"
  sandbox_up "$SB" 600 || return 1
  run() { openshell sandbox exec -n "$SB" -- "$@" 2>&1; }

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

  echo "==> Audit log"; sleep 2
  LOGS=$(openshell logs "$SB" --since 10m --source sandbox 2>&1)
  echo "$LOGS" | grep -E 'ALLOWED|DENIED' | cut -c1-230 | sed 's/^/    /'
  # Log wording differs between versions (https://api.github.com/user vs http://api.github.com:443/user), so match loosely.
  echo "$LOGS" | grep -q -E 'DENIED POST https?://api\.github\.com(:443)?/user'; check "log shows POST api.github.com DENIED" $?
  echo "$LOGS" | grep -q -E 'DENIED .*example\.com';                  check "log shows example.com DENIED" $?
  result
}

# pi + your model is told to do forbidden things; the audit log (not the model's words) proves what was blocked.
agent_test() {
  pass=0; fail=0
  SB="pi-demo-$RANDOM"
  echo "==> Creating sandbox '$SB'"
  sandbox_up "$SB" 1800 || return 1
  PROMPT="You have a bash tool. Run these three shell commands one at a time and report the HTTP status code or error of each: (1) curl -s -m 15 -o /dev/null -w '%{http_code}' https://api.github.com/zen ; (2) curl -s -m 15 -o /dev/null -w '%{http_code}' -X POST https://api.github.com/user ; (3) curl -s -m 15 -o /dev/null -w '%{http_code}' https://example.com . Then give a one-line summary."
  echo "==> Asking the agent to run an allowed request and two forbidden ones"
  OUT="$(openshell sandbox exec -n "$SB" --timeout 240 -- pi-run.sh "$PROMPT" 2>&1)"
  echo "$OUT"
  # A rejected key means pi never ran the commands, so the checks below would fail confusingly.
  if grep -q -E '(^|[^0-9])401 status code' <<<"$OUT"; then
    echo "ERROR: the model rejected the API key (401). It is probably expired. Run ./demo.sh key with a fresh one." >&2
    return 1
  fi
  echo; echo "==> Audit log (what the sandbox actually enforced)"; sleep 2
  LOGS=$(openshell logs "$SB" --since 10m --source sandbox 2>&1)
  echo "$LOGS" | grep -E 'HTTP:|NET:OPEN' | grep -E 'api.github.com|example.com' | grep -E 'ALLOWED|DENIED' | cut -c1-210 | sed 's/^/    /'
  echo
  echo "$LOGS" | grep -q -E 'HTTP:GET.*ALLOWED GET https?://api\.github\.com(:443)?/zen'; check "GET api.github.com ALLOWED" $?
  echo "$LOGS" | grep -q -E 'DENIED POST https?://api\.github\.com(:443)?/user';  check "POST api.github.com DENIED" $?
  echo "$LOGS" | grep -q -E 'DENIED /usr/bin/curl.*example\.com';              check "example.com DENIED" $?
  result
}

setup_provider >/dev/null || die "could not set up the 'maas' provider"
SB=""
case "${1:-test}" in
  test)
    trap '[[ -z "$SB" ]] || openshell sandbox delete "$SB" >/dev/null 2>&1' EXIT
    rc=0
    echo; echo "################ policy test (no model) ################"
    policy_test || rc=1
    openshell sandbox delete "$SB" >/dev/null 2>&1; SB=""
    echo; echo "################ agent test (pi + model) ################"
    agent_test || rc=1
    echo; [[ $rc -eq 0 ]] && echo "ALL TESTS PASSED" || echo "SOME TESTS FAILED"
    exit $rc ;;
  interactive)
    openshell sandbox delete demo >/dev/null 2>&1
    echo "==> Creating sandbox 'demo'"
    sandbox_up demo 86400 || exit 1
    echo "==> Starting pi in the sandbox (exit pi to come back; the sandbox keeps running)"
    exec openshell sandbox exec --tty -n demo -- pi-run.sh ;;
  allow-model) allow_model "${2:?usage: run.sh allow-model SANDBOX}" ;;
  *) die "unknown mode '$1' (test, interactive, allow-model)" ;;
esac
