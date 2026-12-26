#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/uptime-kuma}"
DB_FILE="${DB_FILE:-${APP_DIR}/data/kuma.db}"
BACKUP_DIR="${BACKUP_DIR:-${APP_DIR}/backups}"
RETENTION_DAYS="${RETENTION_DAYS:-14}"

if ! command -v sqlite3 >/dev/null 2>&1; then
  echo "ERROR: sqlite3 tidak ditemukan. Pasang dengan: sudo apt-get install -y sqlite3" >&2
  exit 1
fi

if [[ ! -f "${DB_FILE}" ]]; then
  echo "ERROR: Database Uptime Kuma tidak ditemukan di ${DB_FILE}." >&2
  exit 1
fi

mkdir -p "${BACKUP_DIR}"

TIMESTAMP="$(date '+%Y%m%d-%H%M%S')"
TMP_BACKUP="${BACKUP_DIR}/kuma-${TIMESTAMP}.db.tmp"
FINAL_BACKUP="${BACKUP_DIR}/kuma-${TIMESTAMP}.db.gz"

cleanup() {
  rm -f "${TMP_BACKUP}"
}
trap cleanup EXIT

# Backup atomik SQLite (aman meskipun Uptime Kuma sedang berjalan)
sqlite3 "${DB_FILE}" ".backup '${TMP_BACKUP}'"
gzip -c "${TMP_BACKUP}" > "${FINAL_BACKUP}"
rm -f "${TMP_BACKUP}"

# Hapus backup yang lebih lama dari RETENTION_DAYS
find "${BACKUP_DIR}" -type f -name 'kuma-*.db.gz' -mtime "+${RETENTION_DAYS}" -delete

echo "Backup berhasil: ${FINAL_BACKUP} ($(du -h "${FINAL_BACKUP}" | cut -f1))"
