#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

INSTANCE_NAME="${INSTANCE_NAME:-uptime-kuma-vm}"
ZONE="${ZONE:-us-west1-b}"
MACHINE_TYPE="e2-micro"
BOOT_DISK_SIZE="${BOOT_DISK_SIZE:-30GB}"
BOOT_DISK_TYPE="pd-standard"
OPEN_PORT_3001="${OPEN_PORT_3001:-false}"
FIREWALL_RULE_NAME="${FIREWALL_RULE_NAME:-allow-uptime-kuma-3001}"
PROJECT_ID="${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null || true)}"

if [[ -z "${PROJECT_ID}" ]]; then
  echo "ERROR: GCP project belum dipilih. Jalankan: gcloud config set project <PROJECT_ID>" >&2
  exit 1
fi

# Validasi region Always Free (wajib us-west1, us-central1, atau us-east1)
case "${ZONE}" in
  us-west1-*|us-central1-*|us-east1-*)
    ;;
  *)
    echo "ERROR: Zone '${ZONE}' TIDAK termasuk Google Cloud Always Free Tier." >&2
    echo "Gunakan salah satu region berikut agar tetap \$0/bulan:" >&2
    echo "  - us-west1-*    (Oregon, contoh: us-west1-b)" >&2
    echo "  - us-central1-* (Iowa, contoh: us-central1-a)" >&2
    echo "  - us-east1-*    (South Carolina, contoh: us-east1-b)" >&2
    exit 1
    ;;
esac

# Validasi ukuran boot disk <= 30GB
DISK_NUM="$(echo "${BOOT_DISK_SIZE}" | tr -cd '0-9')"
if [[ -z "${DISK_NUM}" || "${DISK_NUM}" -gt 30 || "${DISK_NUM}" -lt 10 ]]; then
  echo "ERROR: BOOT_DISK_SIZE '${BOOT_DISK_SIZE}' harus antara 10GB dan 30GB agar tetap dalam kuota Always Free." >&2
  exit 1
fi

if [[ ! -f "${SCRIPT_DIR}/startup-script.sh" ]]; then
  echo "ERROR: File ${SCRIPT_DIR}/startup-script.sh tidak ditemukan." >&2
  exit 1
fi

echo "=== Membuat VM GCE Always Free ==="
echo "  Project      : ${PROJECT_ID}"
echo "  Instance     : ${INSTANCE_NAME}"
echo "  Zone         : ${ZONE}"
echo "  Machine Type : ${MACHINE_TYPE}"
echo "  Boot Disk    : ${BOOT_DISK_SIZE} (${BOOT_DISK_TYPE})"
echo "  Network Tier : STANDARD (ephemeral IPv4)"
echo "  Open 3001    : ${OPEN_PORT_3001}"
echo ""

gcloud compute instances create "${INSTANCE_NAME}" \
  --project="${PROJECT_ID}" \
  --zone="${ZONE}" \
  --machine-type="${MACHINE_TYPE}" \
  --network-interface=network-tier=STANDARD,subnet=default \
  --create-disk="auto-delete=yes,boot=yes,device-name=${INSTANCE_NAME},image-family=ubuntu-2404-lts-amd64,image-project=ubuntu-os-cloud,size=${BOOT_DISK_SIZE},type=${BOOT_DISK_TYPE}" \
  --tags=uptime-kuma \
  --metadata-from-file="startup-script=${SCRIPT_DIR}/startup-script.sh"

if [[ "${OPEN_PORT_3001}" == "true" ]]; then
  echo ""
  echo "Membuat aturan firewall '${FIREWALL_RULE_NAME}' untuk TCP:3001..."
  if gcloud compute firewall-rules describe "${FIREWALL_RULE_NAME}" --project="${PROJECT_ID}" >/dev/null 2>&1; then
    echo "Aturan firewall '${FIREWALL_RULE_NAME}' sudah ada, dilewati."
  else
    gcloud compute firewall-rules create "${FIREWALL_RULE_NAME}" \
      --project="${PROJECT_ID}" \
      --direction=INGRESS \
      --priority=1000 \
      --network=default \
      --action=ALLOW \
      --rules=tcp:3001 \
      --target-tags=uptime-kuma \
      --description="Izinkan akses langsung ke dashboard Uptime Kuma port 3001"
  fi
  echo "CATATAN: Pastikan UPTIME_KUMA_BIND_HOST=0.0.0.0 di /opt/uptime-kuma/.env lalu jalankan 'docker compose up -d'."
  echo "CATATAN: Jalankan juga 'sudo ufw allow 3001/tcp' di dalam VM jika UFW aktif."
else
  echo ""
  echo "Port 3001 TIDAK dibuka ke internet publik (lebih aman)."
  echo "Tunggu sekitar 2-4 menit hingga startup-script selesai memasang Docker & Uptime Kuma."
  echo ""
  echo "Cara akses dashboard:"
  echo "  1) SSH Port Forwarding:"
  echo "     gcloud compute ssh ${INSTANCE_NAME} --zone=${ZONE} -- -L 3001:localhost:3001"
  echo "     Lalu buka http://localhost:3001 di browser Anda."
  echo ""
  echo "  2) Cloudflare Tunnel (Direkomendasikan untuk akses 24/7 & Push Heartbeat):"
  echo "     Masuk ke VM, isi CLOUDFLARE_TUNNEL_TOKEN di /opt/uptime-kuma/.env, lalu jalankan:"
  echo "     cd /opt/uptime-kuma && docker compose --profile tunnel up -d"
fi
