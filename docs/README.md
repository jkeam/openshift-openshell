# docs/

Documentation that doesn't belong to one specific component: definitions, general explanations, and guides. The READMEs in the other directories only describe their own files and link here.

## Files

| File | What it is |
| --- | --- |
| `GUIDE.md` | The simple, plain-language guide. Start here if you're new: what OpenShell is, a diagram of how the parts connect, the few commands you actually run, and a troubleshooting table. |
| `CONCEPTS.md` | Definitions and general explanations: what each term means, the two images, how the final policy is built, how the API key travels, and where the model settings live. |
| `POLICIES.md` | How a policy file works, section by section, using `pi/policy.yaml` as the example. Includes how to read the audit log. |
| `CLI.md` | The `openshell` command: everyday commands, how it reaches the gateway, and lessons learned. |
| `README.md` | This file. |

For details on a specific part, see the README in its directory: [`../pi/`](../pi/README.md) (the agent and its policy) and [`../runner/`](../runner/README.md) (the in-cluster Jobs).
