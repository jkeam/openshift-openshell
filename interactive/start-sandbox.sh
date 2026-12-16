#!/usr/bin/env bash
# Runs inside the toolbox pod. Creates the sandbox "demo" under pi/policy.yaml and opens an
# interactive pi session in it. Running it again starts a fresh sandbox with the original policy.
set -uo pipefail
mkdir -p "$HOME"
: "${PI_BASE_URL:?PI_BASE_URL is not set}"
: "${PI_MODEL:?PI_MODEL is not set}"
NAME=demo
IMAGE="${PI_IMAGE:-image-registry.openshift-image-registry.svc:5000/openshell/pi-agent:latest}"

openshell sandbox delete "$NAME" >/dev/null 2>&1 || true
echo "==> Creating sandbox '$NAME'"
openshell sandbox create --name "$NAME" --from "$IMAGE" --provider maas --policy /opt/pi/policy.yaml \
  --env "PI_BASE_URL=$PI_BASE_URL" --env "PI_MODEL=$PI_MODEL" -- sleep 86400 >/tmp/"$NAME".log 2>&1 &
for _ in $(seq 1 60); do openshell sandbox exec -n "$NAME" -- true >/dev/null 2>&1 && break; sleep 3; done
openshell sandbox exec -n "$NAME" -- true >/dev/null 2>&1 || { echo "Sandbox not ready:"; cat /tmp/"$NAME".log; exit 1; }
/opt/pi/allow-model.sh "$NAME"
openshell sandbox upload --no-git-ignore "$NAME" /opt/pi/pi-run.sh /tmp/ >/dev/null

echo "==> Starting pi in the sandbox (exit pi to come back; the sandbox keeps running)"
exec openshell sandbox exec --tty -n "$NAME" -- bash /tmp/pi-run.sh
