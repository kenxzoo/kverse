# Changelog

## v0.3.21

### Diperbaiki
- **Install ulang tidak perlu update daemon.** Install ulang sekarang memakai perintah daemon yang sudah ada (hapus, lalu buat ulang dari konfigurasi). Node yang daemonnya belum diperbarui tidak lagi menampilkan "Node perlu diperbarui".
- **Tangguhkan jelas dan konsisten.** Server yang ditangguhkan tidak bisa dinyalakan siapa pun, termasuk admin. Tombol Mulai dan Mulai ulang nonaktif, dan halaman server menampilkan penjelasan. Hentikan dan Paksa berhenti tetap bisa dipakai.

### Ditambahkan
- **Toggle "Server saya / Semua pengguna" (admin)** di dashboard. Pilihan disimpan di browser.
- **Kartu server 3D.** Kartu miring mengikuti kursor di desktop. Di layar sentuh dan saat reduced-motion, kartu tampil datar.
- Kartu dan halaman server menampilkan label "Ditangguhkan".

### Belum
- Redesign UI 3D secara menyeluruh belum selesai. Perubahan di v0.3.21 baru kartu server dan transisi halaman.
- Install ulang dan tangguhkan belum diuji terhadap daemon yang sedang berjalan.

## v0.3.20

### Ditambahkan
- **Install ulang server.** Pemilik server dan admin bisa menjalankan install ulang dari toolbar server. Konfirmasi dua langkah (klik sekali, lalu klik lagi dalam 4 detik). Semua file server dihapus lebih dulu, sama seperti Pterodactyl.
- **Tangguhkan / aktifkan server (admin).** Tombol di toolbar server dan di daftar server admin. Server yang ditangguhkan dimatikan dan tidak bisa dinyalakan oleh pengguna biasa.
- **Transisi 3D halaman.** Setiap pindah halaman, konten masuk dengan efek miring 3D dan membesar. Dimatikan otomatis jika pengguna mengaktifkan reduced-motion.

### Diperbaiki
- Konten halaman tidak lagi muncul dengan posisi bergeser saat pindah halaman (transisi memakai `transform`, bukan sekadar posisi).

### Verifikasi
- Tes Go `wipeDir` (2 tes) dan tes API papi-core dan apikey-core (23 tes) lulus.
- Pemeriksaan tumpang-tindih dan keluar-batas di HP, tablet, laptop, dan desktop untuk halaman dashboard, server, dan daftar server admin.
- Pemanggilan API install ulang dan tangguhkan belum diuji ke daemon hidup.

## v0.3.19

### Diperbaiki
- **Tombol mulai/ulang/hentikan saat loading.** Sebelumnya ikon spinner dan ikon tombol tampil bersamaan dan saling menimpa (terlihat di kartu server yang mati). Sekarang saat loading hanya spinner yang tampil, dan `aria-busy` diberikan.

### Verifikasi
- Pemeriksaan tumpang-tindih dan keluar-batas di HP 360/390, tablet 768, laptop 1366, dan desktop 1440 untuk dashboard, server, node, lokasi, egg, pengguna, audit, dan API key: tidak ada tombol yang bertumpuk. Teks yang keluar dari kartu di halaman Egg sudah diperbaiki.
- Tes API: 23 tes lulus.

## v0.3.18

### Diperbaiki
- **ID tidak terpotong.** ID angka di halaman Egg, Lokasi, dan Node sebelumnya tertutup teks yang terpotong (`...`). Sekarang ID ditampilkan di baris sendiri: ID nest di judul grup, ID egg di setiap kartu egg, ID lokasi di bawah nama, dan ID node di bawah nama node.

## v0.3.17

### Diubah
- **ID angka ditampilkan di UI.** Halaman Egg (ID egg dan nest), Lokasi, dan Node sekarang menampilkan `ID` yang dipakai API, misalnya untuk `PTERO_NEST_ID`, `PTERO_EGG_ID`, dan `PTERO_LOCATION_ID` di bot.

### Verifikasi
- Tes API: 23 tes lulus.
- Pemeriksaan tampilan belum dijalankan untuk halaman admin ini.

