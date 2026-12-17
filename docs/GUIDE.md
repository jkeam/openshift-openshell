# OpenShell on OpenShift: the guide

What the parts are and how they connect, a hands-on walkthrough, and what to do when something breaks. For the commands to run, see the [README](../README.md). For the policy file, see [POLICIES.md](POLICIES.md).

## What this is

1. **OpenShell** runs AI agents (like pi) inside locked-down boxes called **sandboxes**.
2. A program called the **gateway** runs on your cluster and manages those sandboxes.
3. You give the gateway a **policy** (what an agent may do) and a **provider** (a secret, like an API key).
4. The agent never sees the real key. OpenShell adds it only when the agent calls the model.

```
 You                        OpenShift cluster
 ───                        ─────────────────────────────────────────
 ./demo.sh run ──────────►  Job (runner image: has the `openshell` command)
                                  │ talks to
                                  ▼
                            Gateway (pod openshell-0)
                              stores policies and providers (keys)
                                  │ creates
                                  ▼
                            Sandbox (a pod, pi image)
                              follows the policy
                              sees only a placeholder for the key
```

| Term | What it is |
| --- | --- |
| **Gateway** | The manager: one pod (`openshell-0`). Stores policies and credentials, creates sandboxes. The `openshell` command talks to it, never to OpenShift. |
| **Sandbox** | A pod where an agent runs, made from an image, with a policy and optional providers. It ends when its main command ends. |
| **Policy** | YAML saying what a sandbox may read, write and connect to. Anything not allowed is blocked. See [POLICIES.md](POLICIES.md). |
| **Provider** | A stored secret, such as your model API key. Kept by the gateway, never in this repo. |
| **Provider profile** | Describes a kind of provider: which environment variable holds the key, which host it may be sent to, and which programs may use it (`pi/provider-maas.yaml`). |
| **Audit log** | The sandbox's own record of what it allowed and denied. The demo checks it to prove the policy worked. |
| **pi image** (`pi-agent`) | pi, Node.js, `curl`, `git`: what runs *in* the sandbox, the thing being controlled. |
| **runner image** (`openshell-runner`) | The `openshell` CLI plus `runner/run.sh`: what runs the demo, the thing doing the controlling. Both images are built inside the cluster (BuildConfigs), so no local Docker is needed. |

NVIDIA's architecture diagram, unmodified (Apache-2.0, license header kept in the file): ![OpenShell system architecture: CLI, SDK and TUI talk to the gateway (API server, policy prover, durable state, compute driver); the compute driver places each sandbox in the runtime, where a supervisor governs a network-isolated sandbox holding the untrusted agent, whose only network path is through the supervisor.](openshell-system-architecture.svg) The **supervisor** governs the agent's processes and evaluates policy; a shell opened from outside it (`oc exec` into the sandbox pod) is not governed.

### Key rules

- **Network access is deny-by-default.** Rules match the program (binary), the destination (`host:port`) and, for `protocol: rest`, the HTTP method and path.
- **Network rules can change while a sandbox runs; filesystem rules are fixed when it's created.** Tested: removing a rule from a running sandbox blocked the next request with no restart.
- **A sandbox's network rules come from two places:** `policy.yaml` (the GitHub rule) plus the attached provider's rule for the model host (`_provider_maas`, added by 0.1.x gateways). 0.0.x gateways don't add it, so `run.sh` adds a rule named `model` itself.

### How the model settings and the key travel

| Question | Answered by |
| --- | --- |
| What is the model's address and name? | `PI_BASE_URL` and `PI_MODEL` from `.env`, passed to the sandbox as environment variables. `pi/pi-run.sh` turns them into pi's config. |
| What is the secret? | The provider in the gateway, created from the `maas-token` Secret. |
| May pi send it to that host? | The provider profile. Its host is derived from `PI_BASE_URL`, so the two always agree. If they differed, the sandbox would block the request: a key can't be redirected to a host you didn't approve. |
| What else may the agent do? | `pi/policy.yaml` |

```
./demo.sh key ──► Secret maas-token ──► Job/toolbox env ──► run.sh registers the provider in the gateway
                                                              │
                          sandbox sees only a placeholder: openshell:resolve...
                                                              │ the agent calls the model
                          OpenShell swaps in the real key, only for requests
                          to the allowed host from the allowed program
```

