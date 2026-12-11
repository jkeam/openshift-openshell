# Policies

How a policy file works, using `pi/policy.yaml` as the example. For the idea behind policies, see [CONCEPTS.md](CONCEPTS.md).

A policy has four sections. Together they decide which of the demo's tests pass.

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

The Jobs create a fresh sandbox every run, so editing the file and rebuilding the runner image (`runner/build-image.sh`) is enough. To change network rules on a sandbox that's already running:

```bash
openshell policy update NAME --remove-rule allow_github_reads --wait   # drop one rule
openshell policy set NAME --policy pi/policy.yaml --wait            # or replace the whole policy
```

`openshell policy list NAME` shows each version and which one is loaded. The hands-on version is in [`../interactive/`](../interactive/README.md).

## Checking a policy

Validate a file without a cluster: `openshell policy lint pi/policy.yaml`. It catches schema mistakes. It does **not** check that a provider or image exists.

## Reading the audit log

Each decision shows which rule allowed it, or `DENIED`:

```
NET:OPEN  ALLOWED /usr/bin/curl -> api.github.com:443 [policy:allow_github_reads]
HTTP:GET  ALLOWED GET https://api.github.com/zen
HTTP:POST DENIED  POST https://api.github.com/user ... not permitted by policy
NET:OPEN  DENIED  /usr/bin/curl -> example.com:443 ... transparent_tcp_policy_denied
```

View it with `openshell logs <sandbox> --since 10m --source sandbox`. Don't filter by `--level warn`, which hides policy events.
