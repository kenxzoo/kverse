# API kenverse (kompatibel Pterodactyl)

kenverse menyediakan dua API yang bentuknya sama dengan Pterodactyl, sehingga bot dan skrip yang dibuat untuk Pterodactyl bisa dipindahkan dengan mengganti domain, API key, dan ID.

| API | Base URL | Jenis key | Akses |
| --- | --- | --- | --- |
| Application | `https://<domain-panel>/api/application` | **PLTA** | Admin. Data seluruh panel. |
| Client | `https://<domain-panel>/api/client` | **PLTC** | Pelanggan. Hanya server milik pemilik key. |

## Autentikasi

```
Authorization: Bearer kenverse_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX
```

- Format token: `kenverse_` diikuti 32 karakter acak (huruf dan angka). Token asli hanya ditampilkan sekali saat dibuat; database hanya menyimpan SHA-256-nya.
- Key lama berawalan `kxverse_1.0` tidak lagi berlaku. Buat key baru di halaman Akun > API.
- PLTA hanya bisa dipakai oleh akun admin. Bila akun kehilangan hak admin, key PLTA ditolak.
- Izin per resource: `none`, `read`, atau `write`. Resource yang tidak dipilih dianggap `none`.

| Resource | Jenis | Level | Dipakai untuk |
| --- | --- | --- | --- |
| `servers` | PLTA | none, read, write | server (buat, lihat, hapus) |
| `nodes` | PLTA | none, read | node |
| `locations` | PLTA | none, read | lokasi |
| `nests` | PLTA | none, read | nest |
| `eggs` | PLTA | none, read | egg dalam nest |
| `users` | PLTA | none, read, write | pengguna |
| `servers` | PLTC | none, read | daftar dan detail server milik sendiri |
| `power` | PLTC | none, write | start, stop, restart, kill |

## ID dan identifier

- Semua ID di API adalah **angka** (`id`), sama seperti Pterodactyl. Ambil ID dari endpoint GET (`nests`, `eggs`, `locations`, `nodes`, `users`). ID di kenverse berbeda dengan ID di Pterodactyl lama, jadi konfigurasi bot harus diisi ulang.
- `uuid` berisi UUID internal kenverse.
- Server juga punya `identifier` (8 karakter hex). Client API memakai `identifier` di path.

## Endpoint Application (PLTA)

| Metode | Path | Keterangan |
| --- | --- | --- |
| GET | `/servers` | daftar seluruh server |
| GET | `/servers/{id}` | detail server |
| POST | `/servers` | buat server (lihat contoh di bawah) |
| DELETE | `/servers/{id}` | hapus server. `?force=true` menghapus data panel walau node offline. Balasan `204`. |
| GET | `/nodes`, `/nodes/{id}` | node beserta kapasitasnya (token node tidak pernah dikembalikan) |
| GET | `/locations`, `/locations/{id}` | lokasi |
| GET | `/nests`, `/nests/{id}` | nest |
| GET | `/nests/{id}/eggs`, `/nests/{id}/eggs/{eggId}` | egg dalam nest |
| GET | `/users`, `/users/{id}` | pengguna (password tidak pernah dikembalikan) |
| POST | `/users` | buat pengguna: `email`, `username`, `password`, `root_admin` |

### Membuat server

```bash
curl -X POST https://<domain-panel>/api/application/servers \
  -H "Authorization: Bearer kenverse_XXXX" -H "Content-Type: application/json" \
  -d '{
    "name": "bot-wa-1",
    "user": 2,
    "egg": 1,
    "environment": { "CMD_RUN": "npm start", "AUTO_UPDATE": "0" },
    "limits": { "memory": 1024, "swap": 0, "disk": 5120, "io": 500, "cpu": 100 },
    "feature_limits": { "databases": 0, "allocations": 1, "backups": 0 },
    "allocation": { "default": 3 }
  }'
```

- `user`, `egg`: ID angka pengguna dan egg.
- `allocation.default`: ID alokasi yang masih bebas. Atau pakai `deploy` untuk memilih otomatis:
  `"deploy": { "locations": [1], "dedicated_ip": false, "port_range": ["25565-25600"] }`.
- `environment`: nilai variabel egg. Variabel yang tidak disebut memakai default egg. Kunci yang bukan variabel egg diabaikan.
- `docker_image` dan `startup` opsional; hanya dipakai bila berbeda dari egg.
- Balasan `201` berisi objek server. Bila daemon node menolak atau offline, server dibatalkan dan alokasinya dikembalikan.

## Endpoint Client (PLTC)

| Metode | Path | Keterangan |
| --- | --- | --- |
| GET | `/` atau `/servers` | daftar server milik pemilik key |
| GET | `/servers/{identifier}` | detail satu server milik pemilik key (selain itu `404`) |
| POST | `/servers/{identifier}/power` | body `{"signal":"start"}`. Nilai: `start`, `stop`, `restart`, `kill`. Balasan `204`. |
| GET | `/account` | data akun pemilik key |

Server yang ditangguhkan hanya bisa di-`stop` dan di-`kill`.

## Format balasan

Objek tunggal:

```json
{ "object": "server", "attributes": { "id": 7, "identifier": "a1b2c3d4", "name": "bot-wa-1", "...": "..." } }
```

Daftar, dengan paginasi `?page=` dan `?per_page=` (default 50, maksimal 100):

```json
{ "object": "list", "data": [ { "object": "node", "attributes": { "id": 1, "...": "..." } } ],
  "meta": { "pagination": { "total": 1, "count": 1, "per_page": 50, "current_page": 1, "total_pages": 1, "links": {} } } }
```

Error, format Pterodactyl:

```json
{ "errors": [ { "code": "NotFoundHttpException", "status": "404", "detail": "Data yang diminta tidak ada di server ini." } ] }
```

| Status | Kode | Arti |
| --- | --- | --- |
| 401 | AuthenticationException | key tidak ada, salah format, atau sudah dicabut |
| 403 | AuthorizationException | izin key tidak cukup, atau server ditangguhkan |
| 404 | NotFoundHttpException | data tidak ada atau bukan milik key |
| 405 | MethodNotAllowedHttpException | metode tidak tersedia untuk endpoint ini |
| 422 | ValidationException | isi permintaan salah, kapasitas tidak cukup, atau alokasi sudah dipakai |
| 429 | TooManyRequestsHttpException | terlalu banyak permintaan |
| 503 | ServiceUnavailableException | node offline atau gateway tidak aktif |

## Perbedaan dari Pterodactyl

- `limits`: `memory`, `disk`, dan `cpu` bernilai `0` berarti tanpa batas, seperti Pterodactyl. `swap` `-1` berarti swap tanpa batas, `0` berarti tanpa swap. Nilai lain: memori minimal 64 MB, disk minimal 100 MB, CPU minimal 5 (100 = 1 core).
- `limits.io` dan `feature_limits` diterima tetapi belum dipakai.
- `deploy.dedicated_ip: true` belum didukung.
- Nama depan dan nama belakang pengguna diterima tetapi tidak disimpan.
- `start_on_completion` diterima; server tetap dipasang lewat daemon seperti biasa.
- Endpoint yang belum ada: build, startup, database, backup, transfer, dan file manager dari API.

## Batas permintaan

- Per IP: 300 permintaan per menit untuk seluruh `/api/application` dan `/api/client`.
- Per key: 120 permintaan per menit.
- Pemakaian key dicatat di log audit dengan `via: "api"` dan `ref` berisi ID key.
