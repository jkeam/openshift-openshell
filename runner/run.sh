#!/usr/bin/env bash
# Entrypoint of the in-cluster runner. Talks to the gateway via its Service DNS name.
# Exits non-zero if any demo fails.
set -uo pipefail
mkdir -p "$HOME"
export OPENSHELL_GATEWAY_ENDPOINT="${OPENSHELL_GATEWAY_ENDPOINT:-http://openshell.openshell.svc.cluster.local:8080}"

echo "==> Gateway: $OPENSHELL_GATEWAY_ENDPOINT"
ok=1
for _ in $(seq 1 20); do openshell status >/dev/null 2>&1 && { ok=0; break; }; sleep 3; done
openshell status || true
[[ $ok -eq 0 ]] || { echo "ERROR: cannot reach gateway" >&2; exit 1; }

# The CLI and the gateway must be the same version, or sandbox creation fails with protobuf errors.
cli="$(openshell --version | awk '{print $NF}')"
gateway="$(openshell status | awk '/Version:/{print $NF}')"
if [[ -z "$gateway" ]]; then
  echo "WARNING: could not read the gateway version from 'openshell status'; skipping the version check." >&2
elif [[ "$cli" != "$gateway" ]]; then
  echo "ERROR: runner CLI is $cli but the gateway is $gateway. Rebuild the image with OPENSHELL_VERSION set to the gateway's version (see runner/README.md)." >&2
  exit 1
fi

rc=0
echo; echo "################ policy test (no model) ################"
/opt/pi/test-policy.sh || rc=1
echo; echo "################ agent test (pi + model) ################"
/opt/pi/test-agent.sh || rc=1

echo; [[ $rc -eq 0 ]] && echo "ALL TESTS PASSED" || echo "SOME TESTS FAILED"
exit $rc
