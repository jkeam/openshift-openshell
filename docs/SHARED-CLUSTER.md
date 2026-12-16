# Running the demo on a shared cluster (OpenShift AI)

Use this guide when the cluster is not yours alone: it already runs the **Agent Sandbox operator** (OpenShift AI installs it), other people use it, and you want to run the demo in one namespace without disturbing anyone. The main path in the [root README](../README.md) assumes you own the cluster and runs `install-openshell.sh`, which changes cluster-wide components. Don't run that here.

Everything in this guide is done in **one namespace** you choose (the examples use `openshell-demo`), except one cluster-scoped role the chart creates. The scripts in [`../shared-cluster/`](../shared-cluster/README.md) do all of it; the manual steps are written out below so you can see and run each one yourself.

## Contents

1. [What you need](#what-you-need)
2. [Check the cluster](#check-the-cluster)
3. [The quick way (scripts)](#the-quick-way-scripts)
4. [The same thing by hand](#the-same-thing-by-hand)
5. [Finding your model's URL](#finding-your-models-url)
6. [Using a gateway someone else installed](#using-a-gateway-someone-else-installed)
7. [Cleaning up](#cleaning-up)
8. [What this changes on the cluster](#what-this-changes-on-the-cluster)
9. [Troubleshooting](#troubleshooting)
10. [Why this differs from the main path](#why-this-differs-from-the-main-path)

## What you need

- `oc`, `helm` (3.x) and `openssl` on your machine, and `oc login` to the cluster.
- Permission to create a namespace and a ClusterRole (the gateway chart creates one). A cluster admin has this.
- The Agent Sandbox operator already installed on the cluster, with its controller running.
- Network access from the cluster to `ghcr.io` (the gateway and sandbox images) and `github.com` (the CLI download during the image build).
- A model endpoint and its API key. Any OpenAI-compatible endpoint works. On OpenShift AI, see [Finding your model's URL](#finding-your-models-url).

## Check the cluster

All read-only:

```bash
oc get crd sandboxes.agents.x-k8s.io                 # must exist: the Agent Sandbox CRDs
oc get deploy -A | grep agent-sandbox-controller     # must be running
oc get clusterrole openshell-node-reader             # should say NotFound; if it exists, another gateway uses the name
helm list -A | grep openshell                        # existing gateways, if any
oc get ns | grep -i -E 'openshell|wksp'              # namespaces that look like someone else's OpenShell
```

If a gateway already exists and you only want to use it, skip to [Using a gateway someone else installed](#using-a-gateway-someone-else-installed).

## The quick way (scripts)

```bash
export NAMESPACE=openshell-demo                      # optional, this is the default
export PI_BASE_URL=https://<model host>/<path>/v1    # your model's OpenAI-compatible URL
export PI_MODEL=<model id>

shared-cluster/install.sh                            # the gateway, in $NAMESPACE
shared-cluster/demo.sh all --clipboard               # build both images, set the key, run the demo
                                                     # (--clipboard is macOS; without it you are prompted)
```

Expected end of the output:

```
Result: 7 passed, 0 failed       (policy test)
Result: 3 passed, 0 failed       (agent test)
ALL TESTS PASSED
```

Then, optionally, the hands-on version (see [`../interactive/README.md`](../interactive/README.md) for what to type):

```bash
shared-cluster/demo.sh interactive
```

And when you are done: `shared-cluster/cleanup.sh`. The steps of `demo.sh` can also be run one at a time: `build`, `key`, `run`, `interactive`.

## The same thing by hand

### 1. Install the gateway

```bash
export NS=openshell-demo
oc create namespace $NS

# The gateway signs sandbox tokens with an Ed25519 key. Create it once, before the gateway starts.
K=$(mktemp -d)
openssl genpkey -algorithm ed25519 -out $K/signing.pem
openssl pkey -in $K/signing.pem -pubout -out $K/public.pem
openssl pkey -pubin -in $K/public.pem -outform DER -out $K/public.der
openssl dgst -sha256 -binary $K/public.der | base64 | tr '+/' '-_' | tr -d '=\n' > $K/kid
oc -n $NS create secret generic openshell-jwt-keys \
  --from-file=signing.pem=$K/signing.pem --from-file=public.pem=$K/public.pem --from-file=kid=$K/kid
rm -rf $K

# The gateway. TLS and login are off: evaluation only.
helm upgrade --install openshell oci://ghcr.io/nvidia/openshell/helm-chart --version 0.0.116 -n $NS \
  --set fullnameOverride=openshell --set pkiInitJob.enabled=false \
  --set server.disableTls=true --set server.auth.allowUnauthenticatedUsers=true \
  --set podSecurityContext.fsGroup=null --set securityContext.runAsUser=null

# Let sandbox pods run (a RoleBinding in this namespace only)
oc -n $NS create rolebinding openshell-sandbox-privileged-scc \
  --clusterrole=system:openshift:scc:privileged --serviceaccount=$NS:openshell-sandbox

oc -n $NS rollout status statefulset/openshell
```

Why each piece is there is in [Why this differs from the main path](#why-this-differs-from-the-main-path).

### 2. Build the two images

Both are built inside the cluster, into `$NS`. The runner image's CLI must be **the same version as the gateway**, and 0.0.x releases of the CLI are published in a different GitHub repo:

```bash
export NAMESPACE=$NS
pi/build-image.sh
OPENSHELL_VERSION=0.0.116 OPENSHELL_REPO=NVIDIA/OpenShell runner/build-image.sh
```

Check the build log for `openshell 0.0.116`. (`oc start-build --build-arg` does not work for these binary builds, so the script edits the Dockerfile copy instead.)

### 3. Set the model key

The key goes into the gateway as a *provider*, never into a file. The provider's profile names the model host, which must be the same host as in `PI_BASE_URL`:

```bash
NAMESPACE=$NS MAAS_HOST=<model host> MAAS_PORT=443 runner/set-api-key.sh --clipboard
```

(`MAAS_PORT` is `443` for `https://` URLs, `80` for `http://`.)

### 4. Run the demo

```bash
runner/apply.sh runner/job.yaml PI_BASE_URL=https://<model host>/<path>/v1 PI_MODEL=<model id>
oc -n $NS logs -f job/openshell-demo
```

`runner/apply.sh` applies the YAML to the namespace in `$NAMESPACE`, with the environment variables you give it. To rerun, `oc -n $NS delete job openshell-demo` first.

### 5. Interactive

```bash
runner/apply.sh interactive/toolbox.yaml PI_BASE_URL=https://<model host>/<path>/v1 PI_MODEL=<model id>
oc -n $NS wait --for=condition=ready pod/toolbox
oc -n $NS exec -it toolbox -- /opt/pi/start-sandbox.sh
```

Then follow the walkthrough in [`../interactive/README.md`](../interactive/README.md), which uses `$NAMESPACE` (set it to `$NS`).

## Finding your model's URL

On OpenShift AI with Models as a Service (MaaS), list the model references:

```bash
oc get maasmodelref -A
```

The `ENDPOINT` column is the host. A model in namespace `external-models` named `qwen3-235b-a22b` is served at:

```
https://<endpoint host>/external-models/qwen3-235b-a22b/v1        # PI_BASE_URL
qwen3-235b-a22b                                                   # PI_MODEL
```

For any other OpenAI-compatible server, use its base URL (the part before `/chat/completions`). Test it from your machine first: `curl -s -H "Authorization: Bearer $KEY" $PI_BASE_URL/models`.

## Using a gateway someone else installed

If a gateway already runs in another namespace (for example a workshop's), you don't need to install one. Build the images in a namespace you can write to and point the runner at that gateway's Service:

```bash
export NAMESPACE=<your namespace>
shared-cluster/demo.sh build        # the CLI version must equal that gateway's version: GATEWAY_VERSION=<version> shared-cluster/demo.sh build
export OPENSHELL_GATEWAY_ENDPOINT=http://openshell.<gateway namespace>.svc.cluster.local:8080
shared-cluster/demo.sh key
shared-cluster/demo.sh run
```

Find the gateway's version with `oc -n <gateway namespace> get statefulset -o jsonpath='{..image}'` (the tag of the `gateway` image). Two more things to know:

- The sandboxes run in the **gateway's** namespace, and they pull the pi image from yours. Allow that: `oc policy add-role-to-group system:image-puller system:serviceaccounts:<gateway namespace> -n <your namespace>`.
- The `maas` provider is created inside that gateway and stays there. Remove it when you are done (`openshell provider delete maas` and `openshell provider profile delete maas`, from a toolbox pod), or you leave a credential in someone else's gateway.

## Cleaning up

```bash
shared-cluster/cleanup.sh            # asks you to type the namespace name
```

By hand:

```bash
helm uninstall openshell -n $NS
oc delete namespace $NS
oc get clusterrole openshell-node-reader     # should be NotFound now; helm uninstall removes it
```

Deleting the namespace deletes the gateway's saved state, the images, the Jobs, any sandboxes and the key stored in the gateway. It leaves the Agent Sandbox operator alone.

## What this changes on the cluster

| What | Where |
| --- | --- |
| Gateway (helm release `openshell`, StatefulSet, Service, a 1 GiB volume) | your namespace |
| JWT signing key Secret `openshell-jwt-keys` | your namespace |
| RoleBinding `openshell-sandbox-privileged-scc` | your namespace |
| Images, BuildConfigs, ImageStreams `pi-agent`, `openshell-runner` | your namespace |
| Jobs, the toolbox pod, sandbox pods and their volumes | your namespace |
| ClusterRole and ClusterRoleBinding `openshell-node-reader` | cluster-scoped (the chart creates them, they can't be turned off) |

It does not install or change CRDs, the Agent Sandbox controller, or anything in other namespaces.

## Troubleshooting

| What you see | Cause and fix |
| --- | --- |
| `failed to decode Protobuf message ... invalid wire type` | The runner's CLI version differs from the gateway's. Rebuild the runner image with `GATEWAY_VERSION` set to the gateway's version (check the build log for the `openshell X.Y.Z` line). `runner/run.sh` also checks and says so. |
| A sandbox stays in `Requesting compute`; the Agent Sandbox controller log says `unable to validate against any security context constraint` | The sandbox service account may not use the `privileged` SCC. Create the RoleBinding from step 1 (`install.sh` does). Check with `oc -n openshift-operators logs deploy/agent-sandbox-controller --since=10m \| grep <your namespace>`. |
| `Sandbox never became ready`, and the sandbox pod log says `trusted ip helper not found` | The sandbox image has no `ip` command. `pi/Dockerfile` installs `iproute2`; rebuild the pi image. |
| The agent says `Connection error: Proxy response (403)`; the audit log says `endpoint <model host>:443 is not allowed by any policy` | The policy doesn't allow the model host. Older gateways (0.0.x) don't add the provider's host themselves; the demo scripts add it. If you run `openshell sandbox create` yourself, run `openshell policy update <sandbox> --add-endpoint <host>:443:read-write:rest:enforce --binary /usr/local/bin/node --wait`. |
| The agent says `401` | The key is wrong or expired. `shared-cluster/demo.sh key` with a fresh one. |
| `Provider 'maas' not found` | The key step hasn't run in this gateway: `shared-cluster/demo.sh key`. |
| `ClusterRole openshell-node-reader already exists and belongs to another install` (from `install.sh`) | Another gateway on the cluster uses the same name. Two can't coexist with the defaults; use the existing gateway instead. |
| An image build fails with `curl: (22) ... error: 504` | GitHub was briefly unavailable. Run the build again. |
| The Job's pod can't pull `openshell-runner` | The build didn't finish. `oc -n $NS get builds`. |

## Why this differs from the main path

- **No Agent Sandbox install.** The operator is cluster-wide and shared; the main path's installer would replace it with a different version.
- **A different chart.** The main path installs `quay.io/ai-openshell/charts/openshell` 0.1.x. The OpenShift AI cluster this was tested on already ran gateways from NVIDIA's `ghcr.io/nvidia/openshell/helm-chart` 0.0.116, so this guide installs that chart: it is the version the demo was verified against, and it is what the CLI in the runner image is matched to.
- **A JWT signing key.** The 0.0.116 gateway signs sandbox tokens with a key it mounts from the Secret `openshell-jwt-keys`; without the Secret the gateway pod never starts.
- **The `privileged` SCC for sandboxes.** The main path's docs say it isn't needed, and it isn't on 0.1.x; with the 0.0.116 gateway the sandbox pods were refused without it.
- **A unique name.** The chart creates a cluster-scoped role named after the release, so two installs with the same name collide. `install.sh` checks before creating it.
- **Older CLI commands.** 0.0.x differs in a few commands (see [CLI.md](CLI.md)); the demo scripts handle both.
