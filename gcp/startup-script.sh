#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

REPO_URL="${REPO_URL:-https://github.com/adimhsd/uptime-kuma-proxmox.git}"
APP_DIR="/opt/uptime-kuma"
LOG_TAG="[uptime-kuma-startup]"

log() {
  echo "${LOG_TAG} $(date '+%Y-%m-%d %H:%M:%S') $*"
}

log "Memulai bootstrap VM Uptime Kuma (Ubuntu 24.04)..."

# 1. Buat swap 2 GB agar e2-micro (1 GB RAM) tetap stabil
if [[ ! -f /swapfile ]]; then
  log "Membuat swapfile 2 GB..."
  fallocate -l 2G /swapfile || dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
fi

if ! grep -q '^/swapfile ' /etc/fstab; then
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

if [[ ! -f /etc/sysctl.d/99-uptime-kuma-swap.conf ]]; then
  echo 'vm.swappiness=10' > /etc/sysctl.d/99-uptime-kuma-swap.conf
  sysctl -p /etc/sysctl.d/99-uptime-kuma-swap.conf || true
fi

# 2. Paket dasar & pembaruan keamanan otomatis
log "Memasang paket dasar..."
apt-get update -y
apt-get install -y --no-install-recommends \
  ca-certificates \
  curl \
  gnupg \
  git \
  sqlite3 \
  ufw \
  unattended-upgrades

# 3. Pasang Docker Engine & Docker Compose plugin resmi
if ! command -v docker >/dev/null 2>&1; then
  log "Memasang Docker Engine resmi..."
  install -m 0755 -d /etc/apt/keyrings
  if [[ ! -f /etc/apt/keyrings/docker.asc ]]; then
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
  fi

  CODENAME="$(. /etc/os-release && echo "${VERSION_CODENAME}")"
  ARCH="$(dpkg --print-architecture)"
  cat > /etc/apt/sources.list.d/docker.list <<EOF
deb [arch=${ARCH} signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${CODENAME} stable
EOF

  apt-get update -y
  apt-get install -y --no-install-recommends \
    docker-ce \
    docker-ce-cli \
    containerd.io \
    docker-buildx-plugin \
    docker-compose-plugin
  systemctl enable --now docker
else
  log "Docker sudah terpasang, melewati instalasi."
fi

# 4. Konfigurasi firewall UFW (hanya buka SSH secara default)
log "Mengkonfigurasi UFW..."
ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH
ufw --force enable

# 5. Clone repo project jika belum ada
if [[ ! -d "${APP_DIR}/.git" ]]; then
  log "Meng-clone repositori ke ${APP_DIR}..."
  git clone "${REPO_URL}" "${APP_DIR}"
else
  log "Repositori sudah ada di ${APP_DIR}, melewati clone."
fi

mkdir -p "${APP_DIR}/data" "${APP_DIR}/backups"

if [[ ! -f "${APP_DIR}/.env" && -f "${APP_DIR}/.env.example" ]]; then
  cp "${APP_DIR}/.env.example" "${APP_DIR}/.env"
  chmod 600 "${APP_DIR}/.env"
fi

# 6. Jalankan Uptime Kuma via Docker Compose
log "Menjalankan container Uptime Kuma..."
cd "${APP_DIR}"
docker compose up -d

log "Bootstrap selesai. Uptime Kuma berjalan di ${APP_DIR}."
