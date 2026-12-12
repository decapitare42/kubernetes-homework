#!/usr/bin/env bash
# Deploy or upgrade the complete homework application with Helm.
#
#   ./deploy.sh                                        # install / upgrade with values.yaml
#   ./deploy.sh -f helm/webapp/values-high-load.yaml   # extra args are passed to helm
#   ./deploy.sh --set python.image.tag=2.0
#
# Upgrades use --reset-values: values.yaml (+ any -f/--set given now) is the single
# source of truth; values passed to an earlier run are NOT carried over.
#
# Environment overrides: NAMESPACE, RELEASE
set -euo pipefail

RELEASE="${RELEASE:-webapp}"
NAMESPACE="${NAMESPACE:-dwp2kz}"          # your Neptun code, lowercase
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHART_DIR="${SCRIPT_DIR}/helm/webapp"

# 1. Check that Helm (and kubectl) are installed
if ! command -v helm >/dev/null 2>&1; then
  echo "ERROR: helm is not installed. See https://helm.sh/docs/intro/install/" >&2
  exit 1
fi
if ! command -v kubectl >/dev/null 2>&1; then
  echo "WARNING: kubectl not found - continuing, but you will need it for the experiments." >&2
fi
echo "Using $(helm version --short)"

# Fail early if the chart is broken
helm lint "${CHART_DIR}" "$@" >/dev/null || { helm lint "${CHART_DIR}" "$@"; exit 1; }

# Shared cluster: make sure our NodePort is not used by someone else's Service
if command -v kubectl >/dev/null 2>&1; then
  NODEPORT="$(helm template "${RELEASE}" "${CHART_DIR}" --namespace "${NAMESPACE}" "$@" \
              | grep -E '^\s+nodePort:' | head -1 | grep -oE '[0-9]+' || true)"
  if [[ -n "${NODEPORT}" ]]; then
    OWNER="$(kubectl get svc -A -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.spec.ports[*].nodePort}{"\n"}{end}' 2>/dev/null \
             | awk -v p="${NODEPORT}" -v ns="${NAMESPACE}" '$1 != ns { for (i = 2; i <= NF; i++) if ($i == p) print $1 }' | head -1)"
    if [[ -n "${OWNER}" ]]; then
      echo "ERROR: NodePort ${NODEPORT} is already used in namespace '${OWNER}'." >&2
      echo "       Pick a free port and set nginx.service.nodePort in helm/webapp/values.yaml." >&2
      exit 1
    fi
    echo "NodePort ${NODEPORT} is free (or already ours)"
  fi
fi

# 2./3. Install if the release does not exist, otherwise upgrade it
if helm status "${RELEASE}" --namespace "${NAMESPACE}" >/dev/null 2>&1; then
  echo "Release '${RELEASE}' exists in namespace '${NAMESPACE}' -> upgrading"
  helm upgrade --reset-values "${RELEASE}" "${CHART_DIR}" \
    --namespace "${NAMESPACE}" \
    --wait --timeout 5m "$@"
else
  echo "Release '${RELEASE}' not found in namespace '${NAMESPACE}' -> installing"
  helm install "${RELEASE}" "${CHART_DIR}" \
    --namespace "${NAMESPACE}" \
    --create-namespace \
    --wait --timeout 5m "$@"
fi

# 5. Show the status of the release
echo
helm status "${RELEASE}" --namespace "${NAMESPACE}"
echo
helm list --namespace "${NAMESPACE}"
if command -v kubectl >/dev/null 2>&1; then
  echo
  kubectl get all,hpa,configmap --namespace "${NAMESPACE}"
fi
