#!/usr/bin/env bash
# Render and oc-apply openshift/inferenceservice-aircraft-detector.yaml
#
# Prefer ./openshift/ensure-baseline-isvc.sh for the demo: it seeds
# object-detection/aircraft-detector/baseline and applies this script so canary
# can later roll a *different* path (new Knative revision + second pod).
#
# STORAGE_PATH is the Connection-relative OVMS model-repo prefix (parent of 1/).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="${SCRIPT_DIR}/inferenceservice-aircraft-detector.yaml"

export NAMESPACE="${NAMESPACE:-object-detection-aircraft}"
export STORAGE_KEY="${STORAGE_KEY:-aws-connection-aircraft-models}"
export STORAGE_PATH="${STORAGE_PATH:-object-detection/aircraft-detector/baseline}"

if [[ "${STORAGE_PATH}" == *REPLACE_ME* ]]; then
  echo "error: set STORAGE_PATH to an OVMS model-repo prefix" >&2
  echo "  prefer: ./openshift/ensure-baseline-isvc.sh" >&2
  echo "  or: STORAGE_PATH=object-detection/aircraft-detector/baseline $0" >&2
  exit 1
fi

if ! command -v oc >/dev/null 2>&1; then
  echo "error: oc not found" >&2
  exit 1
fi

TMP="$(mktemp)"
trap 'rm -f "${TMP}"' EXIT

sed \
  -e "s|__NAMESPACE__|${NAMESPACE}|g" \
  -e "s|__STORAGE_KEY__|${STORAGE_KEY}|g" \
  -e "s|__STORAGE_PATH__|${STORAGE_PATH}|g" \
  "${MANIFEST}" >"${TMP}"

# ServingRuntime (OVMS) must exist in the project for ONNX.
if [[ -f "${SCRIPT_DIR}/servingruntime-ovms.yaml" ]]; then
  echo "Applying ServingRuntime kserve-ovms"
  sed "s|namespace: object-detection-aircraft|namespace: ${NAMESPACE}|g" \
    "${SCRIPT_DIR}/servingruntime-ovms.yaml" | oc apply -f -
fi

if ! oc get knativeserving knative-serving -n knative-serving >/dev/null 2>&1; then
  echo "warning: KnativeServing not found — Serverless ISVCs will fail." >&2
  echo "  Apply openshift/knative-serving.yaml (cluster-admin) first." >&2
fi

echo "Applying InferenceService aircraft-detector in ${NAMESPACE}"
echo "  storage.key=${STORAGE_KEY}"
echo "  storage.path=${STORAGE_PATH}"
oc apply -f "${TMP}"
oc get inferenceservice aircraft-detector -n "${NAMESPACE}"
