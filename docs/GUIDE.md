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

Everything runs on the cluster. No port-forward and nothing on your laptop is needed, as long as you use the Job.

## The words

| Word | Plain meaning |
| --- | --- |
| **Gateway** | The manager. One pod (`openshell-0`) in the `openshell` namespace. |
| **Sandbox** | A pod where an agent runs. Created from an image, with a policy. |
| **Image** | The packaged software inside a sandbox. Ours has pi in it. |
| **Policy** | A YAML file: what the agent may read, write, and connect to. Anything not allowed is blocked. |
| **Provider** | A stored secret (your model API key) the gateway keeps. |
| **Provider profile** | Says which host a secret may be sent to. |
| **Job** | A one-time task on OpenShift. Ours runs the demos. |

## The three things you actually do

### 1. Install OpenShell (once)

```bash
oc login ...                 # as cluster admin
./install-openshell.sh
oc -n openshell get pods     # openshell-0 should be 1/1 Running
```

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
| Use a new API key | Put it in the Secret, then rerun the Job (below) |
| Use a different model | Change `PI_MODEL` in `runner/job.yaml`, then reapply the Job. For a different model **server**, also change `PI_BASE_URL` there **and** the host in `pi/provider-maas.yaml` (then `runner/build-image.sh`). The host in both places must match, or the policy blocks it. |

New API key (copy the token to your clipboard first):

```bash
runner/set-api-key.sh --clipboard
```

It stores the key in the gateway through a Job in the cluster, then deletes the temporary Secret. It prints `Got a key of N characters`. A MaaS token is about 1,300 or more, so a much smaller number means the paste was cut off. Without `--clipboard` it prompts for the key instead.

MaaS tokens expire after a few hours, so expect to do this often. A `401 status code` in the agent test means the key has expired.

## Where things live

| Thing | Location |
| --- | --- |
| Installer | `install-openshell.sh` |
| The policy (rules for the agent) | `pi/policy.yaml` |
| Pi's model settings | `pi/models.json` |
| Which host your key may go to | `pi/provider-maas.yaml` |
| The Job that runs everything | `runner/job.yaml` |
| Sets or rotates the API key | `runner/set-api-key.sh` |
| Your API key | In the gateway, as the provider `maas`. Not in this repo. |

## When something goes wrong

| You see | Likely cause | Fix |
| --- | --- | --- |
| Agent test fails, model errors in the log | Token expired | Update the key (above) |
| `transport error` from `openshell` on your laptop | No port-forward running | Use the Job instead |
| `protobuf` or `invalid wire type` errors | CLI and gateway versions differ | Match the chart version to the CLI (README, Upgrading) |
| Agent can't do something you expected | The policy blocks it | Check `pi/policy.yaml`, and the audit log in the Job output |
| Helm says "updates to statefulset spec are forbidden" | Upgrade across versions | Clean reinstall (README, Upgrading) |

## Going deeper

- [../README.md](../README.md): installer options, verify, uninstall
- [../pi/README.md](../pi/README.md): how the policy and the pi demo work in detail
