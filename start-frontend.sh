#!/usr/bin/env bash
# Start the presenter API and React dev server in the foreground.
# Ctrl+C stops both.
#
# In a Dev Space the UI listens on 0.0.0.0:13131, which is the workspace
# preview route. On a laptop it listens on 127.0.0.1:5173.
# Vite proxies /api to the API on 127.0.0.1:8080.
#
#   ./start-frontend.sh
#
# Overrides: API_PORT, UI_HOST, UI_PORT, VENV, INFERENCE_ENDPOINT.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

API_PORT="${API_PORT:-8080}"
in_devspace=0
if [[ -n "${DEVWORKSPACE_ID:-}" || -n "${CHE_DASHBOARD_URL:-}" ]]; then
  in_devspace=1
fi

if [[ "$in_devspace" -eq 1 ]]; then
  UI_HOST="${UI_HOST:-0.0.0.0}"
  UI_PORT="${UI_PORT:-13131}"
  VENV="${VENV:-${HOME}/.venv-viewer}"
else
  UI_HOST="${UI_HOST:-127.0.0.1}"
  UI_PORT="${UI_PORT:-5173}"
  VENV="${VENV:-${ROOT}/.venv}"
fi

pick_python() {
  local cmd
  for cmd in python3.12 python3.11 python3; do
    if command -v "$cmd" >/dev/null 2>&1; then
      command -v "$cmd"
      return 0
    fi
  done
  echo "error: python3 not found" >&2
  return 1
}

if [[ ! -x "${VENV}/bin/uvicorn" ]]; then
  py="$(pick_python)"
  echo "Creating ${VENV}"
  "$py" -m venv "$VENV"
  "${VENV}/bin/pip" install -r "${ROOT}/viewer/backend/requirements.txt"
fi

if [[ ! -x "${ROOT}/viewer/frontend/node_modules/.bin/vite" ]]; then
  echo "Installing frontend packages"
  npm install --no-audit --no-fund --prefix "${ROOT}/viewer/frontend"
fi

# Inside a Dev Space the API's default is the in-cluster predictor.
# On a laptop, reuse the endpoint discover-demo-env.sh wrote, when present.
if [[ "$in_devspace" -eq 1 ]]; then
  if [[ -z "${INFERENCE_ENDPOINT:-}" ]]; then
    export INFERENCE_ENDPOINT="http://aircraft-detector-predictor.object-detection-aircraft.svc.cluster.local"
  fi
elif [[ -z "${INFERENCE_ENDPOINT:-}" && -f "${ROOT}/.deploy/env.cluster.sh" ]]; then
  INFERENCE_ENDPOINT="$(
    awk -F= '/^export INFERENCE_ENDPOINT=/{gsub(/"/, "", $2); print $2; exit}' \
      "${ROOT}/.deploy/env.cluster.sh"
  )"
  export INFERENCE_ENDPOINT
fi

preview_config=""
public_host=""
if [[ "$in_devspace" -eq 1 ]]; then
  if [[ -n "${CHE_DASHBOARD_URL:-}" && -n "${DEVWORKSPACE_NAMESPACE:-}" && -n "${DEVWORKSPACE_NAME:-}" ]]; then
    che_host="${CHE_DASHBOARD_URL#*://}"
    che_host="${che_host%%/*}"
    apps_host="${che_host#*.}"
    ns_prefix="${DEVWORKSPACE_NAMESPACE%-devspaces}"
    public_host="${ns_prefix}-${DEVWORKSPACE_NAME}-code-redirect-1.${apps_host}"
  fi
  preview_config="${ROOT}/viewer/frontend/.vite.preview.config.ts"
  cat >"$preview_config" <<EOF
import { defineConfig, mergeConfig } from 'vite'
import base from './vite.config.ts'

const publicHost = process.env.VIEWER_PUBLIC_HOST || ''

export default mergeConfig(base, defineConfig({
  server: {
    host: '${UI_HOST}',
    port: ${UI_PORT},
    strictPort: true,
    allowedHosts: true,
    ...(publicHost
      ? {
          ws: {
            protocol: 'wss',
            host: publicHost,
            clientPort: 443,
          },
        }
      : {}),
  },
}))
EOF
fi

set -m
api_pid=""
ui_pid=""
cleanup() {
  trap - EXIT INT TERM
  if [[ -n "${ui_pid}" ]]; then
    kill -- "-${ui_pid}" 2>/dev/null || kill "${ui_pid}" 2>/dev/null || true
  fi
  if [[ -n "${api_pid}" ]]; then
    kill -- "-${api_pid}" 2>/dev/null || kill "${api_pid}" 2>/dev/null || true
  fi
  if [[ -n "${preview_config}" ]]; then
    rm -f "${preview_config}"
  fi
}
trap cleanup EXIT INT TERM

echo "API   http://127.0.0.1:${API_PORT}"
if [[ -n "${public_host}" ]]; then
  echo "UI    https://${public_host}/"
else
  echo "UI    http://${UI_HOST}:${UI_PORT}/"
fi
if [[ -n "${INFERENCE_ENDPOINT:-}" ]]; then
  echo "Infer ${INFERENCE_ENDPOINT}"
fi

(
  cd "$ROOT"
  exec "${VENV}/bin/uvicorn" viewer.backend.app:app --host 127.0.0.1 --port "${API_PORT}"
) &
api_pid=$!

(
  cd "${ROOT}/viewer/frontend"
  if [[ -n "${preview_config}" ]]; then
    export VIEWER_PUBLIC_HOST="${public_host}"
    exec npm run dev -- --config .vite.preview.config.ts --host "${UI_HOST}" --port "${UI_PORT}" --strictPort
  else
    exec npm run dev -- --host "${UI_HOST}" --port "${UI_PORT}" --strictPort
  fi
) &
ui_pid=$!

while kill -0 "$api_pid" 2>/dev/null && kill -0 "$ui_pid" 2>/dev/null; do
  sleep 1
done
