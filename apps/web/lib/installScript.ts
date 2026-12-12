import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { env } from "./env";

export type Arch = "amd64" | "arm64";

const cache = new Map<Arch, { sha: string; buf: Buffer }>();

export async function daemonBinary(arch: Arch): Promise<{ sha: string; buf: Buffer } | null> {
  const hit = cache.get(arch);
  if (hit) return hit;
  try {
    const buf = await readFile(path.join(env().DAEMON_BIN_DIR, `kenverse-daemon-linux-${arch}`));
    if (buf.length < 100_000) return null;
    const v = { sha: createHash("sha256").update(buf).digest("hex"), buf };
    cache.set(arch, v);
    return v;
  } catch {
    return null;
  }
}

// CATATAN: jangan memakai backtick atau tanda dolar-kurung-kurawal di dalam skrip bash ini.
const TEMPLATE = String.raw`#!/usr/bin/env bash
# kenverse: pemasang node (dibuat otomatis oleh panel, berlaku satu kali)
set -euo pipefail
PANEL_URL='@@PANEL@@'
SHA_AMD64='@@SHA_AMD64@@'
SHA_ARM64='@@SHA_ARM64@@'

say() { printf '\033[36m[kenverse-node]\033[0m %s\n' "$*"; }
die() { printf '\033[31m[gagal]\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Jalankan sebagai root (gunakan sudo)."
command -v systemctl >/dev/null 2>&1 || die "systemd tidak ditemukan; node ini tidak didukung."
command -v curl >/dev/null 2>&1 || die "curl belum terpasang (apt install curl)."

case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64; WANT="$SHA_AMD64" ;;
  aarch64|arm64) ARCH=arm64; WANT="$SHA_ARM64" ;;
  *) die "Arsitektur $(uname -m) tidak didukung." ;;
esac
[ -n "$WANT" ] || die "Binary daemon untuk $ARCH tidak tersedia di panel (cek: kenverse doctor di server panel)."

if ! command -v docker >/dev/null 2>&1; then
  say "Docker belum ada, memasang lewat get.docker.com ..."
  curl -fsSL https://get.docker.com | sh
fi
systemctl enable --now docker >/dev/null 2>&1 || true
docker info >/dev/null 2>&1 || die "Docker daemon tidak berjalan."

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT
say "Mengunduh daemon ($ARCH) ..."
curl -fsSL "$PANEL_URL/api/install/daemon?arch=$ARCH" -o "$TMP"
GOT="$(sha256sum "$TMP" | cut -d' ' -f1)"
[ "$GOT" = "$WANT" ] || die "Checksum daemon tidak cocok. Pemasangan dibatalkan."
install -m 755 "$TMP" /usr/local/bin/kenverse-daemon

mkdir -p /etc/kenverse /var/lib/kenverse
umask 077
cat > /etc/kenverse/daemon.json <<'KVCONF'
@@CONFIG@@
KVCONF
chmod 600 /etc/kenverse/daemon.json
umask 022

if curl -fsSL "$PANEL_URL/kenverse-cli.sh" -o /usr/local/bin/kenverse.new; then
  install -m 755 /usr/local/bin/kenverse.new /usr/local/bin/kenverse
  rm -f /usr/local/bin/kenverse.new
fi

cat > /etc/systemd/system/kenverse-daemon.service <<'KVUNIT'
[Unit]
Description=kenverse daemon
After=network-online.target docker.service
Wants=network-online.target
Requires=docker.service

[Service]
ExecStart=/usr/local/bin/kenverse-daemon --config /etc/kenverse/daemon.json
Restart=always
RestartSec=5
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
KVUNIT

systemctl daemon-reload
systemctl enable kenverse-daemon >/dev/null 2>&1
systemctl restart kenverse-daemon
sleep 3
if systemctl is-active --quiet kenverse-daemon; then
  say "Daemon berjalan dan akan hidup lagi setelah reboot."
  say "Cek status: kenverse doctor   |   log: journalctl -u kenverse-daemon -f"
else
  die "Daemon gagal start. Lihat: journalctl -u kenverse-daemon -n 50"
fi
`;

export function buildNodeInstallScript(token: string, shas: { amd64: string; arm64: string }): string {
  const config = JSON.stringify({ panelUrl: env().origin, token, dataDir: "/var/lib/kenverse" }, null, 2);
  return TEMPLATE.replace("@@PANEL@@", env().origin)
    .replace("@@SHA_AMD64@@", shas.amd64)
    .replace("@@SHA_ARM64@@", shas.arm64)
    .replace("@@CONFIG@@", () => config);
}
