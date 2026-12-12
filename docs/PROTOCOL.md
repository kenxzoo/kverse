# Protokol kenverse (panel ↔ daemon)

Daemon yang MEMBUKA koneksi keluar. Node tidak butuh domain, TLS, atau port terbuka.

## Versi protokol
- Daemon mengirim `protocol` lewat `node.info`. Panel (`apps/web/lib/protocol.ts`, `PROTOCOL_VERSION`)
  dan daemon (`cmd/kenverse-daemon/rpc.go`, `protocolVersion`) harus memakai angka yang sama.
- Bila tidak sama, panel menolak operasi yang butuh fitur baru dengan kode `node_outdated`
  ("Node perlu diperbarui") dan meminta daemon dipasang ulang dari halaman Node.
- Versi saat ini: **3**. Setiap perubahan tipe atau format pesan menaikkan angka ini di kedua sisi.

## Koneksi
- Daemon → `wss://<panel>/ws/node`
- Header: `Authorization: Bearer <tokenId>.<secret>`
- Daemon menerima konfigurasi server lewat server.create/server.sync; panel selalu mengirim
  server.sync sebelum start/restart agar konfigurasi segar.
- Gateway mencari node via `tokenId`, lalu membandingkan SHA-256(secret) dengan
  `Node.tokenHash` secara constant-time. Token tidak pernah dicatat di log.
- Hanya satu koneksi aktif per node; koneksi baru menggantikan yang lama.
- Reconnect otomatis: backoff eksponensial 1s → 30s dengan jitter.
- Ping tiap 25 detik (batas idle WebSocket Cloudflare 100 detik).

## Frame (JSON, satu pesan per frame)
{ "id": "uuid", "type": "<jenis>", "data": { ... } }

Panel → Daemon (RPC, selalu dibalas dengan `res` ber-id sama atau `err`).
Balasan `err` membawa `message` (teks aman, tanpa path host) dan `code` (kode mesin).

| Tipe | Data | Balasan |
|---|---|---|
| `node.info` | — | `{version, protocol, features}` |
| `server.create`, `server.sync` | konfigurasi server | `ok` |
| `server.delete` | `{serverId}` | `ok` |
| `server.power` | `{serverId, action}` | `{ok}` |
| `server.command` | `{serverId, text}` | `{ok}` |
| `fs.list` | `{serverId, path}` | `{entries}` |
| `fs.read` | `{serverId, path}` | `{binary, content, data?, size?}` |
| `fs.write` | `{serverId, path, content}` | `{ok}` |
| `fs.mkdir` | `{serverId, path}` | `{ok}` |
| `fs.delete` | `{serverId, path}` | `{ok}` |
| `fs.rename` | `{serverId, path, to}` | `{ok}` |
| `fs.archive` | `{serverId, paths[], to}`; `to` berakhiran `.zip` atau `.tar.gz` | `{ok}` |
| `fs.extract` | `{serverId, path, to}`; `path` berakhiran `.zip`, `.tar`, `.tar.gz`, `.tgz` | `{ok, jobId, state: "running"}` |
| `fs.job` | `{serverId, jobId}` | `{jobId, state, files, dirs, skipped, bytes, code?, message?}` |
| `fs.jobCancel` | `{serverId, jobId}` | `{ok}` |
| `fs.upload` | `{serverId, path, offset, data (base64), last}` | `{ok}` |
| `console.subscribe` / `console.unsubscribe` | `{serverId}` | tanpa balasan (event `console.history`) |

`state` job: `running` | `done` | `failed` | `canceled`. Job disimpan di memori daemon selama 15 menit
setelah selesai, lalu dibuang. Job yang berjalan lebih dari 30 menit dihentikan otomatis.

Kode error (`code`) dipetakan panel ke pesan Indonesia di `apps/web/lib/errors.ts`:
`escape`, `denied`, `disk_full`, `too_large`, `is_dir`, `exists`, `archive_invalid`, `unsupported_format`,
`archive_bomb`, `canceled`, `not_found`, `permission`, `busy`, `timeout`, `invalid`, `unknown_request`,
`node_outdated`, `node_offline`, `internal`.

Daemon → Panel (event):
- hello {version, os, arch, dockerVersion}
- server.status {serverId, status}
- console.line {serverId, line}
- stats {serverId, cpu, memBytes, memLimit, netRx, netTx, diskBytes}
- console.history {serverId, lines}  (balasan console.subscribe)
- install.done {serverId, ok}

## Jalur Redis (supaya API Next.js dan gateway terpisah)
- `node:<id>:presence`      key + TTL 60s, dibarui gateway saat ada ping
- `rpc:node:<id>`           channel: API publish permintaan, gateway meneruskan ke daemon
- `rpc:reply:<requestId>`   channel balasan (timeout 15s; operasi ekstrak hanya memulai job, sehingga tidak kena timeout ini)
- `srv:<id>:stats`          key + TTL 45s: statistik terakhir (dibaca API untuk dashboard)
- `enroll:<sha256(kode)>`   token node terenkripsi untuk perintah pasang sekali pakai (TTL 15 menit)

Fan-out console/status/stats ke browser dilakukan LANGSUNG di memori gateway (satu instance),
bukan lewat Redis pub/sub.

## Browser → Gateway
- API panel menerbitkan JWT (HS256, umur 60 detik, claim: userId, serverId)
  lewat `POST /api/servers/:id/ws`.
- Browser terhubung ke `wss://<panel>/ws/client?token=<jwt>`.
- Gateway memverifikasi JWT dan Origin, lalu subscribe ke channel server tersebut.
