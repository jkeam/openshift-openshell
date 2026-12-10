#!/usr/bin/env bash
# Runs inside the sandbox. HOME and pi's agent dir must be under /tmp (the rest is read-only).
export HOME=/tmp/home PI_CODING_AGENT_DIR=/tmp/pi-agent
mkdir -p "$HOME" "$PI_CODING_AGENT_DIR" && cp /opt/pi/models.json "$PI_CODING_AGENT_DIR/"
cd /workspace && exec pi -p --no-session --provider "${PI_PROVIDER:-maas}" --model "${PI_MODEL:-qwen3-4b-instruct}" "$@"
