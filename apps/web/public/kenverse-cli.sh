#!/usr/bin/env bash
# kenverse CLI — status, logs, update, backup, restart, doctor
# Dipakai di server panel (docker compose) dan/atau di node (daemon systemd).
set -uo pipefail

KV_PANEL_DIR="${KENVERSE_DIR:-@@PANEL_DIR@@}"
KV_NODE_CONF="/etc/kenverse/daemon.json"

if [[ -t 1 ]]; then R=$'\033[31m'; G=$'\033[32m'; Y=$'\033[33m'; C=$'\033[36m'; Z=$'\033[0m'; else R=""; G=""; Y=""; C=""; Z=""; fi
say()  { printf '%s[kenverse]%s %s\n' "$C" "$Z" "$*"; }
die()  { printf '%s[gagal]%s %s\n' "$R" "$Z" "$*" >&2; exit 1; }

has_panel() { [[ -f "$KV_PANEL_DIR/docker-compose.yml" ]]; }
has_node()  { [[ -f "$KV_NODE_CONF" ]]; }
dc() { (cd "$KV_PANEL_DIR" && docker compose "$@"); }
envget() { { grep -E "^$1=" "$KV_PANEL_DIR/.env" 2>/dev/null || true; } | head -n 1 | cut -d= -f2-; }
node_conf_get() { sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" "$KV_NODE_CONF" | head -n 1; }
need_role() { has_panel || has_node || die "Tidak ada instalasi kenverse di mesin ini (panel: $KV_PANEL_DIR, node: $KV_NODE_CONF)."; }

usage() {
  cat <<USAGE
kenverse — alat bantu panel & node

  kenverse status                 ringkasan layanan dan node
  kenverse logs [layanan] [-f]    log (web|gateway|postgres|redis|caddy|cloudflared|daemon)
  kenverse restart [layanan]      restart semua atau satu layanan
  kenverse update [installer.sh]  bangun ulang & jalankan versi terbaru
  kenverse backup [folder]        cadangkan database + .env (berisi rahasia!)
  kenverse doctor                 periksa kesehatan; keluar kode 1 bila ada yang gagal
  kenverse uninstall [--purge-data] hapus node kenverse di mesin ini (daemon & CLI)
  kenverse version
USAGE
}

cmd_status() {
  need_role
  if has_panel; then
    say "Panel ($KV_PANEL_DIR)"
    dc ps
    nodes_report || true
  fi
  if has_node; then
    say "Node (daemon)"
    systemctl status kenverse-daemon --no-pager -n 5 2>/dev/null || echo "daemon tidak terpasang sebagai service"
  fi
}

nodes_report() {
  local rows id name on
  rows="$(dc exec -T postgres psql -U kenverse -d kenverse -Atc "select id || '|' || name from \"Node\" order by name" 2>/dev/null)" || return 1
  [[ -n "$rows" ]] || { echo "Belum ada node."; return 0; }
  while IFS='|' read -r id name; do
    on="$(dc exec -T redis redis-cli exists "node:$id:presence" 2>/dev/null | tr -d '\r\n')"
    if [[ "$on" == "1" ]]; then printf '  %s●%s %s online\n' "$G" "$Z" "$name"; else printf '  %s●%s %s offline\n' "$R" "$Z" "$name"; fi
  done <<<"$rows"
}

cmd_logs() {
  need_role
  local svc="" follow=()
  for a in "$@"; do case "$a" in -f|--follow) follow=(-f) ;; *) svc="$a" ;; esac; done
  if [[ "$svc" == "daemon" ]] || { ! has_panel && has_node; }; then
    journalctl -u kenverse-daemon -n 200 --no-pager "${follow[@]}"; return
  fi
  has_panel || die "Panel tidak ditemukan."
  if [[ -n "$svc" ]]; then dc logs --tail 200 "${follow[@]}" "$svc"; else dc logs --tail 100 "${follow[@]}" web gateway; fi
}

cmd_restart() {
  need_role
  local svc="${1:-}"
  if [[ "$svc" == "daemon" ]] || { ! has_panel && has_node; }; then
    sudo systemctl restart kenverse-daemon && say "daemon di-restart"; return
  fi
  if [[ -n "$svc" ]]; then dc restart "$svc"; else dc restart; fi
}

