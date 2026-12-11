#!/usr/bin/env bash
# Runs inside the sandbox. HOME and pi's agent dir must be under /tmp (the rest is read-only).
#
# Model settings come from environment variables (set with `openshell sandbox create --env`):
#   PI_BASE_URL   OpenAI-compatible base URL, e.g. http://host/llm/model/v1
#   PI_MODEL      model id
# pi does not expand $VARS in baseUrl or the model id, so we write models.json from them here.
export HOME=/tmp/home PI_CODING_AGENT_DIR=/tmp/pi-agent
mkdir -p "$HOME" "$PI_CODING_AGENT_DIR"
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

cd /workspace && exec pi -p --no-session --provider maas --model "$PI_MODEL" "$@"
