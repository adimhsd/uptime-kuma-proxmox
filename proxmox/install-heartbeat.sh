#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_DIR="/etc/uptime-kuma-heartbeat"
ENV_FILE="${ENV_DIR}/heartbeat.env"
TARGET=""

usage() {
  cat <<EOF
Penggunaan:
  sudo bash install-heartbeat.sh --target <proxmox|openbot>

Opsi:
  --target proxmox   Pasang heartbeat monitor untuk Proxmox Host (PVE)
  --target openbot   Pasang heartbeat monitor untuk VM OpenBot
  -h, --help         Tampilkan bantuan ini
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: Opsi --target membutuhkan nilai (proxmox atau openbot)." >&2
        exit 1
      fi
      TARGET="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Argumen tidak dikenal: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "${TARGET}" != "proxmox" && "${TARGET}" != "openbot" ]]; then
  echo "ERROR: Pilih --target proxmox atau --target openbot." >&2
  usage >&2
  exit 1
fi

if [[ "${EUID}" -ne 0 ]]; then
  echo "ERROR: Jalankan skrip ini sebagai root (gunakan sudo)." >&2
  exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
  echo "ERROR: curl tidak ditemukan. Pasang dengan: apt-get install -y curl" >&2
  exit 1
fi

HEARTBEAT_SCRIPT="${TARGET}-heartbeat.sh"
SERVICE_FILE="${TARGET}-heartbeat.service"
TIMER_FILE="${TARGET}-heartbeat.timer"

install -m 0755 "${SCRIPT_DIR}/${HEARTBEAT_SCRIPT}" "/usr/local/bin/${HEARTBEAT_SCRIPT}"
mkdir -p "${ENV_DIR}"
chmod 0700 "${ENV_DIR}"

if [[ ! -f "${ENV_FILE}" ]]; then
  install -m 0600 "${SCRIPT_DIR}/heartbeat.env.example" "${ENV_FILE}"
  echo "Template konfigurasi disalin ke ${ENV_FILE} (izin 600)."
else
  echo "File konfigurasi ${ENV_FILE} sudah ada, tidak ditimpa."
fi

install -m 0644 "${SCRIPT_DIR}/systemd/${SERVICE_FILE}" "/etc/systemd/system/${SERVICE_FILE}"
install -m 0644 "${SCRIPT_DIR}/systemd/${TIMER_FILE}" "/etc/systemd/system/${TIMER_FILE}"

systemctl daemon-reload

echo ""
echo "Instalasi selesai untuk target: ${TARGET}"
echo ""
echo "Langkah berikutnya:"
echo "  1. Edit file konfigurasi & isi Push URL Uptime Kuma:"
echo "     nano ${ENV_FILE}"
echo ""
echo "  2. Uji kirim heartbeat secara manual:"
echo "     /usr/local/bin/${HEARTBEAT_SCRIPT}"
echo ""
echo "  3. Aktifkan timer agar berjalan otomatis tiap 60 detik:"
echo "     systemctl enable --now ${TIMER_FILE}"
echo ""
echo "  4. Cek status & log timer:"
echo "     systemctl list-timers ${TIMER_FILE}"
echo "     journalctl -u ${SERVICE_FILE} -n 20 --no-pager"
