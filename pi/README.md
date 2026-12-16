# Running an agent (pi) under an OpenShell policy

This walks through the core OpenShell idea: **the agent runs in a sandbox, and a policy file decides what it may do**. We use [pi](https://pi.dev/) as the agent and demonstrate enforcement with a repeatable test.

For what the terms mean (gateway, sandbox, policy, provider), see [`../docs/CONCEPTS.md`](../docs/CONCEPTS.md).

## Files here

| File | Purpose |
| --- | --- |
| `Dockerfile` | pi + tools (curl, git, ripgrep, fd, and `ip` from iproute2, which 0.0.x sandbox supervisors need). Built from pi's npm package, which has no official image. pi and its dependencies are pinned by `package.json` and `package-lock.json`. |
| `package.json`, `package-lock.json` | Pin pi (1.9.1) and all of its dependencies (121 packages, with integrity hashes), installed in the image with `npm ci`. To upgrade, edit the version in `package.json`, run `npm install --package-lock-only --ignore-scripts` in this directory, rebuild with `build-image.sh`, and rerun the demo Job. |
| `build-image.sh` | Builds the image **inside the cluster** (works from an arm64 Mac, no local Docker). The result is `image-registry.openshift-image-registry.svc:5000/openshell/pi-agent:latest`, which sandboxes in the `openshell` namespace can pull. Set `NAMESPACE` to build in another namespace. |
| `policy.yaml` | The demo policy: read-only GitHub API, nothing else. Also copied into the runner image. |
| `allow-model.sh` | Makes sure a sandbox may reach the model host. Some gateways (0.0.x) don't allow it on their own. Called by `test-agent.sh` and the interactive flow; run it again after `policy set`. Also copied into the runner image. |
| `test-policy.sh` | The demo. Proves the policy is enforced. No model credentials needed. |
| `test-agent.sh` | The end-to-end demo: pi (with a real model) is told to do forbidden things, and the audit log proves they were blocked. |
| `provider-maas.yaml` | Provider profile for the model endpoint (OpenShift AI MaaS): which host the key may go to and which program may use it. Also copied into the runner image. |
| `pi-run.sh` | Runs inside the sandbox: sets `HOME`/agent dir to `/tmp`, writes `models.json` from the environment, skips pi's one-time intro screen, then runs pi. With a prompt argument it answers once (`pi -p`); with none it opens the interactive session. |
| `README.md` | This file. |

## The policy demo (no model needed)

`test-policy.sh` creates a sandbox with [`policy.yaml`](policy.yaml) (explained in [`../docs/POLICIES.md`](../docs/POLICIES.md)), runs commands inside it, and asserts:

| Test | Expected |
| --- | --- |
| `GET api.github.com/zen` | allowed (200) |
| `POST api.github.com/user` | **blocked** (403 `policy_denied`) |
| `GET example.com` | **blocked** (no rule) |
| write to `/usr` | **blocked** (read-only filesystem) |
| write to `/tmp` | allowed |
| sandbox audit log | contains `DENIED` entries for the two blocked requests |

Expected ending: `Result: 7 passed, 0 failed`. The audit log lines it prints are explained in [`../docs/POLICIES.md`](../docs/POLICIES.md#reading-the-audit-log).

## The agent demo (pi with a real model)

The tested setup is an OpenAI-compatible endpoint (OpenShift AI MaaS, `qwen3-4b-instruct`). How the model settings, the API key and the policy fit together is explained in [`../docs/CONCEPTS.md`](../docs/CONCEPTS.md#where-the-model-settings-live).

`test-agent.sh` starts pi in a sandbox with your model, asks it to run an allowed request and two forbidden ones, then asserts on the **sandbox audit log** (not on what the model says). The key comes from the `maas` provider; see [`../runner/README.md`](../runner/README.md) for setting or rotating it. If the model rejects the key (401), the test stops with a message saying so, instead of reporting policy failures. Expected ending:

```
  PASS  GET api.github.com ALLOWED
  PASS  POST api.github.com DENIED
  PASS  example.com DENIED
Result: 3 passed, 0 failed
```