## v0.3.16

### Diubah
- **Teks error API dibuat seperti Pterodactyl (bahasa Inggris)**, sesuai dokumentasi error Pterodactyl. Kode status dan nama error tidak berubah.
  - 404: `The requested resource does not exist on the system.`
  - 400 JSON rusak: `The JSON data passed in the request appears to be malformed: Syntax error`
  - 401: `Access to this endpoint must include an Authorization header.` dan `The provided API key is invalid.`
  - 403: `You do not have permission to access this resource.`
  - 429: `Too many requests`
  - 405 dan 413 juga diterjemahkan.
- Pesan validasi rinci (misalnya `limits.memory: ...`) masih bahasa Indonesia.

### Catatan
- ID kenverse tetap dibuat sendiri dan berbeda dari ID Pterodactyl. Bot sebaiknya mengambil ID berdasarkan nama, misalnya dengan `kenverse-ids.js`.

### Verifikasi
- Tes API: 23 tes lulus.
- Helper `kenverse-ids.js`: tes dengan fetch palsu lulus. Belum diuji dengan bot sungguhan.

## v0.3.15

### Diperbaiki
- **Server dengan CPU di atas jumlah core host tidak bisa dijalankan.** Daemon memakai `NanoCpus` Docker, yang hanya menerima 0,01 sampai 2,00 CPU. Sekarang memakai `CpuQuota` seperti Pterodactyl (100 = 1 core, 0 = tanpa batas), jadi nilai seperti 987% diterima.
- Catatan: nilai yang sudah tersimpan (misalnya 987%) tidak diubah otomatis. Periksa di Pengaturan server.

### Perlu dilakukan setelah pemasangan
- Panel: pasang v0.3.15 seperti biasa.
- Setiap node: jalankan `sudo kenverse update` agar daemon yang baru terpasang. Tanpa itu, server di node lama tetap memakai aturan CPU yang lama.

### Verifikasi
- Tes daemon Go: `go vet` dan `go test` lulus, termasuk tes baru pemetaan CpuQuota.
- Belum diuji dengan container sungguhan di node.

## v0.3.14

### Diperbaiki
- **Batas 0 sekarang berarti tanpa batas, seperti Pterodactyl.** Sebelumnya form dan API menolak 0 untuk RAM, CPU, dan disk, jadi server tanpa batas tidak bisa dibuat.
  - RAM, CPU, dan disk bernilai 0 = tanpa batas. Di Docker, memori dan CPU tanpa batas; disk adalah batas lunak dan 0 melewatinya.
  - Swap: `-1` = swap tanpa batas, `0` = tanpa swap. Bila RAM tanpa batas, swap terbatas tidak bisa dipasang di Docker, jadi hanya `-1` yang diterapkan.
  - Form buat server dan pengaturan server menampilkan petunjuk "0 = tanpa batas" dan tidak lagi memblokir 0.
  - Nilai 0 tampil sebagai "Tanpa batas" di daftar server, dashboard, konsol, dan pengaturan. Bar penggunaan tidak lagi dibagi nol.
- Dokumentasi API (`docs/API.md`) ikut diperbarui.

### Catatan
- Server tanpa batas tetap tidak memakai kapasitas node (dihitung 0 MB), sama seperti Pterodactyl. Total RAM di dashboard tidak menghitung server tanpa batas.

### Verifikasi
- Tes API: 23 tes lulus, termasuk aturan 0 dan swap -1.
- Tes daemon Go: `go vet` dan `go test` lulus, termasuk tes baru pemetaan MemorySwap.
- Pemeriksaan tampilan otomatis (360 sampai 1440 px) untuk dashboard, buat server, detail server, dan daftar server: tidak ada tumpang tindih. Data contoh tidak punya batas 0, jadi tampilan "Tanpa batas" belum dilihat langsung.
- Belum diuji di panel dengan node sungguhan. Cek setelah pemasangan: buat server dengan RAM 0, lalu `docker inspect` harus menunjukkan Memory 0 dan NanoCpus 0.

## v0.3.13