cmd_update() {
  need_role
  if has_panel; then
    if [[ -n "${1:-}" ]]; then
      [[ -f "$1" ]] || die "File installer tidak ditemukan: $1"
      say "Menjalankan installer baru (konfigurasi & .env dipertahankan)..."
      bash "$1" --dir "$KV_PANEL_DIR"
    else
      say "Membangun ulang dari sumber di $KV_PANEL_DIR ..."
      COMPOSE_PARALLEL_LIMIT=1 dc build && dc up -d && dc image prune -f >/dev/null 2>&1; docker builder prune -f >/dev/null 2>&1
      say "Selesai. Jalankan: kenverse doctor"
    fi
  fi
  if has_node; then
    local panel arch tmp want got
    panel="$(node_conf_get panelUrl)"
    case "$(uname -m)" in x86_64|amd64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; *) die "arsitektur tidak didukung" ;; esac
    tmp="$(mktemp)"; trap 'rm -f "$tmp"' RETURN
    say "Mengunduh daemon terbaru dari $panel ..."
    curl -fsSL -D "$tmp.h" "$panel/api/install/daemon?arch=$arch" -o "$tmp" || die "unduhan gagal"
    want="$(grep -i '^x-sha256:' "$tmp.h" | tr -d '\r' | awk '{print $2}')"; rm -f "$tmp.h"
    got="$(sha256sum "$tmp" | cut -d' ' -f1)"
    [[ -n "$want" && "$want" == "$got" ]] || die "checksum daemon tidak cocok"
    sudo install -m 755 "$tmp" /usr/local/bin/kenverse-daemon && sudo systemctl restart kenverse-daemon
    say "Daemon diperbarui."
  fi
}

cmd_backup() {
  has_panel || die "Backup hanya untuk server panel."
  local dir="${1:-$KV_PANEL_DIR/backups}" ts tmp out
  ts="$(date +%Y%m%d-%H%M%S)"; umask 077
  mkdir -p "$dir"; tmp="$(mktemp -d)"
  say "Mencadangkan database..."
  dc exec -T postgres pg_dump -U kenverse kenverse | gzip > "$tmp/db.sql.gz"
  [[ "${PIPESTATUS[0]}" -eq 0 ]] || { rm -rf "$tmp"; die "pg_dump gagal (apakah postgres berjalan?)"; }
  cp "$KV_PANEL_DIR/.env" "$tmp/env"
  out="$dir/kenverse-$ts.tar.gz"
  tar -czf "$out" -C "$tmp" . && chmod 600 "$out"; rm -rf "$tmp"
  say "Backup: $out"
  printf '%s[perhatian]%s arsip berisi .env (kunci enkripsi 2FA). Simpan di tempat aman. File server pelanggan ada di node (/var/lib/kenverse), bukan di sini.\n' "$Y" "$Z"
}

# ───────────── doctor ─────────────
PASS=0; FAIL=0; WARN=0
ok()   { printf '  %s✓%s %s\n' "$G" "$Z" "$*"; PASS=$((PASS+1)); }
bad()  { printf '  %s✗%s %s\n' "$R" "$Z" "$*"; FAIL=$((FAIL+1)); }
meh()  { printf '  %s!%s %s\n' "$Y" "$Z" "$*"; WARN=$((WARN+1)); }
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

doctor_common() {
  check "Docker daemon berjalan" docker info
  local free
  free="$(df -Pm / | awk 'NR==2{print $4}')"
  if [[ "${free:-0}" -ge 2048 ]]; then ok "Disk bebas ${free} MB"; else bad "Disk bebas tinggal ${free} MB (<2048)"; fi
}

