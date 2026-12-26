#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${HEARTBEAT_ENV_FILE:-/etc/uptime-kuma-heartbeat/heartbeat.env}"

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "ERROR: File konfigurasi tidak ditemukan: ${ENV_FILE}" >&2
  exit 1
fi

# shellcheck source=/dev/null
source "${ENV_FILE}"

if [[ -z "${PROXMOX_PUSH_URL:-}" || "${PROXMOX_PUSH_URL}" == *"REPLACE_ME"* ]]; then
  echo "ERROR: PROXMOX_PUSH_URL belum diisi dengan Push URL Uptime Kuma yang valid di ${ENV_FILE}" >&2
  exit 1
fi

# Potong query string bawaan jika URL disalin mentah dari UI Uptime Kuma (?status=up&msg=OK&ping=)
PUSH_BASE_URL="${PROXMOX_PUSH_URL%%\?*}"

DISK_WARN_PCT="${PROXMOX_DISK_WARN_PCT:-90}"
CURL_TIMEOUT="${CURL_TIMEOUT:-15}"

STATUS="up"
ISSUES=()

# Hitung durasi eksekusi pengecekan sebagai nilai ping (ms)
START_MS="$(date +%s%3N 2>/dev/null || echo 0)"

# 1. Load average 1 menit
LOAD_1M="$(awk '{print $1}' /proc/loadavg 2>/dev/null || echo 'n/a')"

# 2. Penggunaan disk root (/)
ROOT_PCT="$(df --output=pcent / | tail -n 1 | tr -dc '0-9')"
if [[ -n "${ROOT_PCT}" && "${ROOT_PCT}" -ge "${DISK_WARN_PCT}" ]]; then
  STATUS="down"
  ISSUES+=("root disk ${ROOT_PCT}% >= ${DISK_WARN_PCT}%")
fi

# 3. Opsional: cek mountpoint backup
BACKUP_INFO=""
if [[ -n "${PROXMOX_BACKUP_MOUNT:-}" ]]; then
  if mountpoint -q "${PROXMOX_BACKUP_MOUNT}"; then
    BACKUP_PCT="$(df --output=pcent "${PROXMOX_BACKUP_MOUNT}" | tail -n 1 | tr -dc '0-9')"
    BACKUP_INFO=" | bkp:${BACKUP_PCT}%"
    if [[ -n "${BACKUP_PCT}" && "${BACKUP_PCT}" -ge "${DISK_WARN_PCT}" ]]; then
      STATUS="down"
      ISSUES+=("backup mount ${BACKUP_PCT}% >= ${DISK_WARN_PCT}%")
    fi
  else
    STATUS="down"
    BACKUP_INFO=" | bkp:UNMOUNTED"
    ISSUES+=("mount ${PROXMOX_BACKUP_MOUNT} missing")
  fi
fi

# 4. Opsional: cek daftar VM/LXC wajib running
GUEST_INFO=""
if [[ -n "${PROXMOX_CHECK_GUESTS:-}" ]]; then
  TOTAL_GUESTS=0
  RUNNING_GUESTS=0
  STOPPED_LIST=()

  QM_LIST=""
  PCT_LIST=""
  if command -v qm >/dev/null 2>&1; then
    QM_LIST="$(qm list 2>/dev/null || true)"
  fi
  if command -v pct >/dev/null 2>&1; then
    PCT_LIST="$(pct list 2>/dev/null || true)"
  fi

  IFS=',' read -r -a GUEST_ARRAY <<< "${PROXMOX_CHECK_GUESTS}"
  for raw_id in "${GUEST_ARRAY[@]}"; do
    id="$(echo "${raw_id}" | tr -d '[:space:]')"
    [[ -z "${id}" ]] && continue
    TOTAL_GUESTS=$((TOTAL_GUESTS + 1))

    guest_state="$(awk -v id="${id}" 'NR>1 && $1==id {print $3; exit}' <<< "${QM_LIST}")"
    if [[ -z "${guest_state}" ]]; then
      guest_state="$(awk -v id="${id}" 'NR>1 && $1==id {print $2; exit}' <<< "${PCT_LIST}")"
    fi
    if [[ -z "${guest_state}" ]]; then
      guest_state="missing"
    fi

    if [[ "${guest_state}" == "running" ]]; then
      RUNNING_GUESTS=$((RUNNING_GUESTS + 1))
    else
      STOPPED_LIST+=("${id}:${guest_state}")
    fi
  done

  if [[ "${TOTAL_GUESTS}" -gt 0 ]]; then
    GUEST_INFO=" | guests:${RUNNING_GUESTS}/${TOTAL_GUESTS}"
    if [[ "${#STOPPED_LIST[@]}" -gt 0 ]]; then
      STATUS="down"
      STOPPED_JOIN="$(IFS=','; echo "${STOPPED_LIST[*]}")"
      ISSUES+=("guests not running [${STOPPED_JOIN}]")
    fi
  fi
fi

END_MS="$(date +%s%3N 2>/dev/null || echo 0)"
PING_MS=0
if [[ "${START_MS}" -gt 0 && "${END_MS}" -ge "${START_MS}" ]]; then
  PING_MS=$((END_MS - START_MS))
fi

if [[ "${STATUS}" == "up" ]]; then
  MSG="OK load:${LOAD_1M} disk:${ROOT_PCT}%${BACKUP_INFO}${GUEST_INFO}"
else
  ISSUE_JOIN="$(IFS='; '; echo "${ISSUES[*]}")"
  MSG="WARN ${ISSUE_JOIN} (load:${LOAD_1M} disk:${ROOT_PCT}%${BACKUP_INFO}${GUEST_INFO})"
fi

curl -fsS --max-time "${CURL_TIMEOUT}" \
  --get \
  --data-urlencode "status=${STATUS}" \
  --data-urlencode "msg=${MSG}" \
  --data-urlencode "ping=${PING_MS}" \
  "${PUSH_BASE_URL}" >/dev/null

echo "Heartbeat terkirim: status=${STATUS} ping=${PING_MS}ms msg=\"${MSG}\""