### Diperbaiki
- **Tampilan di HP dan laptop**: beberapa elemen saling tumpuk atau keluar dari kotaknya. Penyebab utamanya: grid dengan `md:grid-cols-N` tanpa `grid-cols-1` di layar kecil, dan baris tombol tanpa `flex-wrap`.
  - Kartu dashboard, lokasi, egg, dan pengaturan kini satu kolom di HP (tidak lagi melebar sampai 448-627 px di layar 390 px).
  - Tombol daya server (Start, Stop, Restart, Kill) turun ke baris berikutnya bila tidak muat.
  - Header konsol server: teks awalan tidak lagi menimpa status.
  - Tab (Dashboard, Akun, Admin, dll.) bisa digeser ke samping di layar sempit, bukan dipotong.
  - Teks kode panjang (token, URL) di halaman API Key dipecah agar tidak melewati kotak.
- Teks lama "API v1" di halaman API Key diganti sesuai API kompatibel Pterodactyl.

### Catatan
- Tabel admin (server, pengguna, audit, port node) tetap digeser ke samping di HP. Ini disengaja untuk saat ini; tampilan kartu di HP bisa menyusul.

### Verifikasi
- Pemeriksaan otomatis dengan Playwright pada lebar 360, 390, 768, 1366, dan 1440 px memakai data contoh: tidak ada tombol yang menumpuk, tidak ada elemen yang keluar dari kotaknya, dan modal (Buat API key, Hapus lokasi, Hapus egg, Hapus pengguna, drawer menu) tampil benar.
- Belum diuji pada panel yang berjalan dengan data sungguhan. Periksa di HP dan laptop setelah pemasangan.

## v0.3.12

### Diperbaiki
- **Bot dan skrip yang dibuat untuk Pterodactyl sekarang bisa memakai kenverse tanpa perubahan bentuk permintaan.** Sebelumnya API kenverse ada di `/api/v1/*` dengan format sendiri, sehingga `POST /api/application/servers` menghasilkan `HTTP 404`.

### Perubahan
- API baru `/api/application/*` (PLTA) dan `/api/client/*` (PLTC), dengan path, envelope, format error, dan ID angka seperti Pterodactyl.
- Format token: `kenverse_` + 32 karakter. Key `kxverse_1.0` lama tidak berlaku lagi; buat key baru di halaman Akun > API.
- Setiap model utama punya ID angka (`extId`) yang dipakai API. UUID tetap dikirim sebagai `uuid`, dan UI internal tidak berubah.
- Izin baru `nests` (PLTA). `servers` PLTA kini bisa ditulis: buat dan hapus server.
- Buat server lewat `POST /api/application/servers` dengan `allocation.default` atau `deploy` (pilih node dan port otomatis), `environment`, `limits`, `docker_image`, dan `startup`.
- Endpoint `/api/v1` dihapus.

### Keputusan yang diambil
- Limits bernilai 0 (tanpa batas) ditolak, karena kenverse belum punya batas tak terhingga. Pesan error menyebut nilai minimum.
- Token dan ID lama tidak dipindahkan otomatis. Pengguna membuat key baru dan mengisi ulang ID di konfigurasi bot dari endpoint GET.
- ID angka ditambahkan sebagai kolom baru (`extId`, autoincrement) dan tidak menggantikan UUID.

### Verifikasi
- Tes murni (token, izin, paginasi, rentang port, pemilihan node untuk `deploy`, batas limits): 23/23 lulus dengan `node --experimental-strip-types --test`.
- Belum dijalankan di lingkungan pembuatan ini: `prisma validate` dan `db push`, `next build`, serta panggilan API ke panel yang berjalan. Perlu diuji di VPS setelah pemasangan.

## v0.3.11

### Diperbaiki
- **Pemasangan di VPS baru tidak lagi berhenti di pengecekan kebutuhan.** Sebelumnya installer hanya memberi daftar yang kurang (git, docker, dst.) lalu keluar. Sekarang, di Debian/Ubuntu, installer menawarkan pemasangan otomatis dengan konfirmasi `[Y/n]`.

