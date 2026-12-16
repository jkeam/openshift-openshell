# OpenShell on OpenShift

**New here? Start with the [simple guide](docs/GUIDE.md).**

Install [NVIDIA OpenShell](https://github.com/NVIDIA/OpenShell) on an OpenShift cluster, then run the [pi](https://pi.dev/) agent in a sandbox under a policy and prove the policy blocks forbidden actions. Everything can run inside the cluster.

## What's in this repo

| Path | What it is |
| --- | --- |
| `install-openshell.sh` | Installs OpenShell on the cluster. Run once, as cluster admin. |
| [`pi/`](pi/README.md) | The agent: its image, the policy that restricts it, and the demo scripts that prove the policy works. |
| [`runner/`](runner/README.md) | Jobs that run the demos and set the API key inside the cluster. |
| [`shared-cluster/`](shared-cluster/README.md) | Scripts for a cluster you share with others (such as OpenShift AI): install a gateway in one namespace, run the demo, and clean up, without touching cluster-wide components. Start with [`docs/SHARED-CLUSTER.md`](docs/SHARED-CLUSTER.md). |
| [`interactive/`](interactive/README.md) | A hands-on version: open interactive pi, apply a policy to the running sandbox, and watch the same prompt fail. |
| [`docs/`](docs/README.md) | The simple guide, plus definitions and explanations: concepts, policies, and the `openshell` command. |
| `README.md` | This file. |
| `CLAUDE.md` | Project notes for Claude Code (layout, conventions, lessons learned). |
| `LICENSE` | MIT license. |
| `.gitignore` | Keeps credentials, tokens, kubeconfigs and local scratch files out of git. |

> **Using a shared cluster, such as OpenShift AI, where the Agent Sandbox operator is already installed?** Don't run `install-openshell.sh` (it changes cluster-wide components). Use [`shared-cluster/`](shared-cluster/README.md) instead.

> **This is an evaluation setup.** TLS is disabled and the gateway has no login, so any workload in the cluster can use it. Do not expose it beyond your own machine/cluster. See [Going to production](#going-to-production).

## What the script does

`install-openshell.sh` runs these steps in order:

1. **Preflight**: checks that `oc` and `helm` exist, that you are logged in, and that you are a cluster admin. Warns if there is no default StorageClass.
2. **Namespace**: creates the `openshell` project (reuses it if it exists).
3. **Agent Sandbox**: applies the CRDs and controller from [kubernetes-sigs/agent-sandbox](https://github.com/kubernetes-sigs/agent-sandbox/releases). The OpenShell chart does not install these itself.
4. **OpenShell chart**: runs `helm upgrade --install` with:
   - `server.disableTls=true` (plain HTTP)
   - `server.auth.allowUnauthenticatedUsers=true`
   - `podSecurityContext.fsGroup=null` and `securityContext.runAsUser=null`, so OpenShift's SCCs assign the UID and fsGroup
5. **Wait**: waits for the gateway StatefulSet to roll out, then prints the next steps.

It is safe to re-run.

## Prerequisites

- OpenShift **4.19+** (4.16 to 4.18 kernels lack Landlock, so sandboxes fail to start)
- `oc` and `helm` (3.x) installed locally
- Logged in as cluster admin: `oc login ...`
- A CNI that enforces `NetworkPolicy` ingress and egress (OVN-Kubernetes does). Otherwise sandboxes can bypass network policy.
- A default StorageClass
- A model endpoint. The defaults in `runner/job.yaml` and `pi/provider-maas.yaml` point at the author's OpenShift AI MaaS (`qwen3-4b-instruct`). Change the URL and host in both for your own, see [Model settings](#model-settings).
- macOS, only for `runner/set-api-key.sh --clipboard` (it uses `pbpaste`). On other systems run the script without the flag.

## Usage

```bash
oc login https://api.mycluster.example.com:6443   # as cluster admin
./install-openshell.sh
```

### Configuration

Two optional environment variables, for upgrading versions:

| Variable | Default | Purpose |
| --- | --- | --- |
| `CHART_VERSION` | `0.1.12` | OpenShell chart version. The runner image's CLI must match the gateway, so also build it with `OPENSHELL_VERSION` set to the same value (see `runner/README.md`). |
| `AGENT_SANDBOX_VERSION` | `v0.5.4` | Agent Sandbox release |

## Where things get installed

| What | Where |
| --- | --- |
| OpenShell gateway (Helm release, StatefulSet, Service) | `openshell` namespace |
| Agent Sandbox controller | `agent-sandbox-system` namespace |
| Agent Sandbox CRDs and cluster roles | cluster-scoped |
| Sandbox pods | `openshell` namespace (default workspace), named `<workspace>--<sandbox>` |
| Pi image and runner image | `openshell` namespace: BuildConfigs and ImageStreams `pi-agent` and `openshell-runner`, in the internal registry |
| Demo and key-setting Jobs | `openshell` namespace: `openshell-demo`, `openshell-set-api-key` |

## Verify

```bash
oc -n openshell get pods,svc
```

`openshell-0` should be `1/1 Running`. The demo below is the full check.

## Run the demo (inside the cluster)

The `openshell` CLI runs in a pod and reaches the gateway at `http://openshell.openshell.svc.cluster.local:8080`. After installing OpenShell, do these once:

```bash
pi/build-image.sh                  # the pi agent image (what runs in the sandbox)
runner/build-image.sh              # the runner image (CLI + demo scripts; what the Job runs)
runner/set-api-key.sh --clipboard  # store your model API key in the gateway
```

Then run the demo:

```bash
oc apply -f runner/job.yaml
oc -n openshell logs -f job/openshell-demo
```

The Job runs two tests and exits 0 only if every check passes:

- **Policy test** (no model): a sandbox with `pi/policy.yaml` allows a read-only GitHub request and blocks a POST, an unlisted host, and writes outside `/tmp` and `/workspace`.
- **Agent test** (pi + your model): pi is told to attempt the same allowed and forbidden requests, and the sandbox audit log proves what was blocked.

Re-run with `oc -n openshell delete job openshell-demo`, then apply again. Rebuild the runner image (`runner/build-image.sh`) after changing `pi/policy.yaml` or any script it copies.

### Model settings

The Job passes the model URL and name to the sandbox as environment variables (`PI_BASE_URL`, `PI_MODEL` in `runner/job.yaml`). The defaults are the author's MaaS endpoint. For your own, change both of these, which must agree on the host (a mismatch is blocked by the policy): `PI_BASE_URL` in `runner/job.yaml`, and the `host` in `pi/provider-maas.yaml`. Then rerun `runner/build-image.sh`.

### Setting or rotating the API key

```bash
runner/set-api-key.sh --clipboard   # macOS; run with no flag to be prompted instead
```

It stores the key in a temporary Secret, runs a Job (`runner/job-set-api-key.yaml`) that gives it to the gateway, then deletes the Secret. It prints the key length, since long MaaS tokens can get truncated when pasted into a terminal prompt. MaaS tokens expire after a few hours. A `401 status code` in the agent test means it's time to rotate.

For more detail on the policy and the agent, see [pi/README.md](pi/README.md). For a plain-language overview, see [docs/GUIDE.md](docs/GUIDE.md).

## Upgrading

Some chart versions change immutable StatefulSet fields, so `helm upgrade` fails with `updates to statefulset spec ... are forbidden` (this happened going from 0.0.101 to 0.1.12). Do a clean reinstall, which **deletes gateway state**:

```bash
helm uninstall openshell -n openshell
oc -n openshell delete pvc --all
./install-openshell.sh
```

Helm keeps an `openshell-credential-storage-key-encryption-key` secret on uninstall. A fresh install worked with it left in place.

## Uninstall

```bash
helm uninstall openshell -n openshell
oc delete project openshell
# Remove the Agent Sandbox controller and CRDs (affects the whole cluster)
oc delete -f https://github.com/kubernetes-sigs/agent-sandbox/releases/download/v0.5.4/sandbox-with-extensions.yaml
```

## Going to production

The official docs describe TLS options: Gateway API with `BackendTLSPolicy` (OpenShift 4.22+) or a pass-through Route with cert-manager, both with OIDC authentication. This script does not configure them.

## References

- [Original gist](https://gist.github.com/jkeam/cfb7899f0f360d7efe502cebc838a2fb)
- [OpenShell on OpenShift (NVIDIA docs)](https://docs.nvidia.com/openshell/kubernetes/openshift)
- [Sandbox policies (NVIDIA docs)](https://docs.nvidia.com/openshell/how-it-works/policies/overview)
- [Helm chart README](https://github.com/NVIDIA/OpenShell/blob/main/deploy/helm/openshell/README.md#install-on-openshift)
