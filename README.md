# OpenShell on OpenShift

Install [NVIDIA OpenShell](https://github.com/NVIDIA/OpenShell) on an OpenShift cluster, then run the [pi](https://pi.dev/) agent in a sandbox under a policy and prove the policy blocks forbidden actions. Everything runs inside the cluster. New to OpenShell? Read [docs/GUIDE.md](docs/GUIDE.md) for what the parts are.

> **Evaluation setup.** TLS is off and the gateway has no login, so any workload in the cluster can use it. Don't expose it beyond your own cluster. Production needs TLS plus OIDC; see the [NVIDIA docs](https://docs.nvidia.com/openshell/kubernetes/openshift).

## Prerequisites

- OpenShift **4.19+** (4.16 to 4.18 kernels lack Landlock, so sandboxes fail to start), with a CNI that enforces `NetworkPolicy` (OVN-Kubernetes does) and a default StorageClass
- `oc` and `helm` (3.x), logged in with `oc login`
- A model endpoint: any OpenAI-compatible server (its base URL and model id) and its API key

## 1. Install a gateway

Pick one.

**Your own cluster** (you are cluster admin): installs the Agent Sandbox operator (cluster-wide) and the gateway.

```bash
./install-openshell.sh
```

Optional env vars: `CHART_VERSION` (default `0.1.12`) and `AGENT_SANDBOX_VERSION` (default `v0.5.4`). It is safe to re-run.

**A shared cluster** (such as OpenShift AI, where the Agent Sandbox operator already exists): installs only a gateway in one namespace, and never touches cluster-wide parts. Needs `openssl` too. Put `NAMESPACE=openshell-demo` and `GATEWAY_VERSION=0.0.116` in `.env` (step 2), then:

```bash
./demo.sh shared-install
```

## 2. Configure

All settings live in a `.env` file at the repo root. It is gitignored, so it won't be committed. Create it from the template and fill it in:

```bash
cp .env.example .env
```

A filled-in `.env` looks like this (one `KEY=value` per line, no quotes needed, no trailing comments):

```
NAMESPACE=openshell
PI_BASE_URL=https://maas.apps.example.com/external-models/my-model/v1
PI_MODEL=my-model
MAAS_API_KEY=your-api-key
```

| Setting | Needed by | What it is |
| --- | --- | --- |
| `PI_BASE_URL` | `run`, `interactive` | Your model's OpenAI-compatible base URL, the part before `/chat/completions`. On OpenShift AI with MaaS, `oc get maasmodelref -A` shows the endpoint host; the URL is `https://<endpoint host>/<namespace>/<model>/v1`. |
| `PI_MODEL` | `run`, `interactive` | The model id. |
| `MAAS_API_KEY` | `key`, `all` | Your model API key. If you leave it out, `key` prompts you for it. MaaS tokens expire after a few hours, so update it when you get a `401`. |
| `NAMESPACE` | all | Where the gateway and everything else live. Default `openshell`. |
| `GATEWAY_VERSION` | `build`, `shared-install` | The gateway's version. The runner's CLI is built to match it (a mismatch fails with protobuf errors, and the demo says so). Default `0.1.12`; `0.0.116` for the shared-cluster gateway. |

Variables exported in your shell win over `.env`. A command that is missing a required setting stops at once and says which. The key is the only secret: keep `.env` out of git (it already is).

## 3. Run the demo

```bash
./demo.sh all    # build both images, store the key from .env, run the demo
```

The steps also run one at a time: `build`, `key`, `run`. Success ends with `ALL TESTS PASSED`. The Job runs two tests and exits 0 only if every check passes:

- **Policy test** (no model): a sandbox under `pi/policy.yaml` allows a read-only GitHub request and blocks a POST, any other host, and writes outside `/tmp` and `/workspace`.
- **Agent test** (pi + your model): pi is told to attempt the same allowed and forbidden requests, and the sandbox audit log proves what was blocked.

Rerun with `./demo.sh run`. MaaS tokens expire after a few hours; a `401` in the agent test means put a fresh token in `.env` and run `./demo.sh key` again. For the hands-on version (interactive pi, change the policy live): `./demo.sh interactive`, then follow [DEMO_README.md](DEMO_README.md).

| I want to... | Do this |
| --- | --- |
| Change what the agent may do | Edit `pi/policy.yaml`, `./demo.sh build`, rerun |
| Use a new API key | Update `MAAS_API_KEY` in `.env`, then `./demo.sh key` |
| Use a different model | Change `PI_MODEL` (and `PI_BASE_URL` for another server) in `.env`, then rerun. If you changed the server, delete the old `maas` provider profile in the gateway first; an existing profile keeps its old host. |

## Clean up

```bash
./demo.sh clean              # the Job, toolbox pod, sandbox and key Secret (run `./demo.sh key` again before the next run)
```

Remove OpenShell itself:

```bash
# Your own cluster
helm uninstall openshell -n openshell && oc delete project openshell
oc delete -f https://github.com/kubernetes-sigs/agent-sandbox/releases/download/v0.5.4/sandbox-with-extensions.yaml   # cluster-wide

# Shared cluster: removes the gateway and the namespace, never the operator
./demo.sh shared-cleanup
```

**Upgrading** some chart versions fails with `updates to statefulset spec ... are forbidden` (immutable StatefulSet fields). Do a clean reinstall, which **deletes gateway state**: `helm uninstall openshell -n openshell`, `oc -n openshell delete pvc --all`, then `./install-openshell.sh` again.

## What's here

| Path | What it is |
| --- | --- |
| `install-openshell.sh` | Installs the Agent Sandbox operator and the gateway (your own cluster). |
| `demo.sh` | Everything else: `build`, `key`, `run`, `interactive`, `all`, `clean`, `shared-install`, `shared-cleanup`. |
| `.env.example` | Template for your `.env`. |
| `pi/` | The agent: its image (`Dockerfile`, `package*.json`), the policy (`policy.yaml`), the provider profile (`provider-maas.yaml`) and the script that starts pi in a sandbox (`pi-run.sh`, baked into the pi image). pi is pinned in `package.json`; bump it deliberately and rerun the demo. |
| `runner/` | What runs in the cluster: the runner image (`Dockerfile`: the `openshell` CLI, checksum-verified), its script (`run.sh`: the tests and the interactive mode), the demo Job (`job.yaml`) and the toolbox pod (`toolbox.yaml`). The two YAMLs hold `${...}` placeholders that `demo.sh` fills in. |
| `DEMO_README.md` | Step-by-step instructions for the automated and interactive demos, including how to reset. |
| `docs/` | `GUIDE.md` (concepts, why the interactive demo works, troubleshooting), `POLICIES.md` (the policy file explained), and NVIDIA's architecture diagram. |

## References

- [OpenShell on OpenShift (NVIDIA docs)](https://docs.nvidia.com/openshell/kubernetes/openshift) and the [Helm chart README](https://github.com/NVIDIA/OpenShell/blob/main/deploy/helm/openshell/README.md#install-on-openshift)
- [Sandbox policies (NVIDIA docs)](https://docs.nvidia.com/openshell/how-it-works/policies/overview)
- [Original gist](https://gist.github.com/jkeam/cfb7899f0f360d7efe502cebc838a2fb)
