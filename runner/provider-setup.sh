#!/usr/bin/env bash
# Runs inside the cluster. Creates the 'maas' provider in the gateway, or updates its key if it
# exists. The key comes from $MAAS_API_KEY (filled from a Secret by the Job).
set -uo pipefail
mkdir -p "$HOME"
export OPENSHELL_GATEWAY_ENDPOINT="${OPENSHELL_GATEWAY_ENDPOINT:-http://openshell.openshell.svc.cluster.local:8080}"

[[ -n "${MAAS_API_KEY:-}" ]] || { echo "ERROR: \$MAAS_API_KEY is empty. Is the Secret set?" >&2; exit 1; }

ok=1
for _ in $(seq 1 20); do openshell status >/dev/null 2>&1 && { ok=0; break; }; sleep 3; done
[[ $ok -eq 0 ]] || { echo "ERROR: cannot reach gateway at $OPENSHELL_GATEWAY_ENDPOINT" >&2; exit 1; }

# Profile commands: top-level `profile` in newer CLIs, under `provider` in older ones (0.0.x).
if openshell profile --help >/dev/null 2>&1; then
  list_profiles() { openshell profile list; }
  import_profile() { openshell profile import -f "$1"; }
else
  list_profiles() { openshell provider list-profiles; }
  import_profile() { openshell provider profile import -f "$1"; }
fi

# The profile's model host and port can be overridden for another model endpoint (MAAS_HOST, MAAS_PORT).
PROFILE=/opt/pi/provider-maas.yaml
if [[ -n "${MAAS_HOST:-}" || -n "${MAAS_PORT:-}" ]]; then
  PROFILE="$HOME/provider-maas.yaml"
  cp /opt/pi/provider-maas.yaml "$PROFILE"
  [[ -z "${MAAS_HOST:-}" ]] || sed -i "s|^\(  - host:\).*|\1 $MAAS_HOST|" "$PROFILE"
  [[ -z "${MAAS_PORT:-}" ]] || sed -i "s|^\(    port:\).*|\1 $MAAS_PORT|" "$PROFILE"
fi

# The provider needs its profile registered first (idempotent).
if ! list_profiles 2>&1 | awk '{print $1}' | grep -qx maas; then
  echo "==> Importing profile 'maas'"
  import_profile "$PROFILE" || exit 1
fi

if openshell provider list 2>&1 | awk 'NR>1{print $1}' | grep -qx maas; then
  echo "==> Updating key for provider 'maas'"
  openshell provider update maas --credential MAAS_API_KEY || exit 1
else
  echo "==> Creating provider 'maas'"
  openshell provider create --name maas --type maas --credential MAAS_API_KEY || exit 1
fi

echo "==> Providers in the gateway now:"
openshell provider list
