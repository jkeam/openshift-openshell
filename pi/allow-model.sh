#!/usr/bin/env bash
# Makes sure a sandbox may reach the model host in $PI_BASE_URL. Usage: allow-model.sh SANDBOX
#
# Some gateways (0.0.x) don't add the provider profile's model host to the sandbox policy, so the
# proxy blocks the model. If the host is missing from the effective policy, add it. Run it again
# after `openshell policy set`, which replaces the policy and drops the rule. Harmless where the
# gateway already allows the host.
set -uo pipefail
SANDBOX="${1:?usage: allow-model.sh SANDBOX}"
: "${PI_BASE_URL:?PI_BASE_URL is not set}"
MODEL_HOST="${PI_BASE_URL#*://}"; MODEL_HOST="${MODEL_HOST%%/*}"
MODEL_PORT=443; [[ "$PI_BASE_URL" == http://* ]] && MODEL_PORT=80
[[ "$MODEL_HOST" != *:* ]] || { MODEL_PORT="${MODEL_HOST##*:}"; MODEL_HOST="${MODEL_HOST%%:*}"; }
if ! openshell policy get "$SANDBOX" --full 2>&1 | grep -q "host: $MODEL_HOST"; then
  openshell policy update "$SANDBOX" --add-endpoint "$MODEL_HOST:$MODEL_PORT:read-write:rest:enforce" \
    --binary /usr/local/bin/node --rule-name model --wait >/dev/null
fi
