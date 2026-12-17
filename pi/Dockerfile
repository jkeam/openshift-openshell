# Pi coding agent image for OpenShell sandboxes.
# Based on the upstream OpenShell tutorial, plus curl so policy tests can run without a model, and
# iproute2 (the `ip` command), which newer sandbox supervisors (0.0.x gateways) need for network isolation.
FROM node:24-bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends bash ca-certificates curl fd-find git iproute2 ripgrep \
    && ln -s /usr/bin/fdfind /usr/local/bin/fd \
    && rm -rf /var/lib/apt/lists/*

# pi and everything it depends on are pinned by package.json and package-lock.json. pi releases
# about weekly, so upgrade deliberately: edit the version in package.json, run
# `npm install --package-lock-only --ignore-scripts` in this directory, rebuild with
# `./demo.sh build`, and rerun the demo Job.
WORKDIR /opt/pi-agent
COPY package.json package-lock.json ./
RUN npm ci --ignore-scripts \
    && ln -s /opt/pi-agent/node_modules/.bin/pi /usr/local/bin/pi

# The script that starts pi in a sandbox (writes pi's config from PI_BASE_URL/PI_MODEL, then runs pi).
COPY pi-run.sh /usr/local/bin/pi-run.sh
RUN chmod 755 /usr/local/bin/pi-run.sh

RUN mkdir -p /workspace && chown node:node /workspace
USER node
WORKDIR /workspace

# /tmp is one of the few writable paths in a sandbox
ENV PI_CODING_AGENT_DIR=/tmp/pi-agent
