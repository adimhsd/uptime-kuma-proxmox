# Uptime Kuma Monitoring untuk Home Server Proxmox (GCP Always Free)

Repositori ini berisi setup siap pakai untuk menjalankan **Uptime Kuma v2** secara **24/7 ($0/bulan)** di **Google Cloud Compute Engine (GCE) Always Free `e2-micro`**, lengkap dengan **Push Heartbeat** untuk memantau **Proxmox Host** dan **VM OpenBot** (termasuk deteksi mati lampu / offline / koneksi internet rumah terputus).

---

## 1. Mengapa GCE Always Free (`e2-micro`), Bukan Cloud Run?

| Kriteria | Google Cloud Run | GCE Always Free (`e2-micro`) |
| :--- | :--- | :--- |
| **Pemantauan 24/7** | Kuota free tier hanya ~240.000 vCPU-detik/bulan (1 bulan = ~2.592.000 detik). Jika `min-instances=1` (always-on), akan muncul tagihan bulanan. Jika `scale-to-zero`, monitoring berhenti saat idle. | **Aktif 24/7 penuh dalam kuota Always Free** (1 instance non-preemptible/bulan). |
| **Database SQLite** | Filesystem container bersifat sementara (*ephemeral*). SQLite rentan rusak (*lock error*) di atas FUSE/GCS mount. | **Persistent Disk (`pd-standard`)** lokal hingga 30 GB — aman dan cepat untuk SQLite bawaan Uptime Kuma. |
| **Cloudflare Tunnel** | Kurang ideal untuk background tunnel terus-menerus. | Bisa menjalankan container `cloudflared` pendamping 24/7 dengan sangat ringan. |

---

## 2. Checklist Anti-Tagihan ($0/Bulan) di GCP

Pastikan semua parameter berikut terpenuhi (skrip `gcp/create-vm.sh` sudah memvalidasi otomatis):

- **Machine Type:** `e2-micro` (maksimal 1 instance non-preemptible berjalan 24/7).
- **Region / Zone (WAJIB salah satu di AS):**
  - `us-west1` (Oregon) — contoh default: `us-west1-b`
  - `us-central1` (Iowa) — contoh: `us-central1-a`
  - `us-east1` (South Carolina) — contoh: `us-east1-b`
- **Boot Disk:** `pd-standard` (Standard Persistent Disk), ukuran **maksimal 30 GB**. *(Jangan pakai `pd-balanced` atau `pd-ssd`.)*
- **Network Tier:** `STANDARD` dengan **ephemeral external IPv4** (bukan Static IP yang menganggur).
- **Traffic Keluar (Egress):** Tetap dalam batas kuota gratis (monitoring heartbeat & cek HTTP berukuran sangat kecil).

> **Tip:** Tetap pasang **Budget Alert** di Google Cloud Billing (misalnya Rp10.000 / $1) sebagai pengaman ekstra.

---

## 3. Struktur Proyek

```text
uptime-kuma/
├── docker-compose.yml              # Uptime Kuma v2 + profil opsional Cloudflare Tunnel
├── .env.example                    # Template konfigurasi environment (tanpa rahasia)
├── .gitattributes                  # Menjaga line ending LF untuk skrip Linux
├── .gitignore                      # Mengabaikan .env, heartbeat.env, data/, dan backups/
├── gcp/
│   ├── create-vm.sh                # Membuat VM GCE Always Free + validasi anti-tagihan
│   ├── startup-script.sh           # Bootstrap otomatis Ubuntu 24.04 (swap 2GB, Docker, UFW)
│   └── backup-data.sh              # Backup atomik SQLite (gzip + retensi otomatis)
└── proxmox/
    ├── heartbeat.env.example       # Template konfigurasi Push URL & ambang batas
    ├── proxmox-heartbeat.sh        # Kirim status load, disk, mount backup & VM/LXC
    ├── openbot-heartbeat.sh        # Kirim status service OpenBot & mount data
    ├── install-heartbeat.sh        # Installer otomatis ke /usr/local/bin & systemd
    └── systemd/
        ├── proxmox-heartbeat.service
        ├── proxmox-heartbeat.timer
        ├── openbot-heartbeat.service
        └── openbot-heartbeat.timer
```

