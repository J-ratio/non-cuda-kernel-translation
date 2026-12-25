#!/usr/bin/env bash
# Local lifecycle manager for your RunPod non-CUDA kernel translation pod (RunPod REST API v2)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${SCRIPT_DIR}/.env"
STATE_FILE="${SCRIPT_DIR}/.active-pod"

[ -f "${ENV_FILE}" ] || { echo "Missing ${ENV_FILE}. Copy .env.example to .env and fill in your IDs."; exit 1; }
# shellcheck source=/dev/null
source "${ENV_FILE}"

API="https://api.runpod.io/v2"
AUTH_HEADER="Authorization: Bearer ${RUNPOD_API_KEY:?Set RUNPOD_API_KEY in .env}"

api_call() {
  local method="$1" path="$2" body="${3:-}"
  if [ -n "${body}" ]; then
    curl -sf -X "${method}" "${API}${path}" \
      -H "${AUTH_HEADER}" \
      -H "Content-Type: application/json" \
      -d "${body}"
  else
    curl -sf -X "${method}" "${API}${path}" \
      -H "${AUTH_HEADER}"
  fi
}

cmd="${1:-help}"

case "${cmd}" in
  up)
    if [ -f "${STATE_FILE}" ]; then
      echo "Active pod file exists ($(cat "${STATE_FILE}")). Run './pod-ctl.sh status' or './pod-ctl.sh down' first."
      exit 1
    fi
    echo "Deploying pod in ${RUNPOD_DATACENTER} (${RUNPOD_GPU_ID})..."
    PAYLOAD=$(jq -n \
      --arg name "${POD_NAME:-non-cuda-kernel-translation}" \
      --arg tpl "${RUNPOD_TEMPLATE_ID:?Set RUNPOD_TEMPLATE_ID in .env}" \
      --arg gpu "${RUNPOD_GPU_ID:?Set RUNPOD_GPU_ID in .env}" \
      --arg dc "${RUNPOD_DATACENTER:?Set RUNPOD_DATACENTER in .env}" \
      --arg vol "${RUNPOD_VOLUME_ID:?Set RUNPOD_VOLUME_ID in .env}" \
      '{
        name: $name,
        templateId: $tpl,
        gpu: { id: $gpu, count: 1 },
        dataCenterIds: [$dc],
        mounts: { network: [{ volumeId: $vol }] }
      }')
    RESP=$(api_call POST "/pods" "${PAYLOAD}")
    POD_ID=$(echo "${RESP}" | jq -r '.id')
    echo "${POD_ID}" > "${STATE_FILE}"
    echo "Created pod: ${POD_ID}"

    echo -n "Waiting for pod to reach RUNNING"
    for _ in $(seq 1 60); do
      STATUS=$(api_call GET "/pods/${POD_ID}" | jq -r '.desiredStatus // .status // "UNKNOWN"')
      [ "${STATUS}" = "RUNNING" ] && break
      echo -n "."
      sleep 3
    done
    echo " ${STATUS}"

    if [ -n "${POD_NETBIRD_IP:-}" ]; then
      echo -n "Waiting for Sunshine over NetBird (${POD_NETBIRD_IP}:47990)"
      for _ in $(seq 1 40); do
        if curl -sk --connect-timeout 2 "https://${POD_NETBIRD_IP}:47990/" >/dev/null 2>&1; then
          echo " READY!"
          echo "  Sunshine Web UI : https://${POD_NETBIRD_IP}:47990"
          echo "  Moonlight Host  : ${POD_NETBIRD_IP}"
          exit 0
        fi
        echo -n "."
        sleep 3
      done
      echo " timed out (check pod logs via SSH)."
    fi
    ;;

  status)
    if [ -f "${STATE_FILE}" ]; then
      POD_ID=$(cat "${STATE_FILE}")
      echo "=== RunPod Pod (${POD_ID}) ==="
      api_call GET "/pods/${POD_ID}" | jq '{id, name, status: (.desiredStatus // .status), dc: .dataCenterId, costPerHr}'
    else
      echo "No tracked pod in ${STATE_FILE}."
    fi
    if [ -n "${POD_NETBIRD_IP:-}" ]; then
      echo "=== NetBird Peer (${POD_NETBIRD_IP}) ==="
      netbird status -d 2>/dev/null | grep -B 1 -A 10 "${POD_NETBIRD_IP}" || echo "(not connected)"
    fi
    ;;

  sync)
    : "${POD_NETBIRD_IP:?Set POD_NETBIRD_IP in .env}"
    echo "Syncing workstation state on ${POD_NETBIRD_IP}..."
    ssh -o ConnectTimeout=8 -i "${SSH_KEY:-$HOME/.ssh/id_ed25519}" "root@${POD_NETBIRD_IP}" '/usr/local/bin/save-state.sh'
    ;;

  down)
    [ -f "${STATE_FILE}" ] || { echo "No active pod tracked in ${STATE_FILE}."; exit 1; }
    POD_ID=$(cat "${STATE_FILE}")
    if [ -n "${POD_NETBIRD_IP:-}" ]; then
      echo "Saving state before termination..."
      ssh -o ConnectTimeout=8 -i "${SSH_KEY:-$HOME/.ssh/id_ed25519}" "root@${POD_NETBIRD_IP}" \
        '/usr/local/bin/save-state.sh' || true
    fi
    echo "Terminating pod ${POD_ID}..."
    api_call DELETE "/pods/${POD_ID}" >/dev/null
    rm -f "${STATE_FILE}"
    echo "Pod ${POD_ID} terminated ($0/hr compute)."
    ;;

  desktop)
    netbird profile select default >/dev/null 2>&1 || true
    exec flatpak run com.moonlight_stream.Moonlight
    ;;

  *)
    echo "Usage: ./pod-ctl.sh {up|status|sync|down|desktop}"
    exit 1
    ;;
esac
