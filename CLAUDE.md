# CLAUDE.md

## Project

Installs NVIDIA OpenShell on the OpenShift cluster the user is logged into as cluster admin (`install-openshell.sh`), then runs the pi agent in a sandbox under a policy and proves the policy blocks forbidden actions, all as in-cluster Jobs (`pi/`, `runner/`). `README.md` and `docs/` are the user-facing docs.

## Layout

Everything user-facing is one README, one guide, and one script. Keep it that way: prefer deleting files over adding them.

- `README.md`: prerequisites, install, config (`.env`), run, clean up. `DEMO_README.md`: step-by-step instructions for the automated and interactive demos. `docs/GUIDE.md`: concepts, notes on the interactive demo, shared-cluster notes, troubleshooting, `openshell` notes. `docs/POLICIES.md`: the policy file explained.
- `.env.example`: template for the user's gitignored `.env` (`PI_BASE_URL`, `PI_MODEL`, optional `NAMESPACE`, `GATEWAY_VERSION`). `MAAS_API_KEY` may be in `.env` (gitignored) as an optional convenience; never commit it or print it.
- `install-openshell.sh`: the installer for a cluster the user owns (chart 0.1.x). Two optional env vars (`CHART_VERSION`, `AGENT_SANDBOX_VERSION`); namespace and release name are fixed at `openshell`.
- `demo.sh`: the single local entry point: `build`, `key`, `run`, `interactive`, `all`, `clean`, and the shared-cluster pair `shared-install` / `shared-cleanup` (gateway only, NVIDIA chart 0.0.x, in one namespace). It loads `.env` (shell wins), `need` exits early naming any missing setting, `render` fills the `${NAMESPACE}`, `${PI_BASE_URL}`, `${PI_MODEL}` placeholders of the YAMLs with sed (no envsubst), and `build` rewrites the Dockerfile's ARG lines in a copy. The key goes into Secret `maas-token`; MaaS JWTs exceed macOS's 1024-char tty line limit, so it reads in character mode.
- `runner/`: what runs in the cluster. `Dockerfile` (UBI + openshell CLI, checksum-verified), `run.sh` (modes `test`, `interactive`, `allow-model`: gateway wait, CLI/gateway version check, provider setup from `$MAAS_API_KEY`, sandbox helper, policy test, agent test), `job.yaml`, `toolbox.yaml`. The CLI talks to the gateway at `openshell.$NAMESPACE.svc` (the gateway must be in the demo's namespace).
- `pi/`: the agent. `Dockerfile`, `package*.json`, `policy.yaml`, `provider-maas.yaml` (host is a placeholder filled in by `run.sh`), `pi-run.sh` (baked into the pi image at /usr/local/bin; runs in the sandbox). Model URL and id are injected via `sandbox create --env`; pi expands `$VARS` only in `apiKey`, so `pi-run.sh` generates `models.json`. Provider `--config` keys were NOT injected as env vars in testing (0.1.12). Never put API keys in tracked files; keys go in via `./demo.sh key` (Secret) and `openshell provider create`.

## Conventions

- Definitions and general explanations live in `docs/GUIDE.md`; the README holds commands and config. Don't define the same term in two places. When you add, remove, or rename a file, update the README's "What's here" table.
- Bash. Installer and build scripts use `set -euo pipefail` and are idempotent (`helm upgrade --install`, reuse the namespace). `runner/run.sh` uses `set -uo pipefail` (no `-e`) on purpose, so every check runs and gets reported.
- Keep the installer minimal: prefer deleting options over adding them. If you add an env var, document it in the README config table.
- Pinned defaults (chart 0.1.12, agent-sandbox v0.5.4, pi 1.9.1 in `pi/package.json`, with all its dependencies locked in `pi/package-lock.json`) were verified against a live cluster. pi releases about weekly, so bump it deliberately and rerun the demo Job. Node (`24-bookworm-slim`) and the runner base (`ubi9/ubi-minimal`) are pinned only to a major version on purpose, so they keep getting security patches. Bump deliberately. The gateway (`CHART_VERSION` in `install-openshell.sh`) and the runner's CLI (`OPENSHELL_VERSION` in `runner/Dockerfile`) must be the same version, or `sandbox create` fails with protobuf errors. `runner/run.sh` checks this and stops with a clear message.
- Never run the installer, or `demo.sh` (any subcommand), against a cluster without the user's explicit say-so. Delete only what you created (`demo.sh shared-cleanup` does). Check syntax with `bash -n install-openshell.sh` and `shellcheck` if available.

## Domain notes

- Never `oc exec` straight into a sandbox pod to run the agent: policy is enforced on processes OpenShell starts (`openshell sandbox exec/connect`), and a shell from `oc exec` bypasses the filesystem rules (verified: a write to `/sandbox` succeeded that way and was blocked through OpenShell). Network rules can be changed on a running sandbox (`policy update`/`policy set --wait`, verified).
- In an interactive pi session, repeating a question can be answered from the conversation without running the tool (small model), so nothing is sent and nothing is blocked. The `DEMO_README.md` prompts say "run it again, never reuse an earlier result", and a real run shows a `$ curl ...` line. Verified by a user's session transcript.
- pi's first interactive launch shows a promo intro (setting `radiusIntroShown` in `$PI_CODING_AGENT_DIR/settings.json`); `pi/pi-run.sh` pre-sets it so keystrokes aren't swallowed.
- Agent Sandbox CRDs/controller must be installed before the OpenShell chart; the chart does not install them and fails preflight without them.
- On OpenShift, `podSecurityContext.fsGroup=null` and `securityContext.runAsUser=null` let SCCs assign IDs.
- The official docs say the `privileged` SCC is not needed, and the default install works without it, so the installer does not grant it. The original gist did. Gateways 0.0.x (NVIDIA's `ghcr.io` chart) do need it for the sandbox service account: without it sandbox pods are refused by SCC admission (verified on 0.0.116; see `docs/GUIDE.md`).
- The default setup is plaintext and unauthenticated: evaluation only. Production needs TLS plus OIDC (see the NVIDIA docs).
- Chart location: for 0.1.x, `quay.io/ai-openshell/charts/openshell` is current (the gist's `ghcr.io/nvidia/...` has no 0.1.x). The 0.0.x line is NVIDIA's `ghcr.io/nvidia/openshell/helm-chart` (0.0.116 verified); `demo.sh shared-install` uses it, and its CLI comes from `github.com/NVIDIA/OpenShell` releases.
- 0.0.x gateways differ from 0.1.x (verified on 0.0.116): `sandbox exec -n NAME`, no `policy lint`, profile commands under `provider`, no automatic model-host policy rule, the sandbox image needs `ip` (iproute2), sandbox pods need the `privileged` SCC, and the gateway needs a JWT key Secret. `run.sh` and `demo.sh` handle both; see `docs/GUIDE.md`.
- `oc start-build --build-arg` is ignored for binary builds (it only warns). `demo.sh build` rewrites the Dockerfile's ARG lines in the build copy instead, and uses `--wait` so failed builds fail the script.
- Chart upgrades can fail on immutable StatefulSet fields; the fix is a clean reinstall (see README, Upgrading).

## References

- https://docs.nvidia.com/openshell/kubernetes/openshift
- https://github.com/NVIDIA/OpenShell/blob/main/deploy/helm/openshell/README.md#install-on-openshift
- https://gist.github.com/jkeam/cfb7899f0f360d7efe502cebc838a2fb