### Perubahan
- Git, curl, dan openssl dipasang lewat `apt-get`.
- Docker + compose v2 dipasang lewat `get.docker.com`. Daemon Docker dinyalakan dengan `systemctl enable --now docker` bila belum jalan.
- Tanpa terminal interaktif, installer berhenti dan menampilkan petunjuk. Jalankan ulang dengan `--yes` untuk pemasangan otomatis.
- Di sistem selain Debian/Ubuntu, installer tidak mencoba memasang apa pun dan hanya menampilkan petunjuk manual.

### Keputusan yang diambil
- Pemasangan otomatis tetap meminta konfirmasi di terminal, karena memasang Docker mengubah server. `--yes` adalah persetujuan eksplisit.
- Docker dipasang lewat `get.docker.com` (skrip resmi Docker), bukan paket distro, supaya compose v2 ikut terpasang.

### Verifikasi
- Blok pengecekan kebutuhan diuji dengan `apt-get`, `curl`, `docker`, dan `systemctl` palsu di 7 skenario (13 pemeriksaan): semua ada, tanpa TTY tanpa `--yes`, `--yes` dengan pemasangan, tanpa apt, daemon mati, compose hilang, dan prompt y/n lewat terminal semu.
- Belum diuji di VPS sungguhan. `get.docker.com` belum dijalankan di Debian 13 (trixie).

## v0.3.10

### Diperbaiki
- **Egg Node.js (Bot WhatsApp) sekarang berperilaku seperti Pterodactyl untuk bot Node.js.** Sebelumnya perintah start selalu `node <File utama>` (default `index.js`), sehingga bot yang dijalankan lewat `npm start` gagal dengan `Cannot find module`.

### Perubahan
- Perintah start memakai variabel `CMD_RUN` (default `npm start`), seperti `CMD_RUN` di egg Pterodactyl. Variabel `MAIN_FILE` tidak dipakai lagi.
- `npm install` dijalankan setiap start bila ada `package.json`, bukan hanya saat `node_modules` belum ada.
- Variabel baru: `AUTO_UPDATE` (git pull), `NODE_PACKAGES` dan `UNNODE_PACKAGES` (install/hapus paket), `CUSTOM_ENVIRONMENT_VARIABLES` (format `KEY=nilai;KEY2=nilai`).
- Skrip install membuat `package.json` placeholder dengan `start`, sehingga egg baru langsung bisa jalan. File `index.js` yang sudah ada tidak ditimpa.

### Keputusan yang diambil
- Image tetap `node:20-bookworm-slim`. Image ini tidak punya git, jadi `AUTO_UPDATE=1` hanya menampilkan pesan dan tidak error. Untuk git pull sungguhan, pakai image dengan git (mis. `ghcr.io/parkervcp/yolks:nodejs_20`), tetapi itu belum diuji.
- `CUSTOM_ENVIRONMENT_VARIABLES` dimasukkan dengan `export "$line"` yang dikutip, sehingga `$()` di nilai tidak dieksekusi. Spasi di tepi tiap pasangan dibuang, spasi di dalam nilai dipertahankan.
- Egg yang sudah terpasang tidak berubah otomatis (seed bersifat idempoten). Ganti perintah start di egg lewat panel admin.

### Verifikasi
- Skrip startup dan skrip install dijalankan dengan `/bin/sh` (dash) dan `npm`/`node`/`git` palsu: 17 pemeriksaan (default, env dengan `$()`, auto-update dengan dan tanpa git, paket, CMD_RUN custom, tanpa package.json, variabel kosong, placeholder install, regex variabel).
- Belum diuji di Docker sungguhan dan belum lewat `next build`.

## v0.3.9

### Diperbaiki
- **Build image gagal pada pemasangan ulang.** Schema Prisma sempat berisi model `Nest` dan kolom `Egg.nestId`/`author` dua kali, sehingga `prisma generate` menolak schema saat `docker compose build`. Penyebabnya: langkah build menyuntik ulang definisi yang sudah ada di sumber. Sekarang langkah itu hanya berjalan bila definisinya belum ada.
- Uninstall v0.3.8 sudah terbukti menghapus panel lama di server uji (container, volume, image, dan folder). Tidak ada perubahan pada alur uninstall di v0.3.9.

