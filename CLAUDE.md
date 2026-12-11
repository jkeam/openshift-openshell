# CLAUDE.md

## Project

A single bash script (`install-openshell.sh`) that installs NVIDIA OpenShell on the OpenShift cluster the user is currently logged into as cluster admin. `README.md` is the user-facing doc.

## Layout

- `install-openshell.sh`: the installer. Configured by env vars, no flags besides `--help`.
- `README.md`: what the script does, prerequisites, config table, verify/uninstall steps.
- `runner/`: runs the pi demos inside the cluster. `Dockerfile` (UBI + openshell CLI, checksum-verified), `run.sh` (entrypoint), `build-image.sh`, `job.yaml`, plus `set-api-key.sh` (local helper: prompts for/reads the key, stores it in a temporary Secret, runs `job-set-api-key.yaml`, which calls `provider-setup.sh` in the image; key length is checked because MaaS JWTs exceed macOS's 1024-char tty line limit). The CLI talks to the gateway via `OPENSHELL_GATEWAY_ENDPOINT` (in-cluster Service), so no port-forward is needed.
- `pi/`: demo of running the pi agent under a policy: `Dockerfile`, `build-image.sh` (in-cluster build), `policy.yaml`, `test-policy.sh` (policy demo, no model), `test-agent.sh` (pi + real model demo), `provider-maas.yaml`, `models.json`, `pi-run.sh`, and a guide in `pi/README.md`. Model URL and id are injected via `sandbox create --env` (`PI_BASE_URL`, `PI_MODEL`); pi expands `$VARS` only in `apiKey`, so `pi-run.sh` generates `models.json`. Provider `--config` keys were NOT injected as env vars in testing (0.1.12). Never put API keys in these files; keys go in via `openshell provider create` only.

## Conventions

- Bash with `set -euo pipefail`. Keep it idempotent (`helm upgrade --install`, reuse existing namespace).
- Every tunable is an env var with a default at the top of the script. When you add or change one, update the `--help` text and the README config table.
- Pinned defaults (chart 0.1.12, agent-sandbox v0.5.4) were verified against a live cluster. Bump deliberately, and keep the chart version matching the `openshell` CLI version (brew) or `sandbox create` fails with protobuf errors.
- Never run the script against a cluster without the user's explicit say-so. Check syntax with `bash -n install-openshell.sh` and `shellcheck` if available.

## Domain notes

- Agent Sandbox CRDs/controller must be installed before the OpenShell chart; the chart does not install them and fails preflight without them.
- On OpenShift, `podSecurityContext.fsGroup=null` and `securityContext.runAsUser=null` let SCCs assign IDs.
- The official docs say the `privileged` SCC is not needed, so it is opt-in (`GRANT_PRIVILEGED_SCC=true`). The original gist granted it.
- The default setup is plaintext and unauthenticated: evaluation only. Production needs TLS plus OIDC (see the NVIDIA docs).
- Chart location: `quay.io/ai-openshell/charts/openshell` is current. The gist's `ghcr.io/nvidia/...` is stale (no 0.1.x). Configurable via `CHART_REF`.
- Chart upgrades can fail on immutable StatefulSet fields; the fix is a clean reinstall (see README, Upgrading).

## References

- https://docs.nvidia.com/openshell/kubernetes/openshift
- https://github.com/NVIDIA/OpenShell/blob/main/deploy/helm/openshell/README.md#install-on-openshift
- https://gist.github.com/jkeam/cfb7899f0f360d7efe502cebc838a2fb
