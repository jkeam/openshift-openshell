# runner/

Everything that runs **inside the cluster** to drive OpenShell: run the demos, and set the model API key. The `openshell` command-line tool lives in a container image here, so no laptop and no tunnel to the gateway is involved.

## How the pieces fit

```
 you                       cluster
 ───                       ───────
 build-image.sh      ──►   image: openshell-runner  (CLI + scripts, from Dockerfile)

 oc apply job.yaml   ──►   Job runs run.sh ──► test-policy.sh, test-agent.sh   (from pi/)
 set-api-key.sh      ──►   Secret ──► Job (job-set-api-key.yaml) ──► provider-setup.sh
```

## Files

| File | What it is | Where it runs |
| --- | --- | --- |
| `Dockerfile` | Builds the **runner image**: a minimal Red Hat Linux image plus the `openshell` CLI (version-pinned, checksum-verified) and an `ssh` client (`sandbox upload` needs it). It copies the scripts into `/opt/pi/` and sets `run.sh` as the entrypoint. | At build time |
| `build-image.sh` | Builds that image **inside the cluster** (an OpenShift BuildConfig), so you don't need Docker locally. It also copies files from other directories into the image: from `pi/` (`allow-model.sh`, `policy.yaml`, `test-policy.sh`, `test-agent.sh`, `pi-run.sh`, `provider-maas.yaml`) and `interactive/start-sandbox.sh`. | Your machine |
| `run.sh` | The demo Job's entrypoint. Waits for the gateway, checks the CLI and gateway versions match, runs the policy test and the agent test, and exits `0` only if both pass. | In the cluster (the Job's pod) |
| `provider-setup.sh` | Gives the gateway your API key: creates the `maas` provider, or updates its key if it already exists. Registers the provider profile first if needed (`MAAS_HOST` and `MAAS_PORT` replace the profile's host and port). | In the cluster |
| `set-api-key.sh` | The one command you run to set or rotate the key. Prompts for it (or `--clipboard`), stores it in a temporary Secret, runs the key Job, shows the result, and deletes the Secret. Honors `NAMESPACE`, `MAAS_HOST`, `MAAS_PORT` and `OPENSHELL_GATEWAY_ENDPOINT` (see below). | Your machine |
| `apply.sh` | Applies `job.yaml`, `job-set-api-key.yaml` or `interactive/toolbox.yaml` to another namespace, with optional env overrides. Only needed for an OpenShell install that isn't ours (see below). | Your machine |
| `job.yaml` | The **demo Job**: starts the runner image, tells it where the gateway is, and passes the model settings (`PI_BASE_URL`, `PI_MODEL`). Needs the `maas` provider to exist first (`set-api-key.sh`). | Applied from your machine, runs in the cluster |
| `job-set-api-key.yaml` | The **key Job**: runs `provider-setup.sh` with the key from the Secret `maas-token`. Started by `set-api-key.sh`. | Applied from your machine, runs in the cluster |
| `README.md` | This file. | |

## Common tasks

```bash
runner/build-image.sh                 # build the image (first time, and after changing anything it copies)
runner/set-api-key.sh --clipboard     # set or rotate the API key
oc apply -f runner/job.yaml           # run the demos
oc -n openshell logs -f job/openshell-demo
```

To re-run the demo, delete the Job first: `oc -n openshell delete job openshell-demo`.

## When to rebuild the image

The image's CLI version (`OPENSHELL_VERSION` in `Dockerfile`) must equal the gateway's version (`CHART_VERSION` in `install-openshell.sh` if you installed it with our script). `run.sh` stops with a clear message if they differ.

To match a gateway someone else installed, set these when building (they override the `Dockerfile` defaults): `OPENSHELL_VERSION` (the gateway's version), `OPENSHELL_REPO` (the GitHub repo the CLI release comes from, default `ai-openshell/openshell`; older releases such as 0.0.x are under `NVIDIA/OpenShell`), and `NAMESPACE` (where to build, default `openshell`):

```bash
NAMESPACE=wksp-user5 OPENSHELL_VERSION=0.0.116 OPENSHELL_REPO=NVIDIA/OpenShell runner/build-image.sh
```

Rebuild with `runner/build-image.sh` after changing anything the image contains: the files in this directory, or the files it copies from `pi/` (`policy.yaml`, the test scripts, `pi-run.sh`, `provider-maas.yaml`) and `interactive/start-sandbox.sh`. Changing only `job.yaml` or `job-set-api-key.yaml` needs no rebuild, just `oc apply` again.

## Using an OpenShell someone else installed

If the gateway already exists (not installed by `install-openshell.sh`), don't run the installer. Instead point everything at that namespace and match the CLI to the gateway. The example uses namespace `wksp-user5`, gateway 0.0.116, and a model at `https://maas-rhdp.apps.maas.redhatworkshops.io/v1`. For an OpenShift AI MaaS model on the same cluster, the base URL looks like `https://maas.apps.<cluster domain>/<namespace>/<model>/v1`.

```bash
export NAMESPACE=wksp-user5
# 1. Build both images in that namespace (the CLI must match the gateway's version)
pi/build-image.sh
OPENSHELL_VERSION=0.0.116 OPENSHELL_REPO=NVIDIA/OpenShell runner/build-image.sh
# 2. Set the key. MAAS_HOST/MAAS_PORT replace the host and port in pi/provider-maas.yaml
MAAS_HOST=maas-rhdp.apps.maas.redhatworkshops.io MAAS_PORT=443 runner/set-api-key.sh
# 3. Run the demo (PI_BASE_URL's host must equal MAAS_HOST)
runner/apply.sh runner/job.yaml PI_BASE_URL=https://maas-rhdp.apps.maas.redhatworkshops.io/v1 PI_MODEL=qwen3-235b-a22b
oc -n "$NAMESPACE" logs -f job/openshell-demo
```

`apply.sh` rewrites the namespace, the image paths and the gateway address in the YAML, and sets the env vars you pass. The scripts also work with older CLIs (0.0.x): see [docs/CLI.md](../docs/CLI.md).

### Installing a gateway yourself on a shared cluster

See [`../shared-cluster/`](../shared-cluster/README.md) and [`../docs/SHARED-CLUSTER.md`](../docs/SHARED-CLUSTER.md): `shared-cluster/install.sh` installs a gateway in one namespace without touching cluster-wide components, and `shared-cluster/demo.sh` does the builds, key and run below with the right settings.