### Verifikasi
- Schema hasil build: 17 model/enum, tanpa model atau field ganda, relasi konsisten. Diperiksa dengan skrip sederhana.
- Prisma CLI tidak tersedia di sandbox, jadi `prisma generate` dan `next build` belum dijalankan. Pemasangan ulang di server tetap perlu dicoba.

## v0.3.8

### Diperbaiki
- **Uninstall sekarang benar-benar menghapus panel.** Sebelumnya, bila folder panel tidak berada di lokasi bawaan (dipasang dari folder lain, atau folder sudah dipindah), installer tidak menemukannya. Penghapusan panel dilewati tanpa peringatan, lalu tetap tertulis "Uninstall selesai", sehingga container panel tetap berjalan.

### Perubahan
- Panel dicari di folder kerja, folder installer, `~/kenverse*`, lalu dari label container Docker (`com.docker.compose.project.working_dir`).
- Container, volume, dan network berlabel `com.docker.compose.project=kenverse` selalu dibersihkan, walaupun folder panel tidak ditemukan.
- Folder proyek hanya dihapus bila tidak ada sisa container atau volume panel.
- Bila Docker tidak bisa diakses dari akun ini, folder tidak dihapus dan installer menyarankan `sudo bash kenverse-install.sh --uninstall`.
- Pesan akhir jujur: "Uninstall selesai" hanya tampil bila tidak ada sisa. Bila ada, setiap sisa dicetak dengan peringatan.

### Keputusan yang diambil
- Folder tidak dihapus selama container masih ada. Container yang kehilangan folder compose tidak bisa dikelola lagi.
- Container server (`kenverse.managed=1`) yang gagal dihapus dilaporkan, tidak dibiarkan diam-diam.

### Verifikasi
- Diuji dengan Docker palsu di 8 skenario (13 pemeriksaan): lokasi panel dipindah, folder sudah hilang, `compose down` gagal, container gagal dihapus, Docker tidak bisa diakses, lokasi bawaan, dan tidak ada instalasi. Installer v0.3.7 pada skenario pemindahan terbukti gagal menghapus panel.
- Belum diuji dengan Docker sungguhan. Uji di server sebelum dipakai untuk produksi.

## v0.3.7

### Baru
- **API key dengan dua jenis, mirip Pterodactyl:**
  - **PLTA** (application): untuk admin. Akses ke data seluruh panel (`/api/v1/application/*`).
  - **PLTC** (client): untuk pelanggan. Akses hanya ke server milik pemilik key (`/api/v1/client/*`).
- Izin per resource dengan nilai `none`, `read`, atau `write`. Hanya level yang relevan per resource yang bisa dipilih.
- Format token: `kxverse_1.0` + 32 karakter acak. Token ditampilkan sekali saat dibuat, dan database hanya menyimpan SHA-256-nya.
- Halaman **Akun → API Key** untuk membuat, melihat, dan mencabut key. Dokumentasi di `docs/API.md`.
- Endpoint awal: `GET application/servers|nodes|locations|eggs|users`, `POST application/users`, `GET client/servers`, `GET client/servers/{id}`, `POST client/servers/{id}/power`.
- Skema: tabel `ApiKey` dan enum `ApiKeyKind`. Tabel dibuat otomatis oleh `prisma db push` saat migrate berjalan.

