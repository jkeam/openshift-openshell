#!/usr/bin/env bash
# Runs inside the sandbox. HOME and pi's agent dir must be under /tmp (the rest is read-only).
#
# Model settings come from environment variables (set with `openshell sandbox create --env`):
#   PI_BASE_URL   OpenAI-compatible base URL, e.g. http://host/llm/model/v1
#   PI_MODEL      model id
#   PI_PROVIDER   provider name (default: maas)
# pi does not expand $VARS in baseUrl or the model id, so we write models.json from them here.
# If PI_BASE_URL is unset we fall back to the models.json baked into the image.
export HOME=/tmp/home PI_CODING_AGENT_DIR=/tmp/pi-agent
mkdir -p "$HOME" "$PI_CODING_AGENT_DIR"
PROVIDER="${PI_PROVIDER:-maas}"
MODEL="${PI_MODEL:-qwen3-4b-instruct}"

if [[ -n "${PI_BASE_URL:-}" ]]; then
  # \$MAAS_API_KEY stays as text: pi expands that one itself (it holds OpenShell's placeholder).
  cat > "$PI_CODING_AGENT_DIR/models.json" <<JSON
{
  "providers": {
    "${PROVIDER}": {
      "baseUrl": "${PI_BASE_URL}",
      "api": "openai-completions",
      "apiKey": "\$MAAS_API_KEY",
      "models": [ { "id": "${MODEL}" } ]
    }
  }
}
JSON
else
  cp /opt/pi/models.json "$PI_CODING_AGENT_DIR/"
fi

cd /workspace && exec pi -p --no-session --provider "$PROVIDER" --model "$MODEL" "$@"
