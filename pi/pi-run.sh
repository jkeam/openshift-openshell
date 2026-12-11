#!/usr/bin/env bash
# Runs inside the sandbox. HOME and pi's agent dir must be under /tmp (the rest is read-only).
#
# Model settings come from environment variables (set with `openshell sandbox create --env`):
#   PI_BASE_URL   OpenAI-compatible base URL, e.g. http://host/llm/model/v1
#   PI_MODEL      model id
# Usage: pi-run.sh            interactive pi
#        pi-run.sh "prompt"    one prompt, then exit
# pi does not expand $VARS in baseUrl or the model id, so we write models.json from them here.
export HOME=/tmp/home PI_CODING_AGENT_DIR=/tmp/pi-agent
mkdir -p "$HOME" "$PI_CODING_AGENT_DIR"
# pi shows a one-time animated intro (a promo) on its first launch. A fresh sandbox has no settings
# yet, so it would appear every time: mark it as already shown, without touching existing settings.
[[ -f "$PI_CODING_AGENT_DIR/settings.json" ]] || echo '{ "radiusIntroShown": true }' > "$PI_CODING_AGENT_DIR/settings.json"
: "${PI_BASE_URL:?PI_BASE_URL is not set. Create the sandbox with --env PI_BASE_URL=... --env PI_MODEL=...}"
: "${PI_MODEL:?PI_MODEL is not set. Create the sandbox with --env PI_MODEL=...}"

# \$MAAS_API_KEY stays as text: pi expands that one itself (it holds OpenShell's placeholder).
cat > "$PI_CODING_AGENT_DIR/models.json" <<JSON
{
  "providers": {
    "maas": {
      "baseUrl": "${PI_BASE_URL}",
      "api": "openai-completions",
      "apiKey": "\$MAAS_API_KEY",
      "models": [ { "id": "${PI_MODEL}" } ]
    }
  }
}
JSON

cd /workspace
# With no prompt argument, open the interactive session. With one, answer it and exit.
if [[ $# -eq 0 ]]; then exec pi --provider maas --model "$PI_MODEL"; fi
exec pi -p --no-session --provider maas --model "$PI_MODEL" "$@"