---

## 4. Deploy VM di Google Cloud

Jalankan melalui **Google Cloud Shell** di browser (paling praktis, `gcloud` sudah siap pakai) atau terminal lokal yang sudah login `gcloud`:

```bash
git clone https://github.com/adimhsd/uptime-kuma-proxmox.git
cd uptime-kuma-proxmox

# Pastikan project GCP aktif sudah benar
gcloud config set project <PROJECT_ID_ANDA>

# Jalankan pembuatan VM Always Free (default zone: us-west1-b)
bash gcp/create-vm.sh
```

Anda dapat menyesuaikan nama instance atau zone (harus tetap dalam `us-west1-*`, `us-central1-*`, atau `us-east1-*`):

```bash
INSTANCE_NAME=uptime-kuma-vm ZONE=us-central1-a bash gcp/create-vm.sh
```

Tunggu sekitar **2–4 menit** agar `gcp/startup-script.sh` selesai memasang:
1. Swap file **2 GB** (`vm.swappiness=10`) agar `e2-micro` (RAM 1 GB) stabil.
2. Docker Engine & Docker Compose plugin resmi.
3. Firewall **UFW** (default deny incoming, hanya membuka SSH).
4. Clone repositori ini ke `/opt/uptime-kuma` dan menjalankan `docker compose up -d`.

Cek progres bootstrap jika diperlukan:

```bash
gcloud compute ssh uptime-kuma-vm --zone=us-west1-b --command="sudo journalctl -u google-startup-scripts -n 50 --no-pager"
```

---

## 5. Mengakses & Mengamankan Dashboard Uptime Kuma

Secara default, port `3001` diikat ke `127.0.0.1` dan **tidak dibuka ke internet publik**.

### Opsi 1: Cloudflare Tunnel *(Direkomendasikan)*

Cocok jika Anda ingin dashboard HTTPS dengan domain sendiri (misalnya `status.domain-anda.com`) **dan** URL Push Heartbeat yang bisa diakses Proxmox/VM dari rumah tanpa membuka port firewall GCP.

1. Di dashboard **Cloudflare Zero Trust → Networks → Tunnels**, buat tunnel baru dan salin **Tunnel Token**.
2. Pada Public Hostname tunnel, arahkan `status.domain-anda.com` ke **`http://localhost:3001`**.
   *(Container `cloudflared` memakai `network_mode: service:uptime-kuma`, sehingga langsung terhubung ke `localhost:3001` milik container Uptime Kuma.)*
3. Masuk ke VM GCP dan jalankan:

```bash
gcloud compute ssh uptime-kuma-vm --zone=us-west1-b
cd /opt/uptime-kuma
nano .env   # Isi CLOUDFLARE_TUNNEL_TOKEN=<token_anda>
docker compose --profile tunnel up -d
```

### Opsi 2: SSH Port Forwarding *(Akses Pribadi / Setup Awal)*

Untuk membuka dashboard sementara tanpa domain/tunnel:

```bash
gcloud compute ssh uptime-kuma-vm --zone=us-west1-b -- -L 3001:localhost:3001
```

Lalu buka `http://localhost:3001` di browser komputer Anda dan buat akun admin Uptime Kuma.

---

## 6. Memasang Push Heartbeat di Proxmox Host & VM OpenBot

Metode **Push Heartbeat** bekerja secara *outbound*: server rumah secara rutin melapor ke Uptime Kuma setiap 60 detik. Jika listrik padam, internet rumah mati, atau server hang, Uptime Kuma tidak menerima laporan dan langsung mengirim notifikasi (Telegram, Discord, email, dll.).

### A. Buat Monitor Push di Uptime Kuma

Buat **2 monitor** bertipe **Push** di dashboard Uptime Kuma:
1. **Proxmox Host**
   - Heartbeat Interval: `60` detik
   - Retries: `2` *(toleransi gangguan jaringan singkat sebelum status berubah menjadi Down)*
   - Salin **Push URL** yang dihasilkan.
