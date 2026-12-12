# kenverse

Panel manajemen server game & bot untuk reseller hosting. Mendukung Minecraft Java dan bot WhatsApp (Node.js), dengan API yang kompatibel dengan Pterodactyl.

![Dashboard kenverse](docs/screenshots/dashboard.png)

## Fitur

- **Dashboard** dengan ringkasan server, grafik resource live, dan toggle *Server saya / Semua pengguna* untuk admin.
- **Server**: buat, edit, nyalakan, mulai ulang, hentikan, paksa berhenti, install ulang, tangguhkan/aktifkan (admin), konsol live, dan manajer file.
- **Node**: daemon Go yang membuka koneksi keluar ke panel, jadi node di belakang NAT tidak butuh port terbuka atau domain.
- **Egg, nest, dan lokasi** dengan impor/ekspor JSON (format PTDL_v2).
- **Batas resource** RAM, CPU, disk, dan swap. Nilai `0` berarti tanpa batas, sama seperti Pterodactyl.
- **API Pterodactyl**: Application API dan Client API, dengan token `kenverse_...`, bentuk permintaan dan respons yang sama, serta pesan error berbahasa Inggris seperti dokumentasi Pterodactyl.
- **Keamanan**: 2FA, log audit, dan kontainer non-root dengan `cap_drop ALL` dan `no-new-privileges`.

## Persyaratan

- VPS Ubuntu 22.04 atau 24.04 dengan akses root atau sudo.
- Docker dan Docker Compose. Installer akan memasangnya bila belum ada.
- Disarankan minimal 2 vCPU dan 4 GB RAM untuk panel. Disk bebas minimal 6 GB saat build.
- Untuk mode HTTPS otomatis: domain yang sudah diarahkan ke IP VPS, dan port 80 serta 443 terbuka.

## Instalasi panel

Jalankan satu perintah ini di VPS panel. Menu kenverse langsung terbuka:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kenxzoo/kverse/main/kenverse-install.sh)
```

Ganti `kenxzoo/kverse` dengan lokasi repositori kamu. Pilih **1) Pasang / perbarui panel**, lalu isi:

1. **Mode akses**
   - `Caddy`: HTTPS otomatis dengan Let's Encrypt. Port 80 dan 443 harus bebas.
   - `Cloudflare Tunnel`: tanpa port terbuka.
   - `Tanpa proxy`: panel hanya mendengarkan di `127.0.0.1:3000` dan `127.0.0.1:4000`. Pasang reverse proxy sendiri (nginx, Caddy, atau Cloudflare Tunnel). Rute `^/ws/` harus diteruskan ke `:4000` dengan WebSocket aktif, dan sisanya ke `:3000`.
2. **Domain**, misalnya `panel.contoh.com`.
3. **Email dan username admin**, lalu password admin (minimal 12 karakter).

Setelah selesai, cek kesehatan panel:

```bash
kenverse doctor
```

### Instalasi tanpa tanya-tanya (otomasi)

```bash
sudo KENVERSE_ADMIN_PASSWORD='ganti-dengan-password-kuat' bash kenverse-install.sh \
  --install --mode caddy --domain panel.contoh.com \
  --admin-email admin@contoh.com --admin-user admin --yes
```

Password tidak diterima lewat argumen, supaya tidak terlihat di `ps`. Gunakan variabel lingkungan atau prompt.

## Pasang node

1. Buka panel → **Admin → Node → Node baru**, lalu isi nama dan lokasi.
2. Salin perintah pemasangan yang muncul dan jalankan di VPS node (sebagai root):

```bash
curl -fsSL https://panel.contoh.com/api/install/node/KODE | sudo bash
```

Kode hanya berlaku 15 menit dan sekali pakai. Daemon terpasang sebagai service systemd `kenverse-daemon` dan otomatis hidup lagi setelah reboot.

## Perintah CLI

| Perintah | Fungsi |
| --- | --- |
| `kenverse status` | Ringkasan layanan dan node |
| `kenverse logs [layanan] [-f]` | Log web, gateway, postgres, redis, caddy, cloudflared, atau daemon |
| `kenverse restart [layanan]` | Restart semua atau satu layanan |
| `kenverse update` | Bangun ulang dan jalankan versi terbaru |
| `kenverse backup [folder]` | Cadangkan database dan `.env` (berisi rahasia) |
| `kenverse doctor` | Periksa kesehatan. Keluar dengan kode 1 jika ada yang gagal |
| `kenverse uninstall` | Hapus daemon node dan CLI di mesin ini |

## Update

Jalankan installer versi terbaru di VPS panel, lalu pilih **1) Pasang / perbarui panel**:

```bash
bash kenverse-install.sh
```

Atau, bila installer sudah ada di server: `kenverse update`.

Installer tidak pernah menimpa `.env`. File yang berubah akan dicadangkan lebih dulu.

## Uninstall

```bash
bash kenverse-install.sh --uninstall
```

Pilihan `--purge-data` juga menghapus database dan file server. Lakukan hanya bila kamu sudah punya cadangan (`kenverse backup`).

## Dokumentasi

- [API (kompatibel Pterodactyl)](docs/API.md)
- [Protokol panel ↔ daemon](docs/PROTOCOL.md)
- [Panduan teknis](docs/README.md)
- [Changelog](CHANGELOG.md)

## Lisensi

Tentukan lisensi sebelum publikasi.
