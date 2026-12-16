# docs/

Documentation that doesn't belong to one specific component: definitions, general explanations, and guides. The READMEs in the other directories only describe their own files and link here.

## Files

| File | What it is |
| --- | --- |
| `GUIDE.md` | The simple, plain-language guide. Start here if you're new: what OpenShell is, a diagram of how the parts connect, the few commands you actually run, and a troubleshooting table. |
| `CONCEPTS.md` | Definitions and general explanations: the architecture diagram explained, what each term means, the two images, how the final policy is built, how the API key travels, and where the model settings live. |
| `openshell-system-architecture.svg` | NVIDIA's architecture diagram of how OpenShell works, shown in `CONCEPTS.md`. Unmodified, Apache-2.0 (the license header is in the file). |
| `POLICIES.md` | How a policy file works, section by section, using `pi/policy.yaml` as the example. Includes how to read the audit log, where a sandbox's active policy comes from, and links to the official policy docs. |
| `SHARED-CLUSTER.md` | Running the demo on a shared cluster (such as OpenShift AI) in one namespace: the scripts, the same steps by hand, finding the model URL, cleanup, what it changes, and a troubleshooting table. |
| `CLI.md` | The `openshell` command: everyday commands, how it reaches the gateway, and lessons learned. |
| `README.md` | This file. |

For details on a specific part, see the README in its directory: [`../pi/`](../pi/README.md) (the agent and its policy) [`../runner/`](../runner/README.md) (the in-cluster Jobs), and [`../shared-cluster/`](../shared-cluster/README.md) (scripts for a shared cluster).
