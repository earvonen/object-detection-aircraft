#!/usr/bin/env bash
# Build and deploy the aircraft detection viewer (SPA + FastAPI BFF) into the demo project.
#
# Prerequisites:
#   - oc logged in; Namespace/object-detection-aircraft exists
#   - InferenceService aircraft-detector Ready (or at least predictor Service present)
#   - ConfigMap/aircraft-demo-env optional (envFrom); INFERENCE_ENDPOINT is overridden in-cluster
#
# Usage (from repo root or anywhere):
#   ./openshift/viewer/apply.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
NAMESPACE="${KSERVE_NAMESPACE:-object-detection-aircraft}"
SKIP_BUILD=0
for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=1 ;;
    -h|--help)
      sed -n '2,14p' "$0"
      exit 0
      ;;
  esac
done

if ! command -v oc >/dev/null 2>&1; then
  echo "error: oc not found" >&2
  exit 1
fi
if ! oc whoami >/dev/null 2>&1; then
  echo "error: not logged in to OpenShift (oc whoami failed)" >&2
  exit 1
fi
if ! oc get ns "${NAMESPACE}" >/dev/null 2>&1; then
  echo "error: Namespace/${NAMESPACE} not found — run ./deploy.sh first" >&2
  exit 1
fi

echo "Applying viewer ImageStream / BuildConfig / Deployment / Service / Route"
oc apply -n "${NAMESPACE}" -f "${SCRIPT_DIR}/imagestream.yaml"
oc apply -n "${NAMESPACE}" -f "${SCRIPT_DIR}/buildconfig.yaml"
oc apply -n "${NAMESPACE}" -f "${SCRIPT_DIR}/deployment.yaml"
oc apply -n "${NAMESPACE}" -f "${SCRIPT_DIR}/service.yaml"
oc apply -n "${NAMESPACE}" -f "${SCRIPT_DIR}/route.yaml"

if [[ "${SKIP_BUILD}" -eq 0 ]]; then
  STAGE="$(mktemp -d /tmp/aircraft-viewer-stage.XXXXXX)"
  cleanup() { rm -rf "${STAGE}"; }
  trap cleanup EXIT

  echo "Staging slim build context → ${STAGE}"
  mkdir -p "${STAGE}/viewer" "${STAGE}/src"
  cp "${ROOT}/viewer/Dockerfile" "${STAGE}/viewer/Dockerfile"
  cp "${ROOT}/viewer/__init__.py" "${STAGE}/viewer/__init__.py"
  cp -R "${ROOT}/viewer/backend" "${STAGE}/viewer/backend"
  cp -R "${ROOT}/viewer/data" "${STAGE}/viewer/data"
  mkdir -p "${STAGE}/viewer/frontend"
  # Avoid uploading node_modules / dist (macOS --from-archive + AppleDouble also fails).
  if command -v rsync >/dev/null 2>&1; then
    rsync -a --exclude node_modules --exclude dist --exclude .vite \
      "${ROOT}/viewer/frontend/" "${STAGE}/viewer/frontend/"
  else
    cp -R "${ROOT}/viewer/frontend/." "${STAGE}/viewer/frontend/"
    rm -rf "${STAGE}/viewer/frontend/node_modules" "${STAGE}/viewer/frontend/dist"
  fi
  cp "${ROOT}/src/infer_client.py" "${ROOT}/src/yolo_decode.py" "${ROOT}/src/__init__.py" "${STAGE}/src/"
  # Dockerfile copies images/data.yaml for class names. Do not stage the image dataset.
  mkdir -p "${STAGE}/images"
  cp "${ROOT}/images/data.yaml" "${STAGE}/images/data.yaml"
  find "${STAGE}" -name '._*' -delete 2>/dev/null || true

  echo "Starting BuildConfig/aircraft-viewer (binary dir)"
  oc start-build aircraft-viewer -n "${NAMESPACE}" --from-dir="${STAGE}" --follow --wait
else
  echo "Skipping build (--skip-build)"
fi

echo "Restarting Deployment/aircraft-viewer to pick up :latest"
oc rollout restart deployment/aircraft-viewer -n "${NAMESPACE}"
oc rollout status deployment/aircraft-viewer -n "${NAMESPACE}" --timeout=300s

HOST="$(oc get route aircraft-viewer -n "${NAMESPACE}" -o jsonpath='{.spec.host}' 2>/dev/null || true)"
if [[ -n "${HOST}" ]]; then
  echo
  echo "Viewer Route: https://${HOST}"
  echo "Health:       https://${HOST}/api/health"
  echo "Advance:      curl -sS -X POST https://${HOST}/api/advance"
else
  echo "warning: Route host not ready yet" >&2
fi
