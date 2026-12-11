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
| `build-image.sh` | Builds that image **inside the cluster** (an OpenShift BuildConfig), so you don't need Docker locally. It also copies files from other directories into the image: from `pi/` (`policy.yaml`, `test-policy.sh`, `test-agent.sh`, `pi-run.sh`, `provider-maas.yaml`) and `interactive/start-sandbox.sh`. | Your machine |
| `run.sh` | The demo Job's entrypoint. Waits for the gateway, checks the CLI and gateway versions match, runs the policy test and the agent test, and exits `0` only if both pass. | In the cluster (the Job's pod) |
| `provider-setup.sh` | Gives the gateway your API key: creates the `maas` provider, or updates its key if it already exists. Registers the provider profile first if needed. | In the cluster |
| `set-api-key.sh` | The one command you run to set or rotate the key. Prompts for it (or `--clipboard`), stores it in a temporary Secret, runs the key Job, shows the result, and deletes the Secret. | Your machine |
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

The image's CLI version (`OPENSHELL_VERSION` in `Dockerfile`) must equal the gateway's chart version (`CHART_VERSION` in `install-openshell.sh`). `run.sh` stops with a clear message if they differ.

Rebuild with `runner/build-image.sh` after changing anything the image contains: the files in this directory, or the files it copies from `pi/` (`policy.yaml`, the test scripts, `pi-run.sh`, `provider-maas.yaml`) and `interactive/start-sandbox.sh`. Changing only `job.yaml` or `job-set-api-key.yaml` needs no rebuild, just `oc apply` again.
