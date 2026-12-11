# Running an agent (pi) under an OpenShell policy

This walks through the core OpenShell idea: **the agent runs in a sandbox, and a policy file decides what it may do**. We use [pi](https://pi.dev/) as the agent and demonstrate enforcement with a repeatable test.

## The mental model

| Concept | What it is |
| --- | --- |
| **Gateway** | The control plane you installed (`openshell` namespace). The CLI talks to it. |
| **Sandbox** | A pod that runs your agent. Each sandbox gets its own policy. |
| **Policy** | YAML: filesystem access, plus `network_policies` saying which *binary* may reach which *host/method/path*. |
| **Provider** | A stored credential (e.g. a model API key). The sandbox only sees a placeholder; OpenShell injects the real key into allowed requests to the allowed host. |
| **Provider profile** | Describes a provider type: its env var, the host it may reach, and the binaries allowed to use it. |

Key rules:

- **Network is deny-by-default.** No rule means blocked.
- **Network rules hot-reload** (`openshell policy set/update`). **Filesystem rules are fixed at sandbox creation.**
- Rules match the **binary**, **host:port** and, for `protocol: rest`, the **HTTP method and path**.

## Files here

| File | Purpose |
| --- | --- |
| `Dockerfile` | pi + tools (curl, git, ripgrep, fd). Built from pi's npm package, which has no official image. |
| `build-image.sh` | Builds the image **inside the cluster** (works from an arm64 Mac, no local Docker). |
| `policy.yaml` | The demo policy: read-only GitHub API, nothing else. |
| `test-policy.sh` | The demo. Proves the policy is enforced. No model credentials needed. |
| `test-agent.sh` | The end-to-end demo: pi (with a real model) is told to do forbidden things, and the audit log proves they were blocked. |
| `provider-maas.yaml` | Provider profile for the model endpoint (OpenShift AI MaaS). |
| `models.json` | Fallback pi model config baked into the image. Normally `pi-run.sh` writes it from `PI_BASE_URL` and `PI_MODEL`. |
| `pi-run.sh` | Runs inside the sandbox: sets `HOME`/agent dir to `/tmp`, writes `models.json` from the environment, then runs `pi -p`. |
| `provider-openrouter.yaml` | Alternative profile template (from the upstream tutorial, untested here). |

## Step 1: Build the image

```bash
pi/build-image.sh
```

The image lands in the cluster's internal registry at `image-registry.openshift-image-registry.svc:5000/openshell/pi-agent:latest`. Sandbox pods in the `openshell` namespace can pull it with no extra setup.

## Step 2: Read the policy

`policy.yaml` in short:

```yaml
filesystem_policy:            # fixed at creation
  read_only:  [/usr, /lib, /bin, /etc, ...]
  read_write: [/tmp, /dev/null, /workspace]

network_policies:             # hot-reloadable; anything not listed is denied
  github_readonly:
    endpoints:
      - host: api.github.com
        port: 443
        protocol: rest        # inspect HTTP requests, not just connections
        enforcement: enforce  # block (the default, 'audit', only logs)
        access: read-only     # GET/HEAD/OPTIONS only
    binaries:
      - path: /usr/bin/curl
      - path: /usr/local/bin/node
```

Check a policy file without a cluster: `openshell policy lint pi/policy.yaml`.

For finer control than `access:`, use explicit `rules` and `deny_rules` (deny wins):

```yaml
        rules:
          - allow: { method: GET, path: /repos/** }
        deny_rules:
          - { method: DELETE, path: /** }
```

## Step 3: Run the policy demo (no model needed)

```bash
pi/test-policy.sh
```

This script needs the `openshell` CLI and a reachable gateway. The in-cluster Job in the top-level README runs it for you.

It creates a sandbox with the policy, runs commands inside it, and asserts:

| Test | Expected |
| --- | --- |
| `GET api.github.com/zen` | allowed (200) |
| `POST api.github.com/user` | **blocked** (403 `policy_denied`) |
| `GET example.com` | **blocked** (no rule) |
| write to `/usr` | **blocked** (read-only filesystem) |
| write to `/tmp` | allowed |
| sandbox audit log | contains `DENIED` entries for the two blocked requests |

Expected ending: `Result: 7 passed, 0 failed`. A sample of the audit log it prints:

```
NET:OPEN  ALLOWED /usr/bin/curl -> api.github.com:443 [policy:github_readonly]
HTTP:GET  ALLOWED GET https://api.github.com/zen
HTTP:POST DENIED  POST https://api.github.com/user ... not permitted by policy
NET:OPEN  DENIED  /usr/bin/curl -> example.com:443 ... transparent_tcp_policy_denied
```

## Step 4: Run pi with a real model

This is the setup that was tested here: an OpenAI-compatible endpoint (OpenShift AI MaaS, `qwen3-4b-instruct`). To use another endpoint, set `PI_BASE_URL` and `PI_MODEL` (in `runner/job.yaml`, or as environment variables for `test-agent.sh`) and change the host in `provider-maas.yaml` to match. A mismatch is blocked by the policy, which is the intended behavior.

How the pieces fit:

- `provider-maas.yaml` declares the model host and the env var (`MAAS_API_KEY`). OpenShell only injects the key into requests to that host, from the `node` binary.
- The base URL and model id are passed into the sandbox as environment variables (`PI_BASE_URL`, `PI_MODEL`) with `openshell sandbox create --env`. `pi-run.sh` writes pi's `models.json` from them at start, because pi does not expand `$VARS` in those fields (only in `apiKey`). `models.json` in the image is just a fallback.
- Inside the sandbox pi sees only a placeholder (`openshell:resolve...`) for the key, never the real token.

Store your key in the gateway (it also registers the provider profile the first time):

```bash
runner/set-api-key.sh --clipboard
```

MaaS tokens are short-lived. If the model calls fail with `401`, run the same command again with a fresh token.

Then run the end-to-end demo, where the agent is told to attempt forbidden actions:

```bash
pi/test-agent.sh
```

It starts pi in a sandbox, asks it to run an allowed request and two forbidden ones, then asserts on the **sandbox audit log** (not on what the model says). Expected ending:

```
  PASS  GET api.github.com ALLOWED
  PASS  POST api.github.com DENIED
  PASS  example.com DENIED
Result: 3 passed, 0 failed
```

For an interactive session instead:

```bash
openshell sandbox create --name pi --provider maas --policy pi/policy.yaml \
  --from image-registry.openshift-image-registry.svc:5000/openshell/pi-agent:latest -- sleep 3600
openshell sandbox upload pi pi/pi-run.sh /tmp/
openshell sandbox connect pi       # then: bash /tmp/pi-run.sh "your prompt"
openshell logs pi --tail --source sandbox   # in another terminal
```

`pi-run.sh` exists because pi writes under `$HOME`, which is read-only in the sandbox. It points `HOME` and `PI_CODING_AGENT_DIR` at `/tmp` and writes `models.json` from `PI_BASE_URL` and `PI_MODEL` (falling back to the copy in the image).

## Day-to-day commands

```bash
openshell sandbox list
openshell sandbox exec NAME -- <cmd>           # run a command in a running sandbox
openshell sandbox connect NAME                 # interactive shell
openshell logs NAME --since 10m --source sandbox
openshell policy get NAME --full               # effective policy
openshell policy get NAME --base > p.yaml      # edit it, then:
openshell policy set NAME --policy p.yaml --wait   # hot-reload network rules
openshell sandbox delete NAME
```

A sandbox ends when its main command exits (use `-- sleep 600` to keep one alive for `exec`). From your own machine, the CLI must be able to reach the gateway (for example through `oc -n openshell port-forward svc/openshell 8080:8080`). Inside the cluster it uses the Service address, `http://openshell.openshell.svc.cluster.local:8080`.

## Gotchas learned the hard way

- **CLI and gateway versions must match** (see the top-level README).
- The stock sandbox image only has `sh`. Use an image with the tools your agent needs.
- A rule lists **binaries by real path**. A script is matched by its interpreter (`node`, `python3`), not the script.
- Pi writes to `$HOME/.pi`; the sandbox's `/sandbox` home is read-only, so use `pi-run.sh`. Filesystem policy changes need a recreated sandbox. Add every directory the agent must *read* (e.g. `/opt`) to `read_only`.
- Run `policy lint` offline first; it catches schema mistakes but not whether a provider or image exists.
