# Running the demo

Two ways to see the policy work. Both run entirely in the cluster.

## Before you start

You need these once (see the [README](README.md) for each step):

1. `oc login` to the cluster, and a gateway installed (README, step 1).
2. Your `.env` filled in (README, step 2).
3. The images built: `./demo.sh build`.
4. Your key stored: `./demo.sh key`. Run it again after any `./demo.sh clean`, because `clean` deletes the key Secret.

## The automated demo

```shell
./demo.sh run
```

It runs a policy test and an agent test, prints the audit log, and ends with `ALL TESTS PASSED`. Rerun it any time.

## The interactive demo

Open pi yourself, run a command that works, take away its permission, and watch the same command fail. You need two terminals. **Terminal 1** is where you talk to pi. **Terminal 2** changes the sandbox's rules while pi stays open.

### Terminal 1: open pi

```shell
./demo.sh interactive
```

This starts the toolbox pod, creates the `demo` sandbox, and opens pi. After a short wait, pi's interface appears.

Type this prompt exactly, including the last two sentences:

```plaintext
Run this command right now and tell me exactly what it prints: curl -s https://api.github.com/zen . Always run it again, even if you ran it before. Never reuse an earlier result.
```

What you should see: a `$ curl -s https://api.github.com/zen` line, then a quote from GitHub (different each time). That `$ curl` line proves pi really ran the command. If it answers without one, it answered from memory and nothing was tested. Tell it "Run the curl command again now."

### Terminal 2: take away the GitHub rule

Leave terminal 1 open, with pi still running. In a new terminal:

```shell
export NAMESPACE=openshell   # use the NAMESPACE from your .env (this terminal doesn't read .env)
oc -n $NAMESPACE exec toolbox -- openshell policy update demo --remove-rule allow_github_reads --wait
```

You should see `Policy version N loaded`. The sandbox keeps running and pi stays open.

### Terminal 1: same prompt again

Send the identical prompt. You should see the `$ curl` line again, but this time it fails: an error, or pi saying it can't reach `api.github.com`. Its wording varies and it may retry.

### Terminal 2: see why

```shell
oc -n $NAMESPACE exec toolbox -- openshell logs demo --since 5m --source sandbox | grep api.github.com
```

You'll see the first request as `ALLOWED ... [policy:allow_github_reads]` and the second as `DENIED ... api.github.com`.

### Resetting for the next run

Pick one.

**A. Put the rules back on the same sandbox** (pi keeps running; terminal 2):

```shell
oc -n $NAMESPACE exec toolbox -- openshell policy set demo --policy /opt/pi/policy.yaml --wait
oc -n $NAMESPACE exec toolbox -- /opt/pi/run.sh allow-model demo
```

The second command is needed because `policy set` replaces the whole policy, which also drops the model's rule on 0.0.x gateways. (On 0.1.x gateways it does nothing, but it's harmless.)

**B. Start a fresh sandbox.** This is the cleanest. Quit pi, then run:

```shell
./demo.sh interactive
```

It deletes the old `demo` sandbox and recreates both it and the toolbox, with the original policy.

**C. Remove the sandbox and toolbox, keep the key:**

```shell
oc -n $NAMESPACE exec toolbox -- openshell sandbox delete demo
oc -n $NAMESPACE delete pod toolbox
```

The key Secret stays, so the next `./demo.sh interactive` works right away.

**D. Tear everything down:**

```shell
./demo.sh clean       # deletes the sandbox, toolbox pod, Job and key Secret
./demo.sh key         # needed again before the next run
```

### Getting back into pi

If you quit pi, the sandbox keeps running. To reopen pi in it:

```shell
oc -n $NAMESPACE exec -it toolbox -- openshell sandbox exec --tty -n demo -- pi-run.sh
```

For why there's a toolbox pod and why the commands go through it, see the [guide](docs/GUIDE.md#try-it-by-hand).
