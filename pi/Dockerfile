# Pi coding agent image for OpenShell sandboxes.
# Based on the upstream OpenShell tutorial, plus curl so policy tests can run without a model.
FROM node:24-bookworm-slim

ARG PI_VERSION=latest

RUN apt-get update \
    && apt-get install -y --no-install-recommends bash ca-certificates curl fd-find git ripgrep \
    && ln -s /usr/bin/fdfind /usr/local/bin/fd \
    && rm -rf /var/lib/apt/lists/*

RUN npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@${PI_VERSION}"

RUN mkdir -p /workspace && chown node:node /workspace
USER node
WORKDIR /workspace

# /tmp is one of the few writable paths in a sandbox
ENV PI_CODING_AGENT_DIR=/tmp/pi-agent

# Custom model endpoint config. Copy into the writable agent dir at start:
#   cp /opt/pi/models.json /tmp/pi-agent/
COPY --chown=node:node models.json /opt/pi/models.json
