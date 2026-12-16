# CLAUDE.md

## Project

Installs NVIDIA OpenShell on the OpenShift cluster the user is logged into as cluster admin (`install-openshell.sh`), then runs the pi agent in a sandbox under a policy and proves the policy blocks forbidden actions, all as in-cluster Jobs (`pi/`, `runner/`). `README.md` and `docs/` are the user-facing docs.

## Layout

- `install-openshell.sh`: the installer. Two optional env vars (`CHART_VERSION`, `AGENT_SANDBOX_VERSION`); namespace and release name are fixed at `openshell`.
- `docs/`: `GUIDE.md` (plain-language guide), `CONCEPTS.md` (definitions and how the parts connect), `POLICIES.md` (the policy file explained), `CLI.md` (commands and lessons learned).
- `README.md`: what the script does, prerequisites, config table, verify/uninstall steps.
- `runner/`: runs the pi demos inside the cluster. `Dockerfile` (UBI + openshell CLI, checksum-verified), `run.sh` (entrypoint), `build-image.sh`, `job.yaml`, `job-set-api-key.yaml`, `provider-setup.sh`, `apply.sh` (applies the YAMLs to another namespace with env overrides), plus `set-api-key.sh` (local helper: prompts for/reads the key, stores it in a temporary Secret, runs `job-set-api-key.yaml`, which calls `provider-setup.sh` in the image; key length is checked because MaaS JWTs exceed macOS's 1024-char tty line limit). The CLI talks to the gateway via `OPENSHELL_GATEWAY_ENDPOINT` (the in-cluster Service).
- `shared-cluster/`: install/demo/cleanup scripts for a cluster that already has the Agent Sandbox operator (installs only a gateway in one namespace; NVIDIA chart 0.0.x, matching CLI). Guide: `docs/SHARED-CLUSTER.md`.
- `interactive/`: hands-on flow (`toolbox.yaml`, `start-sandbox.sh`): `oc exec` into a toolbox pod, `openshell` into a sandbox with interactive pi, then `policy update` on the live sandbox. `start-sandbox.sh` is baked into the runner image.
- `pi/`: demo of running the pi agent under a policy: `Dockerfile`, `build-image.sh` (in-cluster build), `policy.yaml`, `allow-model.sh` (adds the model host to a sandbox's policy when the gateway doesn't; rerun after `policy set`), `test-policy.sh` (policy demo, no model), `test-agent.sh` (pi + real model demo), `provider-maas.yaml`, `pi-run.sh`, and a guide in `pi/README.md`. Model URL and id are injected via `sandbox create --env` (`PI_BASE_URL`, `PI_MODEL`); pi expands `$VARS` only in `apiKey`, so `pi-run.sh` generates `models.json`. Provider `--config` keys were NOT injected as env vars in testing (0.1.12). Never put API keys in these files; keys go in via `openshell provider create` only.

## Conventions

- Definitions and general explanations live in `docs/`. Directory READMEs only say what their files are and how to use them, and link to `docs/` for the rest. Don't define the same term in two places.
- Every directory has a `README.md` that explains each file in it (including itself). When you add, remove, or rename a file, update that directory's README.
- Bash. Installer and build scripts use `set -euo pipefail` and are idempotent (`helm upgrade --install`, reuse the namespace). The runner entrypoint and test scripts use `set -uo pipefail` (no `-e`) on purpose, so every check runs and gets reported.
- Keep the installer minimal: prefer deleting options over adding them. If you add an env var, document it in the README config table.
- Pinned defaults (chart 0.1.12, agent-sandbox v0.5.4, pi 1.9.1 in `pi/package.json`, with all its dependencies locked in `pi/package-lock.json`) were verified against a live cluster. pi releases about weekly, so bump it deliberately and rerun the demo Job. Node (`24-bookworm-slim`) and the runner base (`ubi9/ubi-minimal`) are pinned only to a major version on purpose, so they keep getting security patches. Bump deliberately. The gateway (`CHART_VERSION` in `install-openshell.sh`) and the runner's CLI (`OPENSHELL_VERSION` in `runner/Dockerfile`) must be the same version, or `sandbox create` fails with protobuf errors. `runner/run.sh` checks this and stops with a clear message.
- Never run the installer, or `shared-cluster/` scripts, against a cluster without the user's explicit say-so. Delete only what you created (`shared-cluster/cleanup.sh` does). Check syntax with `bash -n install-openshell.sh` and `shellcheck` if available.

## Domain notes

- Never `oc exec` straight into a sandbox pod to run the agent: policy is enforced on processes OpenShell starts (`openshell sandbox exec/connect`), and a shell from `oc exec` bypasses the filesystem rules (verified: a write to `/sandbox` succeeded that way and was blocked through OpenShell). Network rules can be changed on a running sandbox (`policy update`/`policy set --wait`, verified).
- In an interactive pi session, repeating a question can be answered from the conversation without running the tool (small model), so nothing is sent and nothing is blocked. The `interactive/` prompts say "run it again, never reuse an earlier result", and a real run shows a `$ curl ...` line. Verified by a user's session transcript.
- pi's first interactive launch shows a promo intro (setting `radiusIntroShown` in `$PI_CODING_AGENT_DIR/settings.json`); `pi/pi-run.sh` pre-sets it so keystrokes aren't swallowed.
- Agent Sandbox CRDs/controller must be installed before the OpenShell chart; the chart does not install them and fails preflight without them.
- On OpenShift, `podSecurityContext.fsGroup=null` and `securityContext.runAsUser=null` let SCCs assign IDs.
- The official docs say the `privileged` SCC is not needed, and the default install works without it, so the installer does not grant it. The original gist did. Gateways 0.0.x (NVIDIA's `ghcr.io` chart) do need it for the sandbox service account: without it sandbox pods are refused by SCC admission (verified on 0.0.116; see `runner/README.md`).
- The default setup is plaintext and unauthenticated: evaluation only. Production needs TLS plus OIDC (see the NVIDIA docs).
- Chart location: for 0.1.x, `quay.io/ai-openshell/charts/openshell` is current (the gist's `ghcr.io/nvidia/...` has no 0.1.x). The 0.0.x line is NVIDIA's `ghcr.io/nvidia/openshell/helm-chart` (0.0.116 verified); `shared-cluster/install.sh` uses it, and its CLI comes from `github.com/NVIDIA/OpenShell` releases.
- 0.0.x gateways differ from 0.1.x (verified on 0.0.116): `sandbox exec -n NAME`, no `policy lint`, profile commands under `provider`, no automatic model-host policy rule, the sandbox image needs `ip` (iproute2), sandbox pods need the `privileged` SCC, and the gateway needs a JWT key Secret. The scripts handle both; see `docs/CLI.md` and `docs/SHARED-CLUSTER.md`.
- `oc start-build --build-arg` is ignored for binary builds (it only warns). `runner/build-image.sh` rewrites the Dockerfile's ARG defaults in the build copy instead, and uses `--wait` so failed builds fail the script.
- Chart upgrades can fail on immutable StatefulSet fields; the fix is a clean reinstall (see README, Upgrading).

## References

- https://docs.nvidia.com/openshell/kubernetes/openshift
- https://github.com/NVIDIA/OpenShell/blob/main/deploy/helm/openshell/README.md#install-on-openshift
- https://gist.github.com/jkeam/cfb7899f0f360d7efe502cebc838a2fb
