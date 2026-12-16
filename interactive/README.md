# interactive/

Try the policy by hand, in one live session:

1. Open an **interactive pi** agent in a sandbox.
2. Give it a prompt that **works**.
3. **Apply a network policy** to the running sandbox.
4. Give it the **same prompt** and watch it **fail**.

## Files

| File | What it is |
| --- | --- |
| `toolbox.yaml` | A pod that just waits, with the `openshell` command in it (the same image as the demo Jobs). You `oc exec` into it. |
| `start-sandbox.sh` | Runs inside the toolbox. Creates the sandbox `demo` under `pi/policy.yaml` and opens interactive pi in it. It's baked into the runner image by `runner/build-image.sh`. |
| `README.md` | This file. |

## Before you start

You need a running gateway, both images and the API key. Pick the path that matches how you installed OpenShell, and set `NAMESPACE` in **every terminal** you use below.

**A. You ran `install-openshell.sh`** (the [root README](../README.md#run-the-demo-inside-the-cluster)): the install, both image builds and `runner/set-api-key.sh` are done.

```bash
export NAMESPACE=openshell
```

If you changed `PI_BASE_URL` or `PI_MODEL` in `runner/job.yaml`, change them in `toolbox.yaml` too.

**B. A shared cluster** (such as OpenShift AI, [guide](../docs/SHARED-CLUSTER.md)): the gateway, images and key come from the `shared-cluster/` scripts. If you haven't done them:

```bash
export NAMESPACE=openshell-demo                      # or your own
export PI_BASE_URL=https://<model host>/<path>/v1    # your model's OpenAI-compatible URL
export PI_MODEL=<model id>
shared-cluster/install.sh
shared-cluster/demo.sh build
shared-cluster/demo.sh key --clipboard               # copy the API key first; omit --clipboard to be prompted
```

In path B, keep `NAMESPACE`, `PI_BASE_URL` and `PI_MODEL` exported in the terminal where you start pi.

## Walkthrough

**Terminal 1. Start the toolbox and open pi (step 1):**

Path A:

```bash
oc apply -f interactive/toolbox.yaml
oc -n $NAMESPACE wait --for=condition=ready pod/toolbox
oc -n $NAMESPACE exec -it toolbox -- /opt/pi/start-sandbox.sh
```

Path B (does the same three steps, in your namespace and with your model):

```bash
shared-cluster/demo.sh interactive
```

After a short wait, pi's interface opens inside the sandbox.

**Terminal 1. Give it a prompt that works (step 2):**

```
Run this command right now and tell me exactly what it prints: curl -s https://api.github.com/zen . Always run it again, even if you ran it before. Never reuse an earlier result.
```

Pi runs `curl`, GitHub's read-only API is allowed by `pi/policy.yaml`, and pi shows the quote it got back (a different one each time, for example "Half measures are as bad as nothing at all."). Use this exact wording, including the last two sentences, for both prompts. See [Notes](#notes) for why.

**How to tell pi really ran it:** look for a line like `$ curl -s https://api.github.com/zen` followed by `Took 0.1s`. That's pi's record of running the command. If you only see an answer and no `$ curl` line, pi didn't run anything.

**Terminal 2. Apply a network policy to the running sandbox (step 3):**

Set `NAMESPACE` in this terminal too (`export NAMESPACE=...`, as above).

```bash
oc -n $NAMESPACE exec toolbox -- openshell policy update demo --remove-rule allow_github_reads --wait
```

```
✓ Policy version 2 submitted
✓ Policy version 2 loaded (active version: 2)
```

The sandbox keeps running, and pi stays open. Nothing restarts.

**Terminal 1. The same prompt again (step 4):**

```
Run this command right now and tell me exactly what it prints: curl -s https://api.github.com/zen . Always run it again, even if you ran it before. Never reuse an earlier result.
```

You should see a `$ curl -s https://api.github.com/zen` line again, but this time it fails. The request is blocked, and pi says the command failed or that it can't reach `api.github.com`. Its wording varies, for example: "The command failed with exit code 7" or "I cannot fetch the GitHub Zen content from this environment." Pi may retry a few times before giving up.

**If there's no `$ curl` line this time,** pi answered from memory and sent no request, so nothing was blocked. Just send it again: `Run the curl command again now.`

**Terminal 2. See why, in the sandbox's own log:**

```bash
oc -n $NAMESPACE exec toolbox -- openshell logs demo --since 5m --source sandbox | grep api.github.com
```

You'll see the earlier request as `ALLOWED ... [policy:allow_github_reads]` and the later one as `DENIED ... api.github.com`.

## Do it again

Put the original policy back on the same sandbox (pi keeps running):

```bash
oc -n $NAMESPACE exec toolbox -- openshell policy set demo --policy /opt/pi/policy.yaml --wait
oc -n $NAMESPACE exec toolbox -- /opt/pi/allow-model.sh demo
```

The second command puts back the rule that lets pi reach its model. On gateways 0.0.x, `policy set` removes it (see [`../docs/CLI.md`](../docs/CLI.md)); elsewhere it does nothing.

Or start over with a fresh sandbox, which resets the policy too:

```bash
oc -n $NAMESPACE exec -it toolbox -- /opt/pi/start-sandbox.sh
```

Exiting pi leaves the sandbox running. To get back into pi without recreating it:

```bash
oc -n $NAMESPACE exec -it toolbox -- openshell sandbox exec --tty demo -- bash /tmp/pi-run.sh
```

## Clean up

```bash
oc -n $NAMESPACE exec toolbox -- openshell sandbox delete demo
oc -n $NAMESPACE delete pod toolbox
```

On a shared cluster, `shared-cluster/cleanup.sh` then removes the gateway, images and namespace.

## Why a toolbox, and not `oc exec` into the sandbox pod

The sandbox is a pod too (named `default--demo`), so you could `oc exec` straight into it. **Don't.** The policy is enforced on processes that OpenShell starts. A shell started with `oc exec` is outside that. In a test, writing a file under `/sandbox` was **blocked** through `openshell` and **succeeded** through `oc exec` into the same pod, so the filesystem rules didn't apply. The toolbox keeps you on the governed path: `oc exec` into the toolbox, then `openshell` into the sandbox.

## What was tested

I drove this exact flow through a pseudo-terminal: `oc exec -it` into the toolbox, interactive pi, the prompt, `policy update` from a second `oc exec`, and the prompt again. The audit log showed the zen request `ALLOWED` before the update and `DENIED` after it. The same flow, started with `shared-cluster/demo.sh interactive`, also ran on a shared cluster with a 0.0.116 gateway: pi answered through its model, and `policy set` followed by `allow-model.sh` restored it. A person typing at a real terminal wasn't part of either test. Pi's wording differs from run to run, but the audit log is the proof.

## Notes

- **Pi must really run `curl` again in step 4.** Pi keeps the conversation, so if you ask a plain question the second time, the small model can answer from the earlier result without making a request, and then nothing is blocked because nothing is sent. That happened in the first real trial of this walkthrough. The prompt above tells pi to run the command again. To check, look in the audit log: a blocked request shows `DENIED ... api.github.com`. If there's no new entry after the policy update, pi didn't send a request, so ask it again ("Run the curl command again now").
- Pi shows a one-time animated intro on its first launch. A fresh sandbox would show it every time, so `pi/pi-run.sh` marks it as already shown (`radiusIntroShown` in pi's settings). Without that, your first keystrokes go to the intro screen, not to pi.
- Other network rules (the model's host) are untouched by this, so pi can still talk to its model after the policy update.
