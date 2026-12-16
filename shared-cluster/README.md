# shared-cluster/

Scripts to run the demo on a cluster you share with others, where the Agent Sandbox operator is already installed (for example OpenShift AI). They work in one namespace and change nothing cluster-wide, apart from one role the gateway chart creates. The explanation, the same steps written out by hand, the model URL, and a troubleshooting table are in [`../docs/SHARED-CLUSTER.md`](../docs/SHARED-CLUSTER.md).

## Files

| File | What it is | Where it runs |
| --- | --- | --- |
| `install.sh` | Installs an OpenShell gateway (NVIDIA chart, default 0.0.116) into one namespace: checks the cluster is suitable, creates the namespace, the JWT signing key Secret, the helm release, and the RoleBinding that lets sandbox pods run. Safe to re-run. | Your machine |
| `demo.sh` | Runs the demo in that namespace: `build` (both images), `key` (the model API key), `run` (the demo Job, with logs), `interactive` (the toolbox pod and interactive pi), or `all` (build, key, run). Matches the CLI version to the gateway and derives the provider's model host from `PI_BASE_URL`. | Your machine |
| `cleanup.sh` | Removes everything the two scripts created: the helm release, the namespace, and the chart's cluster role. Asks for confirmation unless given `--yes`. | Your machine |
| `README.md` | This file. | |

## Quick start

```bash
export PI_BASE_URL=https://<model host>/<path>/v1   # your model's OpenAI-compatible URL
export PI_MODEL=<model id>
shared-cluster/install.sh
shared-cluster/demo.sh all --clipboard              # --clipboard is macOS; without it you are prompted for the key
shared-cluster/cleanup.sh
```

Settings are environment variables, all optional except the model:

| Variable | Default | Meaning |
| --- | --- | --- |
| `NAMESPACE` | `openshell-demo` | Where everything goes. Use the same value for every script. |
| `GATEWAY_VERSION` | `0.0.116` | The gateway's version, and the CLI version the runner image gets. |
| `PI_BASE_URL`, `PI_MODEL` | none | The model. Needed by `key`, `run` and `interactive`. |
| `OPENSHELL_GATEWAY_ENDPOINT` | the gateway in `NAMESPACE` | Only to use a gateway in another namespace. |
| `OPENSHELL_REPO` | `NVIDIA/OpenShell` for 0.0.x, else `ai-openshell/openshell` | Where the CLI release is downloaded from. |
