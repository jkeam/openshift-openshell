#!/usr/bin/env bash
# Runs inside the cluster. Creates the provider in the gateway, or updates its key if it exists.
# The key comes from an environment variable (filled from a Secret by the Job).
set -uo pipefail
mkdir -p "$HOME"
export OPENSHELL_GATEWAY_ENDPOINT="${OPENSHELL_GATEWAY_ENDPOINT:-http://openshell.openshell.svc.cluster.local:8080}"
NAME="${PROVIDER_NAME:-maas}"
TYPE="${PROVIDER_TYPE:-maas}"
VAR="${CREDENTIAL_ENV:-MAAS_API_KEY}"

[[ -n "${!VAR:-}" ]] || { echo "ERROR: \$$VAR is empty. Is the Secret set?" >&2; exit 1; }

ok=1
for _ in $(seq 1 20); do openshell status >/dev/null 2>&1 && { ok=0; break; }; sleep 3; done
[[ $ok -eq 0 ]] || { echo "ERROR: cannot reach gateway at $OPENSHELL_GATEWAY_ENDPOINT" >&2; exit 1; }

# The provider type needs its profile registered first (idempotent).
if ! openshell profile list 2>&1 | awk 'NR>1{print $1}' | grep -qx "$TYPE"; then
  echo "==> Importing profile '$TYPE'"
  openshell profile import -f /opt/pi/provider-maas.yaml || exit 1
fi

if openshell provider list 2>&1 | awk 'NR>1{print $1}' | grep -qx "$NAME"; then
  echo "==> Updating key for provider '$NAME'"
  openshell provider update "$NAME" --credential "$VAR" || exit 1
else
  echo "==> Creating provider '$NAME' (type $TYPE)"
  openshell provider create --name "$NAME" --type "$TYPE" --credential "$VAR" || exit 1
fi

echo "==> Providers in the gateway now:"
openshell provider list
