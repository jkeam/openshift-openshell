# The `openshell` command

Everyday commands, how the command reaches the gateway, and lessons learned. For what the terms mean, see [CONCEPTS.md](CONCEPTS.md).

## Everyday commands

These are the ones used while building this repo:

```bash
openshell status                               # is the gateway reachable?
openshell sandbox list
openshell sandbox exec NAME -- <cmd>           # run a command in a running sandbox
openshell sandbox exec --tty NAME -- <cmd>     # same, interactive (a terminal is needed)
openshell logs NAME --since 10m --source sandbox
openshell policy get NAME --base               # the policy you wrote (no provider rules)
openshell policy get NAME --full               # the effective policy, including provider rules
openshell policy lint FILE                     # validate a policy file offline
openshell policy update NAME --remove-rule RULE --wait   # change network rules on a running sandbox
openshell policy set NAME --policy FILE --wait           # replace the whole policy on a running sandbox
openshell policy list NAME                     # policy versions and which one is loaded
openshell provider list                        # names only, never the keys
openshell sandbox delete NAME
```

A sandbox ends when its main command ends. To keep one alive for `exec`, create it with a long command, such as `-- sleep 600`.

## Reaching the gateway

The `openshell` command talks to a **gateway**, never to OpenShift itself. Which one depends on where you run it:

| Where you run it | How it reaches the gateway |
| --- | --- |
| Inside the cluster (the Jobs) | `OPENSHELL_GATEWAY_ENDPOINT=http://openshell.openshell.svc.cluster.local:8080` |
| On your own machine | Through a tunnel, for example `oc -n openshell port-forward svc/openshell 8080:8080`, with the gateway registered locally |

`openshell gateway list` shows the registered gateways and which one is active. If your machine has more than one registered, check the active one before running commands, since the same command acts on whichever is selected.

## Lessons learned

- **Don't `oc exec` into a sandbox pod to run the agent.** Policy is enforced on processes OpenShell starts (`openshell sandbox exec` / `connect`). A shell from `oc exec` is outside that: a write to `/sandbox` was blocked through OpenShell and succeeded through `oc exec`. Use a toolbox pod; see [`../interactive/`](../interactive/README.md).
- **Older commands (0.0.x) differ in a few places.** `sandbox exec` takes the name as `-n NAME` (newer ones accept both), there is no `policy lint`, and the `profile` commands are under `provider` (`provider list-profiles`, `provider profile import`). The scripts here use forms that work on both, and skip the lint when it's missing.
- **Newer supervisors need `ip` in the sandbox image.** With a 0.0.x gateway, a sandbox whose image lacks `iproute2` dies at start with `trusted ip helper not found`, and `sandbox exec` never succeeds. `pi/Dockerfile` installs it. The audit log wording also differs between versions (`https://api.github.com/user` vs `http://api.github.com:443/user`), so the tests match loosely.
- **Older gateways (0.0.x) don't add the provider profile's model host to the sandbox policy**, so the proxy blocks the model (`Proxy response (403)`, and `endpoint ... is not allowed by any policy` in the audit log). `pi/allow-model.sh` checks `policy get --full` and, if the host is missing, adds it with `policy update --add-endpoint`; `pi/test-agent.sh` and `interactive/start-sandbox.sh` call it. `policy set` replaces the whole policy, so run it again after one.
- **The command and the gateway versions must match.** A newer command against an older gateway fails with protobuf decode errors on `sandbox create`.
- **Sandbox names are limited to 19 characters.** Longer names are rejected with `name exceeds maximum length`. The test scripts use a short random suffix.
- **The stock sandbox image has almost nothing in it** (only `sh`). Use an image with the tools the agent needs.
- **Pi writes to `$HOME/.pi`.** The sandbox home (`/sandbox`) is read-only, so `pi/pi-run.sh` points `HOME` at `/tmp`.
- **Filesystem policy changes need a new sandbox.** Add every directory the agent must read (for example `/opt`) to `read_only`.
- **`sandbox upload` uses SSH**, so the runner image includes an `ssh` client.
- **MaaS tokens are long JWTs and expire after a few hours.** Pasted into a macOS terminal prompt, a long token can be cut off at about 1,000 characters. `runner/set-api-key.sh` handles that and prints the length it received. A `401` from the model means the key expired.
- **Changing the model host needs two edits:** the URL pi uses and the host in the provider profile. See [CONCEPTS.md](CONCEPTS.md#where-the-model-settings-live).
- **Upgrading across some chart versions fails** with `updates to statefulset spec ... are forbidden`. The fix is a clean reinstall; see the root [README](../README.md#upgrading).