doctor_panel() {
  say "Pemeriksaan panel ($KV_PANEL_DIR)"
  check "docker compose tersedia" docker compose version
  [[ -f "$KV_PANEL_DIR/.env" ]] || { bad ".env tidak ada"; return; }
  local perm; perm="$(stat -c %a "$KV_PANEL_DIR/.env" 2>/dev/null || echo ?)"
  if [[ "$perm" == "600" ]]; then ok ".env berizin 600"; else bad ".env berizin $perm (seharusnya 600)"; fi
  local k miss=""
  for k in POSTGRES_PASSWORD REDIS_PASSWORD AUTH_SECRET ENCRYPTION_KEY WS_JWT_SECRET; do [[ -n "$(envget "$k")" ]] || miss="$miss $k"; done
  if [[ -z "$miss" ]]; then ok "Semua secret terisi"; else bad "Secret kosong:$miss"; fi

  local running; running="$(dc ps --status running --services 2>/dev/null)"
  local svc
  for svc in postgres redis web gateway; do
    if grep -qx "$svc" <<<"$running"; then ok "Layanan $svc berjalan"; else bad "Layanan $svc TIDAK berjalan"; fi
  done
  check "PostgreSQL menerima koneksi" dc exec -T postgres pg_isready -U kenverse -d kenverse
  if [[ "$(dc exec -T redis redis-cli ping 2>/dev/null | tr -d '\r\n')" == "PONG" ]]; then ok "Redis menjawab PONG"; else bad "Redis tidak menjawab"; fi

  local wp gp wb; wp="$(envget WEB_PORT)"; gp="$(envget GATEWAY_PORT)"; wb="$(envget WEB_BIND)"
  wp="${wp:-3000}"; gp="${gp:-4000}"; wb="${wb:-127.0.0.1}"
  check "Web sehat (http://$wb:$wp/api/health)" curl -fsS --max-time 6 "http://$wb:$wp/api/health"
  check "Gateway sehat (http://$wb:$gp/healthz)" curl -fsS --max-time 6 "http://$wb:$gp/healthz"
  if command -v ss >/dev/null 2>&1; then
    check "Port $wp (web) mendengarkan" bash -c "ss -ltn | grep -q ':$wp '"
    check "Port $gp (gateway) mendengarkan" bash -c "ss -ltn | grep -q ':$gp '"
  fi
  case "$(envget COMPOSE_PROFILES)" in
    *tunnel*) if grep -qx cloudflared <<<"$running"; then ok "cloudflared berjalan"; else bad "cloudflared TIDAK berjalan (cek CF_TUNNEL_TOKEN)"; fi ;;
    *caddy*)  if grep -qx caddy <<<"$running"; then ok "Caddy berjalan"; else bad "Caddy TIDAK berjalan"; fi ;;
    *) meh "Mode tanpa proxy: pastikan Cloudflare Tunnel/reverse proxy host mengarah ke $wb:$wp dan $wb:$gp (/ws/*)" ;;
  esac
  local url; url="$(envget APP_URL)"
  if [[ -n "$url" ]]; then
    if curl -fsS --max-time 8 "$url/api/health" >/dev/null 2>&1; then ok "URL publik $url dapat dijangkau"; else meh "URL publik $url belum dapat dijangkau (DNS/tunnel?)"; fi
  fi
  if dc exec -T web sh -c 'test -s /app/daemon-bin/kenverse-daemon-linux-amd64 && test ! -f /app/daemon-bin/FAILED' >/dev/null 2>&1; then
    ok "Binary daemon tersedia di panel"
  else
    bad "Binary daemon TIDAK tersedia (build Go gagal). Lihat: kenverse logs web ; docker compose build web"
  fi
  local rows id name on
  rows="$(dc exec -T postgres psql -U kenverse -d kenverse -Atc "select id || '|' || name from \"Node\" order by name" 2>/dev/null)"
  if [[ -z "$rows" ]]; then meh "Belum ada node terdaftar"; else
    while IFS='|' read -r id name; do
      on="$(dc exec -T redis redis-cli exists "node:$id:presence" 2>/dev/null | tr -d '\r\n')"
      if [[ "$on" == "1" ]]; then ok "Node $name online"; else meh "Node $name offline"; fi
    done <<<"$rows"
  fi
}

doctor_node() {
  say "Pemeriksaan node ($KV_NODE_CONF)"
  check "Service kenverse-daemon aktif" systemctl is-active --quiet kenverse-daemon
  check "Service kenverse-daemon aktif saat boot" systemctl is-enabled --quiet kenverse-daemon
  local perm; perm="$(stat -c %a "$KV_NODE_CONF" 2>/dev/null || echo ?)"
  if [[ "$perm" == "600" ]]; then ok "daemon.json berizin 600"; else bad "daemon.json berizin $perm (seharusnya 600)"; fi
  local panel; panel="$(node_conf_get panelUrl)"
  if [[ -n "$panel" ]]; then
    check "Panel dapat dijangkau ($panel)" curl -fsS --max-time 8 "$panel/api/health"
  else bad "panelUrl tidak terbaca"; fi
  if journalctl -u kenverse-daemon -n 300 --no-pager 2>/dev/null | grep -q "terhubung ke panel"; then ok "Log daemon: pernah terhubung ke panel"; else meh "Log daemon belum menunjukkan koneksi ke panel"; fi
}

