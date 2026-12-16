# Concepts

What the words mean and how the parts connect. No commands here. For commands, see [GUIDE.md](GUIDE.md) and [CLI.md](CLI.md).

## Architecture

![OpenShell system architecture: user interfaces (CLI, SDK, TUI) talk to the gateway (API server, policy prover, durable state, compute driver). The compute driver places each sandbox in the OpenShell runtime, where a supervisor governs a network-isolated sandbox holding the untrusted agent. The only allowed network path is through the supervisor to approved external services and models. A policy lifecycle strip shows the agent proposing a change, the gateway's prover checking it, a human approving it, and the supervisor reloading it.](openshell-system-architecture.svg)

*Diagram from the [OpenShell documentation](https://docs.nvidia.com/openshell/), unmodified. It is Apache-2.0 licensed, and the license header is kept in the file.*

The diagram has three zones, read top to bottom:

- **User interfaces** are the ways you talk to OpenShell: the CLI (the `openshell` command we use), an SDK, and a terminal UI. They reach the gateway over gRPC/HTTP.
- **The gateway (control plane)** is the manager. Its **API server** handles requests and authentication. The **policy prover** checks proposed policy changes. **Durable state** stores sandboxes, policies, providers and settings. The **compute driver** creates each sandbox and fences it in.
- **The OpenShell runtime (data plane)** is where agents run. A **supervisor** governs the agent: it evaluates policy, resolves credentials, handles DNS and proxying, and keeps a session open to the gateway. The **sandbox** itself is network-isolated and holds the **agent**, which is untrusted. Its only permitted network path is a mediated channel to the supervisor, and the supervisor connects to the approved external services (APIs and tools) and models.

The **policy lifecycle** strip along the bottom is a separate path: the agent *proposes* a policy change, the gateway's prover checks it and flags risky new access, you approve it (manually by default), and the supervisor reloads the approved policy and retries. We haven't used that proposal flow here; our policy changes are made directly with `policy update` and `policy set`.

### How this maps to what we built

| In the diagram | In this repo's cluster |
| --- | --- |
| CLI | The `openshell` command in the runner image (and the toolbox pod) |
| Gateway | The `openshell-0` pod in the `openshell` namespace |
| Compute driver | The gateway's Kubernetes driver, which makes sandbox pods. Agent Sandbox (`agent-sandbox-system`) must be installed for it |
| Durable state | The gateway's database on its persistent volume: policies, and the `maas` provider |
| Supervisor | The process whose log lines (`openshell_supervisor`) end up in `openshell logs`. It fetches the sandbox's policy from the gateway |
| Sandbox and agent | The sandbox pod (`default--<name>`) running pi |
| Credential resolution | The placeholder `openshell:resolve...` that pi sees, swapped for the real key on allowed requests |
| External services and models | `api.github.com` (allowed by `allow_github_reads`) and the MaaS model host (allowed by the provider's rule) |

This fits what we saw with `oc exec` straight into a sandbox pod, which bypassed the filesystem rules (see [CLI.md](CLI.md)): the supervisor governs the agent's processes, and a shell opened from outside it is not governed. That is my reading of the diagram and the test, not something the docs state.

## The parts

| Term | What it is |
| --- | --- |
| **Gateway** | The manager. One pod (`openshell-0`) in the `openshell` namespace. It stores policies and credentials and creates sandboxes. The `openshell` command talks to it. |
| **Sandbox** | A pod where an agent runs. It's created from an image, with a policy, and optionally with providers attached. A sandbox ends when its main command ends. |
| **Image** | The packaged software inside a pod. This repo builds two: the **pi image** (what runs in the sandbox) and the **runner image** (what runs the demos). See [Two images](#two-images). |
| **Policy** | A YAML file saying what a sandbox may read, write, and connect to. Anything not allowed is blocked. See [POLICIES.md](POLICIES.md). |
| **Provider** | A stored secret, such as your model API key. The gateway keeps it. It is never stored in this repo. |
| **Provider profile** | Describes a type of provider: the environment variable that holds the key, the host the key may be sent to, and which programs may use it. A provider is created from a profile. |
| **Job** | A one-time task on OpenShift. Ours run the demos and set the API key. |
| **Secret** (Kubernetes) | An object holding sensitive data. We use one only as a temporary delivery truck for your API key. See [How the API key travels](#how-the-api-key-travels). |
| **BuildConfig** | An OpenShift object that builds an image inside the cluster. We use it so no local Docker is needed. |
| **Audit log** | The sandbox's own record of what it allowed and denied. The demos check it to prove the policy worked. |

## Two images

| Image | Contains | Used by |
| --- | --- | --- |
| **pi image** (`pi-agent`) | pi, Node.js, `curl`, `git` | The **sandbox**: the thing being controlled |
| **runner image** (`openshell-runner`) | The `openshell` command and the demo scripts | The **Job**: the thing doing the controlling |

```
runner pod (runner image)  ──asks──►  gateway  ──creates──►  sandbox (pi image)
```

## Key rules

- **Network access is deny-by-default.** No rule means blocked.
- **Rules match three things:** the program (binary), the destination (`host:port`), and, for `protocol: rest`, the HTTP method and path.
- **Network rules can change while a sandbox runs; filesystem rules are fixed when it's created.** The docs say so, and we tested the first half: removing a rule from a running sandbox blocked the next request immediately, with no restart (see [`../interactive/`](../interactive/README.md)).

## How the final policy is built

A sandbox's actual network rules come from two places, combined:

```
 policy.yaml                      provider profile (provider-maas.yaml)
 (you write it)                   (attached with --provider)
 ───────────────                  ───────────────────────────────
 allow_github_reads rule   +      _provider_maas rule
 allow GitHub reads               allow the model host
                  \                /
                   ▼              ▼
              the sandbox's effective policy
```

`policy.yaml` has no rule for the model host. On 0.1.x gateways, attaching the provider adds one automatically, named `_provider_maas`, built from the profile's `endpoints` and `binaries`. **0.0.x gateways don't** (tested on 0.0.116): the profile still limits where the key may be sent, but the sandbox's network policy has no rule for the model host and the proxy blocks it, so `pi/allow-model.sh` adds the rule (named `model`). See [CLI.md](CLI.md). In the audit log, each request is tagged with the rule that allowed it, for example `[policy:allow_github_reads]` or `[policy:_provider_maas]`.

## How the API key travels

```
your terminal / clipboard
   │  runner/set-api-key.sh
   ▼
temporary Secret ──► Job ──► gateway (stores the key)         ◄── the Secret is then deleted
                                  │
                                  ▼
                        sandbox sees only a placeholder: openshell:resolve...
                                  │  the agent calls the model
                                  ▼
                        OpenShell swaps in the real key, only for requests
                        to the allowed host from the allowed program
```

- The gateway keeps the key in its database on a persistent volume. It also holds a Kubernetes Secret, `openshell-credential-storage-key-encryption-key`, which appears to be the key that encrypts stored credentials. I did not verify the encryption scheme, so don't delete that Secret.
- Per the OpenShell docs, the substitution happens in the sandbox's proxy, and only after the network policy and the credential's host binding both allow the request.
- The temporary Secret exists only so the key can get into the Job's pod. Deleting it afterward leaves one stored copy, in the gateway.

## Where the model settings live

Reaching the model involves four separate things, in four places:

| Question | Answered by |
| --- | --- |
| What is the model's address, API style and name? | `PI_BASE_URL` and `PI_MODEL` (in `runner/job.yaml`). `pi/pi-run.sh` turns them into pi's own config at start. |
| What is the secret? | The provider (stored in the gateway) |
| Is pi allowed to send that secret to that host? | The provider profile (`pi/provider-maas.yaml`) |
| What else may the agent do? | The policy (`pi/policy.yaml`) |

So changing the model's host means changing two files that must agree: the URL pi uses, and the host the profile allows. If they differ, the sandbox blocks the request. That is the safety rule working: a key can't be redirected to a host you didn't approve.
