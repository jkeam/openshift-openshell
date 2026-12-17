# Policies

How a policy file works, using `pi/policy.yaml` as the example. For the idea behind policies, see [GUIDE.md](GUIDE.md).

A policy file has `version` plus up to five sections (see [Everything a policy can control](#everything-a-policy-can-control)). The demo policy uses `version` and three of the sections, and together they decide which of the demo's tests pass.

## 1. `version`

```yaml
version: 1
```

The schema version. Required, and it must be `1`.

## 2. `filesystem_policy`

```yaml
filesystem_policy:
  include_workdir: false
  read_only:  [/usr, /lib, /bin, /etc, /opt, /proc, /dev/urandom, /var/log]
  read_write: [/tmp, /dev/null, /workspace]
```

- `read_only`: the agent can read these folders but not change them. They hold the programs and system files it needs.
- `read_write`: the agent can change these. `/tmp` is scratch space, and `/workspace` is for its work.
- **Anything not listed is inaccessible.** For example, pi first crashed because `/sandbox` isn't on the list.
- `include_workdir: false` means the starting directory isn't added to the lists automatically.

Effect in the demo: `touch /usr/should-fail` is blocked, `touch /tmp/ok` is allowed.

## 3. `landlock`

```yaml
landlock:
  compatibility: best_effort
```

Landlock is the Linux feature that enforces the filesystem rules. With `best_effort`, if the node can't apply them, the sandbox **still starts, but without the filesystem rules**. `hard_requirement` refuses to start instead. We saw the rules enforced on this cluster, so `best_effort` is fine for the demo. If you depend on the filesystem rules, use `hard_requirement`.

## 4. `network_policies`

```yaml
network_policies:
  allow_github_reads:
    endpoints:
      - host: api.github.com
        port: 443
        protocol: rest
        enforcement: enforce
        access: read-only
    binaries:
      - path: /usr/bin/curl
      - path: /usr/local/bin/node
```

`allow_github_reads` is a name you choose. Name a rule for what it **allows**: a name like `github_readonly` sounds like a restriction, which makes `--remove-rule github_readonly` read as "lift the restriction" when it actually removes access. A rule reads like a sentence: **these programs may connect to this host, on these terms.**

| Field | Meaning |
| --- | --- |
| `host`, `port` | The destination. |
| `protocol: rest` | Inspect the HTTP requests, not just the connection, so the rule can tell GET from POST. |
| `access: read-only` | Only reading requests: GET, HEAD, OPTIONS. This is why the POST test gets a 403. |
| `enforcement: enforce` | Block violations. The default, `audit`, only logs them and lets them through. |
| `binaries` | Only these programs may use the rule. Use real paths, not symlinks. For a script, list its interpreter (`node`, `python3`), not the script. |

**No rule means no access.** `example.com` is blocked in the demo because nothing allows it.

Note the scope of this demo rule: it lets `node` (pi itself) make read requests to anything under `api.github.com`, so it could still pass data out inside a URL. Narrow `host`, `path` and `binaries` for anything real.

### Finer control (from the schema reference; not exercised here)

Instead of `access:`, you can list explicit `rules` and `deny_rules`. Deny rules win:

```yaml
        rules:
          - allow: { method: GET, path: /repos/** }
        deny_rules:
          - { method: DELETE, path: /** }
```

## What can change and when

| Part | Can change on a running sandbox? |
| --- | --- |
| Network rules | Yes. Tested: `policy update --remove-rule` and `policy set` both took effect on a running sandbox at once |
| Filesystem and Landlock rules | No, create a new sandbox |

The Jobs create a fresh sandbox every run, so editing the file and rebuilding the runner image (`./demo.sh build`) is enough. To change network rules on a sandbox that's already running:

```bash
openshell policy update NAME --remove-rule allow_github_reads --wait   # drop one rule
openshell policy set NAME --policy pi/policy.yaml --wait            # or replace the whole policy
```

`openshell policy list NAME` shows each version and which one is loaded. The hands-on version is in [GUIDE.md](GUIDE.md#try-it-by-hand).

## Checking a policy

Validate a file without a cluster: `openshell policy lint pi/policy.yaml` (0.1.x CLIs; 0.0.x has no `lint`). It catches schema mistakes. It does **not** check that a provider or image exists.

## Reading the audit log

Each decision shows which rule allowed it, or `DENIED`:

```
NET:OPEN  ALLOWED /usr/bin/curl -> api.github.com:443 [policy:allow_github_reads]
HTTP:GET  ALLOWED GET https://api.github.com/zen
HTTP:POST DENIED  POST https://api.github.com/user ... not permitted by policy
NET:OPEN  DENIED  /usr/bin/curl -> example.com:443 ... transparent_tcp_policy_denied
```

View it with `openshell logs <sandbox> --since 10m --source sandbox`. Don't filter by `--level warn`, which hides policy events.

## Everything a policy can control

From the official docs (OpenShell v0.1.12), [Sandbox Policies overview](https://docs.nvidia.com/openshell/how-it-works/policies/overview). A policy is YAML that controls what a sandbox can access. OpenShell denies anything the policy doesn't allow.

| Section | Controls | Enforced by | Takes effect | Used in `pi/policy.yaml` |
| --- | --- | --- | --- | --- |
| `filesystem_policy` | Paths processes can read, or read and write | Landlock, a Linux kernel feature | At sandbox startup | Yes |
| `landlock` | Whether the sandbox still starts, without your filesystem rules, if they can't be applied | The sandbox runtime | At sandbox startup | Yes |
| `process` | The user and group processes run as | Docker or Podman, when they create the sandbox | At sandbox creation | No |
| `network_policies` | Which destinations each program can reach, and which requests it can send | The sandbox's network proxy | While the sandbox runs | Yes |
| `network_middlewares` | Extra inspection, changes or blocking of traffic that network rules already allow | The sandbox's network proxy | While the sandbox runs | No |

Filesystem, Landlock and process settings are fixed once the sandbox starts. Network rules and middleware can change while it runs. Network rules are most of a typical policy: every outbound connection is denied unless a rule allows it.

## Where the active policy comes from

Every sandbox runs under a policy, even if you don't give it one. When several are available, OpenShell uses the first that applies:

1. **A global policy**, which a gateway administrator applies to every sandbox.
2. **The sandbox's saved policy.** At creation, `--policy` takes precedence over the `OPENSHELL_SANDBOX_POLICY` environment variable. Later policy changes update the saved policy. (This is how our sandboxes get `pi/policy.yaml`.)
3. **A policy included in the sandbox image.** If it's invalid, the workload won't start, and OpenShell does not fall back to the default.
4. **OpenShell's restrictive default policy**, which allows no outbound network access.

### Base and effective policy

- The policy chosen above is the **base** policy.
- **Attached providers add network rules** to it on 0.1.x gateways. For us that's the `_provider_maas` rule. 0.0.x gateways don't (see [GUIDE.md](GUIDE.md#key-rules)), so there `runner/run.sh` adds the model host with `policy update`, as the rule `model`.
- The **effective** policy is the base plus those provider rules. It's what the sandbox actually enforces.

When you edit a policy, start from the base so you don't copy provider-owned rules into your file. To see them:

```bash
openshell policy get NAME --base      # the policy you wrote
openshell policy get NAME --full      # the effective policy, including provider rules
openshell policy get NAME --rev 1 --base   # an earlier version
```

(All three were run here.)

### Global policy

A gateway administrator can apply one policy to every sandbox. It **replaces** each sandbox's own policy instead of limiting it. While it's active, OpenShell blocks sandbox policy changes and proposal approvals, and **suppresses provider-contributed network rules**. For this repo that would cut pi off from its model, since the model host's rule comes from the provider. Deleting the global policy restores normal behavior. We don't use one and haven't tried it.

## Official docs for more

All under `https://docs.nvidia.com/openshell/`:

| Page | What's there |
| --- | --- |
| [`how-it-works/policies/overview`](https://docs.nvidia.com/openshell/how-it-works/policies/overview) | The page summarized above |
| [`how-it-works/policies/schema`](https://docs.nvidia.com/openshell/how-it-works/policies/schema) | Every field, default and validation rule |
| [`how-it-works/policies/network-rules`](https://docs.nvidia.com/openshell/how-it-works/policies/network-rules) | How network rules are evaluated, with examples |
| [`how-it-works/policies/manage-policies`](https://docs.nvidia.com/openshell/how-it-works/policies/manage-policies) | Create, update, verify and roll back policies; apply a global policy |
| [`how-it-works/policies/default-policy`](https://docs.nvidia.com/openshell/how-it-works/policies/default-policy) | The default policy |
| [`how-it-works/policies/prover`](https://docs.nvidia.com/openshell/how-it-works/policies/prover) | Checks that a policy grants no more access than a boundary you define |
| [`how-it-works/policies/advisor`](https://docs.nvidia.com/openshell/how-it-works/policies/advisor) | Lets an agent propose narrow network rules for you to review |
| [`extensibility/supervisor-middleware`](https://docs.nvidia.com/openshell/extensibility/supervisor-middleware) | How `network_middlewares` process traffic |
| [`tutorials/first-network-policy`](https://docs.nvidia.com/openshell/latest/tutorials/first-network-policy) | Tutorial: write a first network policy in a running sandbox |

Append `.md` to any of these URLs to get the page as plain Markdown. The ones I haven't read myself (everything except the overview and, earlier, the schema and manage-policies pages) are listed only as pointers.
