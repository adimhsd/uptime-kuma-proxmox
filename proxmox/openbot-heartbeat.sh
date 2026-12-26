#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${HEARTBEAT_ENV_FILE:-/etc/uptime-kuma-heartbeat/heartbeat.env}"

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "ERROR: File konfigurasi tidak ditemukan: ${ENV_FILE}" >&2
  exit 1
fi

# shellcheck source=/dev/null
source "${ENV_FILE}"

if [[ -z "${OPENBOT_PUSH_URL:-}" || "${OPENBOT_PUSH_URL}" == *"REPLACE_ME"* ]]; then
  echo "ERROR: OPENBOT_PUSH_URL belum diisi dengan Push URL Uptime Kuma yang valid di ${ENV_FILE}" >&2
  exit 1
fi

# Potong query string bawaan jika URL disalin mentah dari UI Uptime Kuma (?status=up&msg=OK&ping=)
PUSH_BASE_URL="${OPENBOT_PUSH_URL%%\?*}"

SERVICE_NAME="${OPENBOT_SERVICE_NAME:-openbot}"
DATA_MOUNT="${OPENBOT_DATA_MOUNT:-}"
CURL_TIMEOUT="${CURL_TIMEOUT:-15}"

STATUS="up"
ISSUES=()

START_MS="$(date +%s%3N 2>/dev/null || echo 0)"

# 1. Cek status systemd service OpenBot
SERVICE_STATE="$(systemctl is-active "${SERVICE_NAME}" 2>/dev/null || true)"
if [[ "${SERVICE_STATE}" != "active" ]]; then
  STATUS="down"
  ISSUES+=("service ${SERVICE_NAME} is ${SERVICE_STATE:-unknown}")
fi

# 2. Opsional: cek mountpoint data
MOUNT_INFO=""
if [[ -n "${DATA_MOUNT}" ]]; then
  if mountpoint -q "${DATA_MOUNT}"; then
    DATA_PCT="$(df --output=pcent "${DATA_MOUNT}" | tail -n 1 | tr -dc '0-9')"
    MOUNT_INFO=" | data:${DATA_PCT}%"
  else
    STATUS="down"
    MOUNT_INFO=" | data:UNMOUNTED"
    ISSUES+=("mount ${DATA_MOUNT} missing")
  fi
fi

# 3. Load average singkat
LOAD_1M="$(awk '{print $1}' /proc/loadavg 2>/dev/null || echo 'n/a')"

END_MS="$(date +%s%3N 2>/dev/null || echo 0)"
PING_MS=0
if [[ "${START_MS}" -gt 0 && "${END_MS}" -ge "${START_MS}" ]]; then
  PING_MS=$((END_MS - START_MS))
fi

if [[ "${STATUS}" == "up" ]]; then
  MSG="OK ${SERVICE_NAME}:active load:${LOAD_1M}${MOUNT_INFO}"
else
  ISSUE_JOIN="$(IFS='; '; echo "${ISSUES[*]}")"
  MSG="DOWN ${ISSUE_JOIN} (load:${LOAD_1M}${MOUNT_INFO})"
fi

curl -fsS --max-time "${CURL_TIMEOUT}" \
  --get \
  --data-urlencode "status=${STATUS}" \
  --data-urlencode "msg=${MSG}" \
  --data-urlencode "ping=${PING_MS}" \
  "${PUSH_BASE_URL}" >/dev/null

echo "Heartbeat terkirim: status=${STATUS} ping=${PING_MS}ms msg=\"${MSG}\""
