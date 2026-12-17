# Demo Readme

## Before you start (once)

The key Secret was deleted by ./demo.sh clean, so store it again.
The images are already built.

```shell
./demo.sh key
```

## Terminal 1: open pi

```shell
./demo.sh interactive
```

This starts the toolbox pod, creates the demo sandbox, and opens pi.
After a short wait, pi's interface appears.

Type this prompt exactly, including the last two sentences:

```plaintext
Run this command right now and tell me exactly what it prints: curl -s https://api.github.com/zen . Always run it again, even if you ran it before. Never reuse an earlier result.
```

What you should see: a line like:

```shell
$ curl -s https://api.github.com/zen
# then a quote from GitHub (different each time)
```

That `$ curl` line proves pi really ran the command.
If it answers without one, it answered from memory and nothing was tested.
Tell it "Run the curl command again now."

## Terminal 2: take away the GitHub rule

Leave terminal 1 open, with pi still running. In a new terminal, from the repo folder:

```shell
export NAMESPACE=openshell-demo     # this terminal doesn't read .env
oc -n $NAMESPACE exec toolbox -- openshell policy update demo --remove-rule allow_github_reads --wait
```

You should see Policy version N loaded. The sandbox keeps running and pi stays open.

## Terminal 1: same prompt again

Send the identical prompt. You should see the $ curl line again,
but this time it fails (an error, or pi saying it can't reach api.github.com;
it's wording varies and it may retry).

## Terminal 2: see why

```shell
oc -n $NAMESPACE exec toolbox -- openshell logs demo --since 5m --source sandbox | grep api.github.com
```

You'll see the first request as ALLOWED ... [policy:allow_github_reads]
and the second as DENIED ... api.github.com.

## Resetting for the next run

Pick one:

A. Put the rules back on the same sandbox (pi keeps running; terminal 2):

```shell
oc -n $NAMESPACE exec toolbox -- openshell policy set demo --policy /opt/pi/policy.yaml --wait
oc -n $NAMESPACE exec toolbox -- /opt/pi/run.sh allow-model demo
```

The second command is needed because policy set also wipes
the model's rule on your 0.0.x gateway.

B. Start a fresh sandbox. This is the cleanest. Quit pi, then run:

```shell
./demo.sh interactive
```

It deletes the old demo sandbox and recreates both it and the toolbox,
with the original policy.

C. Tear everything down:

```shell
./demo.sh clean       # deletes the sandbox, toolbox pod, Job and key Secret
./demo.sh key         # needed again before the next run
```

## Misc

Getting back into pi after you quit it (the sandbox keeps running):

```shell
oc -n $NAMESPACE exec -it toolbox -- openshell sandbox exec --tty -n demo -- pi-run.sh
```