2. **VM OpenBot**
   - Heartbeat Interval: `60` detik
   - Retries: `2`
   - Salin **Push URL** yang dihasilkan.

> **Penting:** Jangan memasukkan Push URL asli ke Git. Simpan hanya di `/etc/uptime-kuma-heartbeat/heartbeat.env` pada masing-masing server.

### B. Pasang di Proxmox Host (`root`)

```bash
git clone https://github.com/adimhsd/uptime-kuma-proxmox.git /opt/uptime-kuma-proxmox
cd /opt/uptime-kuma-proxmox/proxmox
bash install-heartbeat.sh --target proxmox
```

Edit file `/etc/uptime-kuma-heartbeat/heartbeat.env` (izin `600`):
- Isi `PROXMOX_PUSH_URL` dengan Push URL monitor Proxmox Host.
- *(Opsional)* Isi `PROXMOX_CHECK_GUESTS` (misalnya `"100,101,102"`) jika ingin heartbeat otomatis berstatus `down` ketika ada VM/LXC penting yang berhenti.
- *(Opsional)* Isi `PROXMOX_BACKUP_MOUNT` (misalnya `"/mnt/pve/backup"`) untuk memantau ketersediaan & kapasitas storage backup.

Uji manual lalu aktifkan timer:

```bash
/usr/local/bin/proxmox-heartbeat.sh
systemctl enable --now proxmox-heartbeat.timer
systemctl list-timers proxmox-heartbeat.timer
```

### C. Pasang di VM OpenBot (`sudo`)

```bash
git clone https://github.com/adimhsd/uptime-kuma-proxmox.git /opt/uptime-kuma-proxmox
cd /opt/uptime-kuma-proxmox/proxmox
sudo bash install-heartbeat.sh --target openbot
```

Edit `/etc/uptime-kuma-heartbeat/heartbeat.env`:
- Isi `OPENBOT_PUSH_URL` dengan Push URL monitor VM OpenBot.
- Sesuaikan `OPENBOT_SERVICE_NAME` (default: `openbot`) dan `OPENBOT_DATA_MOUNT` (default: `/data`, kosongkan jika tidak diperlukan).

Uji manual lalu aktifkan timer:

```bash
sudo /usr/local/bin/openbot-heartbeat.sh
sudo systemctl enable --now openbot-heartbeat.timer
sudo systemctl list-timers openbot-heartbeat.timer
```

### D. Uji Simulasi Alert Down

Pastikan notifikasi Uptime Kuma benar-benar masuk dengan menghentikan timer sementara:

```bash
sudo systemctl stop proxmox-heartbeat.timer   # atau openbot-heartbeat.timer
```

Tunggu sekitar 2–3 menit (sesuai `Heartbeat Interval` × `Retries`), lalu pastikan status di dashboard berubah menjadi **Down** dan notifikasi terkirim. Setelah teruji, aktifkan kembali:

```bash
sudo systemctl start proxmox-heartbeat.timer  # atau openbot-heartbeat.timer
```

Untuk melihat riwayat log pengiriman heartbeat:

```bash
journalctl -u proxmox-heartbeat.service -n 20 --no-pager
journalctl -u openbot-heartbeat.service -n 20 --no-pager
```

---

## 7. Backup Otomatis Database SQLite (di VM GCP)

Skrip `gcp/backup-data.sh` membuat backup atomik SQLite (aman saat Uptime Kuma aktif), mengompresnya dengan `gzip`, dan menghapus backup lebih lama dari 14 hari.

Tambahkan ke `crontab -e` pada VM GCP (contoh: setiap hari pukul 03:00 WIB):

```cron
0 3 * * * /opt/uptime-kuma/gcp/backup-data.sh >> /var/log/uptime-kuma-backup.log 2>&1
```

Uji manual:

```bash
bash /opt/uptime-kuma/gcp/backup-data.sh
ls -lh /opt/uptime-kuma/backups/
```

---

## 8. Catatan Pembaruan

Untuk memperbarui Uptime Kuma atau skrip dari repositori ini di VM GCP:

```bash
cd /opt/uptime-kuma
git pull
docker compose pull
docker compose up -d
```