### Keputusan yang diambil (tidak ditentukan spesifikasi)
- **Format:** `kxverse_1.0` + 32 karakter base62 (sekitar 190 bit acak), mengikuti format yang diminta. Jenis key (PLTA/PLTC) disimpan di database, bukan di token.
- **Tanpa kedaluwarsa:** key berlaku sampai dicabut. Bisa ditambahkan kemudian bila diperlukan.
- **PLTA hanya untuk admin.** Bila admin kehilangan hak admin, key PLTA-nya langsung ditolak.
- **PLTC selalu dibatasi ke server milik pemilik key**, termasuk untuk admin. Dengan begitu key pelanggan tidak bisa menyentuh server pelanggan lain.
- **Izin per resource hanya memakai level yang benar-benar didukung.** `servers` (PLTA) hanya `none`/`read` karena belum ada endpoint tulis server; `power` (PLTC) hanya `none`/`write`. Level lain tidak ditawarkan supaya tidak menyesatkan.
- **Batas:** 20 key aktif per akun, 300 permintaan per menit per IP untuk `/api/v1`, dan 120 per menit per key.
- **Cek Origin dan CSRF dilewati** hanya untuk `/api/v1`, karena autentikasinya memakai Bearer token, bukan cookie. Rute panel lainnya tidak berubah.
- **lastUsedAt** ditulis paling sering sekali per menit agar tidak membebani database.
- **Tidak mencakup:** tulis server dari API (buat, hapus, ubah), console, dan file lewat API. Endpoint ini bisa ditambahkan dengan pola yang sama.

## v0.3.6

### Perbaikan
- **Password admin "benar tapi dibilang salah".** Penyebab: installer yang dijalankan ulang (atau dengan `--reconfigure`) tetap meminta password baru, tetapi akun admin sudah ada dari instalasi sebelumnya. Password yang baru diketik dibuang diam-diam, sehingga login tetap memakai password lama. Sekarang installer memberi tahu dengan jelas bahwa password baru tidak dipakai, dan menanyakan apakah password akun yang ada mau diganti.
- Password baru tidak lagi diabaikan tanpa pesan. Saat akun admin sudah ada, installer menanyakan persetujuan (y/n) sebelum mengganti password.
- Installer memberi tahu bila akun admin sudah dibuat sebelumnya dan password tidak diubah, beserta cara menggantinya.

### Baru
- **Tampil/sembunyi password di installer.** Sebelum mengetik password, installer menanyakan "Tampilkan password saat diketik? [y/N]". Default sembunyi. Berlaku untuk password dan ulangi password.
- **`bash kenverse-install.sh --reset-admin-password`**: mengganti password akun admin yang sudah ada pada panel yang terpasang. Semua sesi login akun tersebut dicabut dan lockout dibersihkan. Skrip: `apps/web/scripts/reset-admin.mjs`.

### Keputusan yang diambil (tidak ditentukan spesifikasi)
- **Tidak ada penggantian otomatis tanpa terminal.** Bila akun admin sudah ada dan installer berjalan tanpa terminal, password tidak diganti. Penggantian harus lewat `--reset-admin-password` atau dengan menjawab y saat ditanya.
- **Pengguna yang diganti hanya role ADMIN.** Akun pelanggan tidak bisa diganti lewat installer.
- **Default prompt tampil/sembunyi: sembunyi.** Pilihan y hanya untuk sesi input password tersebut.
- **Sesi dicabut saat ganti password.** Semua sesi login akun tersebut dihapus, sehingga perangkat lain harus login ulang.
- **Versi 0.3.6 (bukan 0.4.0).** Ini perbaikan dari 0.3.5. Spesifikasi besar v0.4.0 belum dikerjakan.

## v0.3.5

### Perbaikan
- **Ekstrak gagal dengan "jenis permintaan tidak dikenali: fs.extract".** Penyebabnya daemon di node yang belum
  diperbarui (belum mengenal `fs.extract`), sementara panel sudah baru. Sekarang panel memeriksa versi protokol node
  sebelum ekstrak; bila tidak cocok, pesan yang muncul "Node perlu diperbarui" dengan langkah yang jelas.
