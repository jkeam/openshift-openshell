# OpenShell on OpenShift: the simple guide

Read this first. The other READMEs have the details.

## What this is, in four sentences

1. **OpenShell** runs AI agents (like pi) inside locked-down boxes called **sandboxes**.
2. A program called the **gateway** runs on your OpenShift cluster and manages those sandboxes.
3. You give the gateway a **policy** (what an agent may do) and a **provider** (a secret, like an API key).
4. The agent never sees the real key. OpenShell adds it only when the agent calls the model.

## The picture

```
 You                        OpenShift cluster
 ───                        ─────────────────────────────────────────────
                            ┌─────────────────────────────────────────┐
 oc apply -f job.yaml ───►  │ Job ("runner")                          │
                            │   has the `openshell` command           │
                            └───────────────┬─────────────────────────┘
                                            │ talks to
                                            ▼
                            ┌─────────────────────────────────────────┐
                            │ Gateway  (namespace: openshell)         │
                            │   stores: policies, providers (keys)    │
                            └───────────────┬─────────────────────────┘
                                            │ creates
                                            ▼
                            ┌─────────────────────────────────────────┐
                            │ Sandbox (a pod)                         │
                            │   runs pi from the pi image             │
                            │   follows the policy                    │
                            │   sees only a placeholder for the key   │
                            └─────────────────────────────────────────┘
```

Everything runs on the cluster.

The words used here (gateway, sandbox, policy, provider and so on) are defined in [CONCEPTS.md](CONCEPTS.md).

## The three things you actually do

### 1. Install OpenShell (once)

```bash
oc login ...                 # as cluster admin
./install-openshell.sh
oc -n openshell get pods     # openshell-0 should be 1/1 Running
```

> **Shared cluster (such as OpenShift AI) where the Agent Sandbox operator is already installed?** Skip `./install-openshell.sh`: it changes cluster-wide components. Use the scripts in [`shared-cluster/`](../shared-cluster/README.md) instead; see [SHARED-CLUSTER.md](SHARED-CLUSTER.md).

### 2. Run the demo

```bash
pi/build-image.sh                        # builds the pi image (first time, or after changes to pi/)
runner/build-image.sh                    # builds the runner image (first time, or after changes)
oc apply -f runner/job.yaml
oc -n openshell logs -f job/openshell-demo
```

Success looks like: `ALL TESTS PASSED`. The demo proves that pi is allowed to read GitHub, and is **blocked** from posting to GitHub or visiting any other site.

Run it again:

```bash
oc -n openshell delete job openshell-demo
oc apply -f runner/job.yaml
```

### 3. Change something

| I want to... | Do this |
| --- | --- |
| Change what the agent may do | Edit `pi/policy.yaml`, then `runner/build-image.sh` and rerun the Job |
| Use a new API key | Run `runner/set-api-key.sh --clipboard` (macOS), or without `--clipboard` to be prompted (below) |
| Use a different model | Change `PI_MODEL` in `runner/job.yaml`, then reapply the Job. For a different model **server**, also change `PI_BASE_URL` there **and** the host in `pi/provider-maas.yaml` (then `runner/build-image.sh`). The host in both places must match, or the policy blocks it. |

New API key (copy the token to your clipboard first; `--clipboard` needs macOS):

```bash
runner/set-api-key.sh --clipboard
```

It stores the key in the gateway through a Job in the cluster, then deletes the temporary Secret. It prints `Got a key of N characters`. A MaaS token is about 1,300 or more, so a much smaller number means the paste was cut off. Without `--clipboard` it prompts for the key instead.

MaaS tokens expire after a few hours, so expect to do this often. A `401 status code` in the agent test means the key has expired.

## When something goes wrong

| You see | Likely cause | Fix |
| --- | --- | --- |
| Agent test stops with `ERROR: the model rejected the API key (401)` | Token expired or wrong | Update the key (above) |
| `transport error` from `openshell` on your laptop | No port-forward running | Use the Job instead |
| `protobuf` or `invalid wire type` errors | CLI and gateway versions differ | Match the chart version to the CLI (README, Upgrading) |
| Agent can't do something you expected | The policy blocks it | Check `pi/policy.yaml`, and the audit log in the Job output |
| Helm says "updates to statefulset spec are forbidden" | Upgrade across versions | Clean reinstall (README, Upgrading) |

## Going deeper

- [../interactive/README.md](../interactive/README.md): try it by hand, with interactive pi and a live policy change
- [CONCEPTS.md](CONCEPTS.md): what the words mean and how the parts connect
- [POLICIES.md](POLICIES.md): how the policy file works
- [CLI.md](CLI.md): the `openshell` command and lessons learned
- What each file is, directory by directory: [../README.md](../README.md), [../pi/README.md](../pi/README.md), [../runner/README.md](../runner/README.md)