The Secret stays in your namespace (`./demo.sh clean` removes it). Per the OpenShell docs, the substitution happens in the sandbox's proxy, after both the network policy and the credential's host binding allow the request. The gateway also keeps a Secret `openshell-credential-storage-key-encryption-key`; don't delete it.

## Try it by hand

Open interactive pi in a sandbox, give it a prompt that works, change the network policy on the running sandbox, give the same prompt, and watch it fail. You need your `.env` filled in (README, step 2), and `./demo.sh build` and `./demo.sh key` done (or just `./demo.sh all` once).

**Terminal 1.** Start the toolbox pod (a pod with the `openshell` command that you `oc exec` into) and open pi:

```bash
./demo.sh interactive
```

**Terminal 1.** Give pi a prompt that works. Use this exact wording, including the last two sentences, for both prompts (see Notes):

```
Run this command right now and tell me exactly what it prints: curl -s https://api.github.com/zen . Always run it again, even if you ran it before. Never reuse an earlier result.
```

Pi runs `curl`, the policy allows GitHub reads, and pi shows the quote it got back. To tell pi really ran it, look for a `$ curl -s https://api.github.com/zen` line followed by `Took 0.1s`. No `$ curl` line means pi answered from memory.

**Terminal 2.** Remove the GitHub rule from the running sandbox (set `NAMESPACE` here too if it isn't `openshell`):

```bash
oc -n $NAMESPACE exec toolbox -- openshell policy update demo --remove-rule allow_github_reads --wait
```

The sandbox keeps running and pi stays open. **Terminal 1:** send the same prompt again. You should see the `$ curl` line again, but it fails: the request is blocked and pi says the command failed or it can't reach `api.github.com` (its wording varies; it may retry). **Terminal 2:** see why, in the sandbox's own log:

```bash
oc -n $NAMESPACE exec toolbox -- openshell logs demo --since 5m --source sandbox | grep api.github.com
```

The earlier request shows `ALLOWED ... [policy:allow_github_reads]`, the later one `DENIED ... api.github.com`.

**Do it again.** Put the original policy back on the same sandbox, then re-add the model rule (on 0.0.x gateways `policy set` removes it; elsewhere the second command does nothing). Or run `./demo.sh interactive` for a fresh sandbox. Exiting pi leaves the sandbox running; to get back in:

```bash
oc -n $NAMESPACE exec toolbox -- openshell policy set demo --policy /opt/pi/policy.yaml --wait
oc -n $NAMESPACE exec toolbox -- /opt/pi/run.sh allow-model demo
oc -n $NAMESPACE exec -it toolbox -- openshell sandbox exec --tty -n demo -- pi-run.sh
```

Clean up with `./demo.sh clean`.

**Why a toolbox and not `oc exec` into the sandbox pod?** Policy is enforced on processes OpenShell starts. In a test, writing under `/sandbox` was blocked through `openshell` and succeeded through `oc exec` into the same pod. The toolbox keeps you on the governed path.

**Notes**
- Pi keeps the conversation: a plain "do it again" can be answered from memory without sending anything, so nothing is blocked. That's why the prompt says to run it again. Check the audit log: a blocked request shows `DENIED`; no new entry means pi sent nothing, so ask again.
- Pi shows a one-time animated intro on first launch; `pi/pi-run.sh` marks it shown so your first keystrokes aren't swallowed.
- The model's host rule is untouched by this, so pi can still reach its model after the update.

## Shared clusters and other people's gateways

- **Model URL on OpenShift AI (MaaS):** `oc get maasmodelref -A`; the `ENDPOINT` column is the host. For any other server, use its base URL and test it first: `curl -s -H "Authorization: Bearer $KEY" $PI_BASE_URL/models`.
- **What `shared-install` changes:** in your namespace only, the gateway (helm release `openshell`, StatefulSet, Service, 1 GiB volume), the JWT signing-key Secret `openshell-jwt-keys` (0.0.x gateways won't start without it), and a RoleBinding that lets sandbox pods use the `privileged` SCC (0.0.x sandboxes are refused without it; 0.1.x doesn't need it). Cluster-wide, only the ClusterRole and binding `openshell-node-reader`, which the chart creates. It never touches CRDs or the operator. Two installs with the same name collide on that role, so it checks first.
- **Why a different chart:** the shared cluster this was verified on already ran NVIDIA's `ghcr.io/nvidia/openshell/helm-chart` 0.0.116 gateways. The 0.1.x line is `quay.io/ai-openshell/charts/openshell`.
- **Using a gateway someone else installed:** don't install one. Set `NAMESPACE` to a namespace you can write to, `GATEWAY_VERSION` to the gateway's version (`oc -n <gw ns> get statefulset -o jsonpath='{..image}'`), then `./demo.sh build`. The demo reaches the gateway at `openshell.$NAMESPACE.svc`, so the gateway must be in the namespace you run the demo in (a gateway in a different namespace is not supported). When you're done, remove the `maas` provider you created in their gateway (`openshell provider delete maas`, from the toolbox).

## When something goes wrong

| You see | Cause and fix |
| --- | --- |
| `ERROR: the model rejected the API key (401)` in the agent test | Token expired or wrong. Put a fresh one in `.env` (`MAAS_API_KEY`), then `./demo.sh key`. |
| `missing required setting(s)` | Fill in `.env` (copy `.env.example`). |
| `protobuf` or `invalid wire type` errors, or `runner CLI is X but the gateway is Y` | CLI and gateway versions differ. Set `GATEWAY_VERSION` to the gateway's version and `./demo.sh build`. |
| `transport error` from `openshell` on your laptop | The `openshell` command needs a tunnel to the gateway from outside the cluster. Use `./demo.sh` instead; everything runs in the cluster. |
| Agent can't do something you expected | The policy blocks it. Check `pi/policy.yaml` and the audit log in the Job output. |
| Agent says `Proxy response (403)`; audit log says `endpoint <host>:443 is not allowed by any policy` | The model host isn't in the sandbox policy (0.0.x gateways). `run.sh` adds it; if you create a sandbox yourself: `openshell policy update NAME --add-endpoint HOST:443:read-write:rest:enforce --binary /usr/local/bin/node --wait`. |
| A sandbox stays in `Requesting compute`; controller log says `unable to validate against any security context constraint` | 0.0.x sandbox service account lacks the `privileged` SCC. `./demo.sh shared-install` creates the RoleBinding. |
| `Sandbox never became ready`; pod log says `trusted ip helper not found` | The sandbox image lacks `ip`. `pi/Dockerfile` installs `iproute2`; rebuild. |
| Helm says `updates to statefulset spec are forbidden` | Upgrade across versions: clean reinstall (README, Upgrading). |
| `ClusterRole openshell-node-reader ... belongs to another install` | Another gateway uses the name; use that one. |
| Image build fails with `curl: (22) ... 504` | GitHub was briefly down. Rebuild. |
| The Job can't pull `openshell-runner` | The build didn't finish: `oc -n $NAMESPACE get builds`. |

## `openshell` command notes

```bash
openshell status                                          # is the gateway reachable?
openshell sandbox list / delete NAME
openshell sandbox exec -n NAME -- <cmd>                   # add --tty for interactive
openshell logs NAME --since 10m --source sandbox          # the audit log
openshell policy get NAME --full                          # effective policy, including provider rules (--base: only yours)
openshell policy update NAME --remove-rule RULE --wait    # change network rules on a running sandbox
openshell policy set NAME --policy FILE --wait            # replace the whole policy
openshell policy list NAME                                # versions, and which is loaded
openshell provider list                                   # names only, never the keys
```

Lessons learned:
- **0.0.x differs in a few places:** `sandbox exec` takes `-n NAME`, there's no `policy lint`, profile commands live under `provider` (`provider list-profiles`, `provider profile import`). `run.sh` handles both. Audit-log wording also differs (`https://api.github.com/user` vs `http://api.github.com:443/user`), so the tests match loosely.
- **Sandbox names are limited to 19 characters** (`name exceeds maximum length`).
- **The stock sandbox image has only `sh`.** Use an image with the tools the agent needs. Pi writes to `$HOME/.pi` and the sandbox home is read-only, so `pi-run.sh` points `HOME` at `/tmp`.
- **Filesystem policy changes need a new sandbox.** Add every directory the agent must read (such as `/opt`) to `read_only`.
- **MaaS tokens are long JWTs that expire after a few hours.** A macOS terminal prompt cuts input at ~1,000 characters, so `./demo.sh key` switches the terminal to character mode and prints the length it got (a MaaS token is ~1,300+).
- **`oc start-build --build-arg` is ignored for binary builds**, so `demo.sh build` rewrites the Dockerfile's ARG lines in a copy.