cmd_doctor() {
  need_role
  doctor_common
  has_panel && doctor_panel
  has_node && doctor_node
  echo
  printf '%s%d lulus%s, %s%d peringatan%s, %s%d gagal%s\n' "$G" "$PASS" "$Z" "$Y" "$WARN" "$Z" "$R" "$FAIL" "$Z"
  [[ "$FAIL" -eq 0 ]]
}

sweep_docker() {
  # hapus container & network berlabel $1 (sisa server game); aman bila docker tidak ada
  command -v docker >/dev/null 2>&1 || return 0
  local ids=""
  ids="$(docker ps -aq --filter "label=$1" 2>/dev/null)"
  if [[ -n "$ids" ]]; then printf '%s\n' "$ids" | xargs docker rm -f >/dev/null 2>&1; fi
  ids="$(docker network ls -q --filter "label=$1" 2>/dev/null)"
  if [[ -n "$ids" ]]; then printf '%s\n' "$ids" | xargs docker network rm >/dev/null 2>&1; fi
  return 0
}

cmd_uninstall() {
  # Hanya untuk node. Di server panel: pakai installer (bash kenverse-install.sh --uninstall).
  local purge_data=0 yes=0 a konf="" sudo_cmd=""
  for a in "$@"; do
    case "$a" in
      --purge-data) purge_data=1 ;;
      -y|--yes) yes=1 ;;
      *) die "opsi tidak dikenal: $a (pakai: --purge-data, --yes)" ;;
    esac
  done
  if has_panel; then
    die "Mesin ini adalah server panel. Uninstall dari folder installer: bash kenverse-install.sh --uninstall"
  fi
  has_node || die "Tidak ada node kenverse di mesin ini."
  [[ "$(id -u)" -ne 0 ]] && sudo_cmd="sudo"

  say "Akan menghapus node kenverse di mesin ini:"
  echo "  • service kenverse-daemon, /usr/local/bin/kenverse-daemon, /etc/kenverse"
  echo "  • container & network server game berlabel kenverse.managed"
  echo "  • CLI /usr/local/bin/kenverse"
  if [[ $purge_data -eq 1 ]]; then
    echo "  • DATA server di /var/lib/kenverse (TIDAK BISA DIKEMBALIKAN)"
  else
    echo "  • data server di /var/lib/kenverse TIDAK dihapus (tambahkan --purge-data bila ingin ikut dihapus)"
  fi
  if [[ $yes -ne 1 ]]; then
    [[ -t 0 ]] || die "Butuh konfirmasi. Jalankan di terminal interaktif, atau tambahkan --yes."
    read -r -p "Ketik HAPUS untuk melanjutkan: " konf || konf=""
    [[ "$konf" == "HAPUS" ]] || die "Dibatalkan. Tidak ada yang dihapus."
  fi

  $sudo_cmd systemctl disable --now kenverse-daemon >/dev/null 2>&1 || true
  $sudo_cmd rm -f /etc/systemd/system/kenverse-daemon.service
  $sudo_cmd systemctl daemon-reload >/dev/null 2>&1 || true
  sweep_docker "kenverse.managed=1"
  $sudo_cmd rm -f /usr/local/bin/kenverse-daemon
  $sudo_cmd rm -rf /etc/kenverse
  if [[ $purge_data -eq 1 ]]; then
    $sudo_cmd rm -rf /var/lib/kenverse
  elif [[ -d /var/lib/kenverse ]]; then
    say "File server tetap di /var/lib/kenverse (hapus manual bila tidak perlu: sudo rm -rf /var/lib/kenverse)"
  fi
  say "Node kenverse dihapus."
  # CLI dihapus terakhir; file ini sudah terbaca penuh sehingga aman dihapus saat berjalan
  $sudo_cmd rm -f /usr/local/bin/kenverse
  return 0
}

case "${1:-help}" in
  status) shift; cmd_status "$@" ;;
  logs) shift; cmd_logs "$@" ;;
  restart) shift; cmd_restart "$@" ;;
  update) shift; cmd_update "$@" ;;
  backup) shift; cmd_backup "$@" ;;
  doctor) shift; cmd_doctor "$@" ;;
  uninstall) shift; cmd_uninstall "$@" ;;
  version|--version) echo "kenverse 0.1.0" ;;
  help|-h|--help) usage ;;
  *) usage; exit 1 ;;
esac
