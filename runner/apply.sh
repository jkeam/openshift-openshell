#!/usr/bin/env bash
# Apply runner/job.yaml, runner/job-set-api-key.yaml or interactive/toolbox.yaml to a namespace
# other than "openshell", optionally overriding env vars in the container. Use this when OpenShell
# was installed by someone else (see runner/README.md). With no NAMESPACE and no overrides it is
# the same as `oc apply -f FILE`.
#   NAMESPACE=wksp-user5 runner/apply.sh runner/job.yaml PI_BASE_URL=https://host/v1 PI_MODEL=my-model
set -euo pipefail
FILE="${1:?usage: [NAMESPACE=ns] apply.sh FILE.yaml [ENV_VAR=value ...]}"; shift
NS="${NAMESPACE:-openshell}"
sed -e "s|^  namespace: openshell\$|  namespace: $NS|" \
    -e "s|:5000/openshell/|:5000/$NS/|g" \
    -e "s|openshell\\.openshell\\.svc|openshell.$NS.svc|g" "$FILE" \
  | { if [[ $# -gt 0 ]]; then oc set env --local -f - "$@" -o yaml; else cat; fi; } \
  | oc apply -f -
