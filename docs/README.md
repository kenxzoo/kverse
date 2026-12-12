# kenverse

Panel manajemen server game & bot (Minecraft Java, bot WhatsApp Node.js) untuk reseller hosting.
Terdiri dari **panel** (Next.js + gateway WebSocket + PostgreSQL + Redis) dan **daemon node** (Go).
Daemon membuka koneksi KELUAR ke panel, jadi node di belakang NAT tidak butuh port terbuka, domain, maupun TLS.

## Pasang panel
```bash
bash kenverse-install.sh          # interaktif: mode akses, domain, admin
kenverse doctor                   # periksa semuanya
```
Mode akses: `caddy` (HTTPS otomatis, port 80/443), `tunnel` (Cloudflare Tunnel di compose), atau `none`
(reverse proxy/Cloudflare Tunnel yang sudah berjalan di host → `localhost:3000` dan `localhost:4000`).
Rute wajib: path `^/ws/` → `:4000` (gateway), lainnya → `:3000` (web), dengan WebSocket aktif.

## Pasang node
Panel → Admin → Node → *Node baru* → salin perintah (`curl ... | sudo bash`) dan jalankan di VPS node.
Kode sekali pakai (15 menit); token asli tidak masuk riwayat shell. Daemon terpasang sebagai service
systemd (`kenverse-daemon`) dan hidup lagi setelah reboot.

## Alur pakai
1. Admin → Lokasi (sudah ada `id-1`) → Node → tambah rentang port (mis. 25565-25574).
2. Admin → Server → pilih pemilik, node, egg (Node.js / Minecraft), resource, port.
3. Pelanggan membuka server: Konsol (WebSocket live), File (editor Monaco, ekstrak dan kompres arsip), Pengaturan.

## File manager & arsip
- Ekstrak: `.zip`, `.tar`, `.tar.gz`, `.tgz`. Format lain (mis. `.rar`, `.7z`) ditolak dengan "format belum didukung".
  Klik arsip atau pilih satu arsip lalu Ekstrak. Folder tujuan kosong berarti root server; folder dibuat otomatis;
  file yang sama ditimpa. Ekstrak berjalan di latar belakang (job) dengan progres dan tombol Batalkan.
- Kompres: `.zip` atau `.tar.gz` dari item yang dipilih (menu Kompres).
- Keamanan ekstrak: nama entri yang keluar folder (`../`, path absolut) dibersihkan; symlink di arsip dilewati;
  symlink tidak pernah diikuti keluar root server; file mencurigakan (zip bomb, rasio kompresi > 500 untuk file > 16 MiB) ditolak.
- Batas (daemon.json, nilai 0 = default):
  - `extractMaxFiles`: jumlah entri maksimal per arsip (default 50.000)
  - `extractMaxBytes`: total byte hasil ekstrak maksimal (default 4 GiB)
  - Kuota disk server tetap dihormati; ekstrak berhenti sebelum menulis bila kuota akan terlampaui.
- Maks 4 job ekstrak aktif per node; job dihentikan otomatis setelah 30 menit.

## Ganti password admin
Lupa password admin, atau password yang diketik di installer tidak berlaku:
```bash
bash kenverse-install.sh --reset-admin-password   # tanya tampil/sembunyi, lalu password baru 2x
```
Perintah ini hanya mengganti password akun admin yang sudah ada dan mencabut semua sesi login akun itu.
Menjalankan installer biasa ulang tidak mengubah password akun yang sudah ada.

## Uninstall (bersih)
```bash
bash kenverse-install.sh --uninstall   # di server panel: pilih 2 saat ditanya, atau pakai flag ini
sudo kenverse uninstall                # di node saja (daemon + CLI; data server tetap kecuali --purge-data)
```
Uninstall panel mencadangkan database + .env ke `~/kenverse-backup-<waktu>/` lebih dulu.
Opsi: `--keep-node`, `--purge-data`, `--purge-images`, `--no-backup`, `--yes` (tanpa tanya).

## Uninstall (bersih)
```bash
bash kenverse-install.sh --uninstall   # di server panel: pilih 2 saat ditanya, atau pakai flag ini
sudo kenverse uninstall                # di node saja (daemon + CLI; data server tetap kecuali --purge-data)
```
Uninstall panel mencadangkan database + .env ke `~/kenverse-backup-<waktu>/` lebih dulu.
Opsi: `--keep-node`, `--purge-data`, `--purge-images`, `--no-backup`, `--yes` (tanpa tanya).

## CLI
`kenverse status | logs [-f] | restart | update [installer.sh] | backup | doctor`

## Keamanan singkat
Container non-root, `cap_drop ALL`, `no-new-privileges`, rootfs read-only + tmpfs `/tmp`, network bridge per server,
batas CPU/RAM/PID, file manager terkunci ke direktori server (symlink keluar ditolak), argon2id, TOTP, CSRF,
rate limit, audit log. Lihat `docs/PROTOCOL.md` untuk kontrak panel ↔ daemon.

## Keterbatasan
Disk hanya soft limit (dipantau tiap 60 detik). Skema DB memakai `prisma db push` (tanpa riwayat migrasi).
Tahap 2 (belum ada): backup server, jadwal, subuser, SFTP, billing QRIS.
