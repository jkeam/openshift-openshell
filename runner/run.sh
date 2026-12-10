#!/usr/bin/env bash
# Entrypoint of the in-cluster runner. Talks to the gateway via its Service DNS name,
# so no port-forward is needed. Exits non-zero if any demo fails.
set -uo pipefail
mkdir -p "$HOME"
export OPENSHELL_GATEWAY_ENDPOINT="${OPENSHELL_GATEWAY_ENDPOINT:-http://openshell.openshell.svc.cluster.local:8080}"

echo "==> Gateway: $OPENSHELL_GATEWAY_ENDPOINT"
ok=1
for _ in $(seq 1 20); do openshell status >/dev/null 2>&1 && { ok=0; break; }; sleep 3; done
openshell status || true
[[ $ok -eq 0 ]] || { echo "ERROR: cannot reach gateway" >&2; exit 1; }

echo "==> Provider profile"
if openshell profile list 2>&1 | awk 'NR>1{print $1}' | grep -qx maas; then
  echo "profile 'maas' already registered, leaving it as is."
else
  openshell profile import -f /opt/pi/provider-maas.yaml || { echo "ERROR: profile import failed" >&2; exit 1; }
fi

echo "==> Provider 'maas'"
if [[ -n "${MAAS_API_KEY:-}" ]]; then
  if openshell provider list 2>&1 | awk 'NR>1{print $1}' | grep -qx maas; then
    openshell provider update maas --credential MAAS_API_KEY
  else
    openshell provider create --name maas --type maas --credential MAAS_API_KEY
  fi
else
  echo "MAAS_API_KEY not set; using the existing 'maas' provider in the gateway."
fi
unset MAAS_API_KEY

rc=0
echo; echo "################ policy test (no model) ################"
/opt/pi/test-policy.sh || rc=1
echo; echo "################ agent test (pi + model) ################"
/opt/pi/test-agent.sh || rc=1

echo; [[ $rc -eq 0 ]] && echo "ALL TESTS PASSED" || echo "SOME TESTS FAILED"
exit $rc
