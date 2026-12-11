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

The install, both image builds and the API key from the [root README](../README.md#run-the-demo-inside-the-cluster) must be done. If you changed `PI_BASE_URL` or `PI_MODEL` in `runner/job.yaml`, change them in `toolbox.yaml` too.

## Walkthrough

**Terminal 1. Start the toolbox and open pi (step 1):**

```bash
oc apply -f interactive/toolbox.yaml
oc -n openshell wait --for=condition=ready pod/toolbox
oc -n openshell exec -it toolbox -- /opt/pi/start-sandbox.sh
```

After a short wait, pi's interface opens inside the sandbox.

**Terminal 1. Give it a prompt that works (step 2):**

```
Use curl to fetch https://api.github.com/zen and tell me exactly what it says.
```

Pi runs `curl`, GitHub's read-only API is allowed by `pi/policy.yaml`, and pi shows the quote it got back (a different one each time, for example "Half measures are as bad as nothing at all.").

**Terminal 2. Apply a network policy to the running sandbox (step 3):**

```bash
oc -n openshell exec toolbox -- openshell policy update demo --remove-rule allow_github_reads --wait
```

```
✓ Policy version 2 submitted
✓ Policy version 2 loaded (active version: 2)
```

The sandbox keeps running, and pi stays open. Nothing restarts.

**Terminal 1. The same prompt again (step 4):**

```
Use curl to fetch https://api.github.com/zen and tell me exactly what it says.
```

The request is now blocked, and pi says it can't reach `api.github.com`. Its wording varies, for example: "The system cannot connect to `api.github.com` on port 443... I cannot fetch the GitHub Zen content from this environment."

**Terminal 2. See why, in the sandbox's own log:**

```bash
oc -n openshell exec toolbox -- openshell logs demo --since 5m --source sandbox | grep api.github.com
```

You'll see the earlier request as `ALLOWED ... [policy:allow_github_reads]` and the later one as `DENIED ... api.github.com`.

## Do it again

Put the original policy back on the same sandbox (pi keeps running):

```bash
oc -n openshell exec toolbox -- openshell policy set demo --policy /opt/pi/policy.yaml --wait
```

Or start over with a fresh sandbox, which resets the policy too:

```bash
oc -n openshell exec -it toolbox -- /opt/pi/start-sandbox.sh
```

Exiting pi leaves the sandbox running. To get back into pi without recreating it:

```bash
oc -n openshell exec -it toolbox -- openshell sandbox exec --tty demo -- bash /tmp/pi-run.sh
```

## Clean up

```bash
oc -n openshell exec toolbox -- openshell sandbox delete demo
oc -n openshell delete pod toolbox
```

## Why a toolbox, and not `oc exec` into the sandbox pod

The sandbox is a pod too (named `default--demo`), so you could `oc exec` straight into it. **Don't.** The policy is enforced on processes that OpenShell starts. A shell started with `oc exec` is outside that. In a test, writing a file under `/sandbox` was **blocked** through `openshell` and **succeeded** through `oc exec` into the same pod, so the filesystem rules didn't apply. The toolbox keeps you on the governed path: `oc exec` into the toolbox, then `openshell` into the sandbox.

## What was tested

I drove this exact flow through a pseudo-terminal: `oc exec -it` into the toolbox, interactive pi, the prompt, `policy update` from a second `oc exec`, and the prompt again. The audit log showed the zen request `ALLOWED` before the update and `DENIED` after it. A person typing at a real terminal wasn't part of the test. Pi's wording differs from run to run, but the audit log is the proof.

## Notes

- Pi shows a one-time animated intro on its first launch. A fresh sandbox would show it every time, so `pi/pi-run.sh` marks it as already shown (`radiusIntroShown` in pi's settings). Without that, your first keystrokes go to the intro screen, not to pi.
- Other network rules (the model's host) are untouched by this, so pi can still talk to its model after the policy update.