- Klik arsip langsung membuka dialog Ekstrak. Sebelumnya muncul toast "Arsip terlalu besar untuk dibuka. Gunakan Ekstrak." berulang kali.
- Toast: pesan yang sama tidak diulang selagi masih tampil, maksimal 3 toast bersamaan, dan semuanya hilang otomatis dengan durasi konsisten.
- Tombol Simpan dialog ekstrak tampil loading dan nonaktif selama proses. Setelah selesai muncul toast dengan jumlah file, lalu daftar file dimuat ulang.
- Tata letak: sidebar dan topbar tetap di tempat saat halaman di-scroll; hanya konten utama yang di-scroll. Judul halaman tidak lagi terpotong.
- Kartu server menampilkan "· j": itu nama node yang diisi saat membuat node, bukan kesalahan render. Label kini "Node: <nama>".
- Server yang mati menampilkan "—" untuk CPU, RAM, dan jaringan, bukan nilai sisa dari statistik terakhir.
- Satuan memori seragam: satu formatter untuk pemakaian dan batas (mis. "988 KB" dan "1 MB" tidak lagi dicampur).
- Grafik live dengan satu sampel menampilkan keadaan kosong ("Mengumpulkan data…") sampai ada dua sampel.
- Istilah antarmuka seragam dalam bahasa Indonesia: Mulai, Mulai ulang, Hentikan, Paksa berhenti, Konsol.

### Baru
- Ekstrak `.zip`, `.tar`, `.tar.gz`, `.tgz` sebagai job latar belakang dengan progres dan tombol Batalkan.
  Aman dari zip-slip, symlink tidak diikuti, batas jumlah file dan total byte dapat diatur, deteksi zip bomb, kuota disk dihormati.
- Kompres ke `.zip` atau `.tar.gz` (menggantikan "Arsipkan").
- Aksi massal di file manager: hapus, pindah, kompres. Hapus meminta konfirmasi.
- Pemetaan error terpusat: satu format error API dan satu pemeta pesan (`apps/web/lib/errors.ts`).
- Protokol: `node.info`, `fs.archive`, `fs.extract`, `fs.job`, `fs.jobCancel`. Balasan error membawa `code`.
- Aksesibilitas: aria-label untuk ikon, Esc menutup dialog, fokus pindah ke input saat dialog dibuka.
- Tes: ekstrak (zip normal, zip-slip, zip bomb, batas byte, batas file, kuota, timpa, arsip rusak, format tak didukung, batal),
  kompres (round-trip), job (selesai, batal), dan antrean toast.

### Keputusan yang diambil (tidak ditentukan spesifikasi)
- **Protokol dinaikkan ke 3.** Node dengan daemon versi lama tidak diproses otomatis; panel menampilkan "Node perlu diperbarui".
- **Batas default ekstrak:** 50.000 entri dan 4 GiB total byte per arsip. Dapat diubah di `daemon.json` (`extractMaxFiles`, `extractMaxBytes`). Nilai 0 memakai default.
- **Rasio zip bomb:** file lebih dari 16 MiB dengan rasio kompresi lebih dari 500 ditolak sebelum ada yang ditulis.
- **Job ekstrak:** timeout 30 menit; hasil disimpan 15 menit setelah selesai; maksimal 4 job aktif per node.
- **Batal:** file yang sudah terekstrak tidak dihapus.
- **Folder tujuan ekstrak:** kosong berarti root server. Nama default folder = nama arsip tanpa ekstensi.
- **Symlink di arsip:** dilewati dan dihitung sebagai "dilewati" (tidak dibuat).
- **Kompres:** symlink tidak diikuti; hanya `.zip` dan `.tar.gz` yang didukung.
- **Istilah:** CPU, RAM, dan Disk tetap dipertahankan sebagai singkatan teknis.

## v0.3.4
- Token CSRF tidak lagi basi setelah login ulang: klien menyegarkan token dari `/api/auth/me` lalu mengulang aksi sekali.

## v0.3.3
- Ekstrak arsip pertama kali (`fs.extract` di daemon), tombol Ekstrak, batas 2 MB untuk pratinjau file dicek di browser.
- Tombol Naik tidak lagi terpotong.

## v0.3.2
- Migrasi gagal `P1000 Authentication failed`: installer menyamakan password role database dengan `.env` sebelum migrasi (`ALTER USER`). Data tidak dihapus.

## v0.3.1
- Healthcheck Redis memeriksa balasan `PONG`. Postgres dan Redis punya `start_period` 20 detik.
- Installer memulihkan stack otomatis bila postgres atau redis tidak sehat (diagnosis, hapus, nyalakan ulang).

## v0.3
- Tema neon, file manager dasar, uninstall bersih, egg import dari JSON Pterodactyl.
