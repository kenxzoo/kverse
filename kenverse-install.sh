#!/usr/bin/env bash
# kenverse-install.sh — pasang, perbarui, atau uninstall kenverse
# Aman diulang: file yang berubah dicadangkan, .env tidak pernah ditimpa.
#
# Pemakaian (interaktif):
#   bash kenverse-install.sh                 (tanya: pasang atau uninstall)
#   bash kenverse-install.sh --uninstall     (hapus bersih panel + node + CLI)
# Non-interaktif (otomasi):
#   KENVERSE_ADMIN_PASSWORD='...' [KENVERSE_CF_TUNNEL_TOKEN='...'] \
#   bash kenverse-install.sh --mode caddy|tunnel|none --domain panel.contoh.com \
#        --admin-email a@contoh.com --admin-user admin --yes
# Password & token TIDAK diterima lewat argumen (terlihat di `ps`), hanya lewat env/prompt.
set -euo pipefail

STAGE="FINAL"
ROOT="${KENVERSE_DIR:-$PWD/kenverse}"
SKIP_NPM=0
OPT_MODE=""; OPT_DOMAIN=""; OPT_EMAIL=""; OPT_USER=""; OPT_YES=0; OPT_RECONF=0; NO_START=0
OPT_ACTION=""; OPT_KEEP_NODE=0; OPT_DATA=0; OPT_IMAGES=0; OPT_BACKUP=1

# ───────────── Tampilan ─────────────
if [[ -t 1 ]]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'; C_CYN=$'\033[36m'; C_OFF=$'\033[0m'
else
  C_RED=""; C_GRN=""; C_YEL=""; C_CYN=""; C_OFF=""
fi
info() { printf '%s[kenverse]%s %s\n' "$C_CYN" "$C_OFF" "$*"; }
ok()   { printf '%s[ ok ]%s %s\n' "$C_GRN" "$C_OFF" "$*"; }
warn() { printf '%s[warn]%s %s\n' "$C_YEL" "$C_OFF" "$*"; }
die()  { printf '%s[gagal]%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; exit 1; }

# ───────────── Argumen ─────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) [[ $# -ge 2 ]] || die "--dir butuh nilai"; ROOT="$2"; shift 2 ;;
    --skip-npm) SKIP_NPM=1; shift ;; # dipertahankan demi kompatibilitas (tidak lagi dipakai)
    --no-start) NO_START=1; shift ;;
    --mode)        [[ $# -ge 2 ]] || die "--mode butuh nilai"; OPT_MODE="$2"; shift 2 ;;
    --domain)      [[ $# -ge 2 ]] || die "--domain butuh nilai"; OPT_DOMAIN="$2"; shift 2 ;;
    --admin-email) [[ $# -ge 2 ]] || die "--admin-email butuh nilai"; OPT_EMAIL="$2"; shift 2 ;;
    --admin-user)  [[ $# -ge 2 ]] || die "--admin-user butuh nilai"; OPT_USER="$2"; shift 2 ;;
    --yes|-y)      OPT_YES=1; shift ;;
    --reconfigure) OPT_RECONF=1; shift ;;
    --install)      OPT_ACTION=install; shift ;;
    --uninstall)    OPT_ACTION=uninstall; shift ;;
    --reset-admin-password) OPT_ACTION=resetadmin; shift ;;
    --keep-node)    OPT_KEEP_NODE=1; shift ;;
    --purge-data)   OPT_DATA=1; shift ;;
    --purge-images) OPT_IMAGES=1; shift ;;
    --no-backup)    OPT_BACKUP=0; shift ;;
    -h|--help)
      echo "Pemakaian: bash kenverse-install.sh [opsi]"
      echo "  --dir FOLDER         folder tujuan (default: ./kenverse)"
      echo "  --mode M             caddy | tunnel | none (atau 1|2|3)"
      echo "  --domain FQDN        domain panel, mis. panel.kenverse.my.id"
      echo "  --admin-email EMAIL  email admin (juga ACME_EMAIL bila mode caddy)"
      echo "  --admin-user NAMA    username admin (3-32: huruf/angka/_ . -)"
      echo "  --yes                lewati konfirmasi ringkasan"
      echo "  --reconfigure        tanya ulang walau sudah pernah dikonfigurasi"
      echo "  --no-start           hanya tulis file; jangan build/jalankan docker"
      echo "  --install            paksa mode pasang (tanpa menu)"
      echo "  --uninstall          hapus kenverse secara bersih (panel, node, CLI)"
      echo "  --reset-admin-password  ganti password akun admin yang sudah ada (panel terpasang)"
      echo "  --keep-node          saat uninstall: biarkan node di mesin ini"
      echo "  --purge-data         saat uninstall: ikut hapus file server /var/lib/kenverse"
      echo "  --purge-images       saat uninstall: ikut hapus image dasar (postgres/redis/caddy)"
      echo "  --no-backup          saat uninstall: jangan cadangkan database & .env"
      echo "Env: KENVERSE_ADMIN_PASSWORD (password admin, min. 12 karakter)"
      echo "     KENVERSE_CF_TUNNEL_TOKEN (token Cloudflare Tunnel, mode tunnel)"
      exit 0 ;;
    *) die "Argumen tidak dikenal: $1 (coba --help)" ;;
  esac
done

# ═══════════════════ PILIH TINDAKAN: PASANG / UNINSTALL ═══════════════════
# Tanpa opsi & di terminal interaktif -> tanya install atau uninstall.
TTY_OK=0; [[ -t 0 && -t 1 ]] && TTY_OK=1
SUDO=""; [[ "$(id -u)" -ne 0 ]] && SUDO="sudo"

ask_yn() {
  # ask_yn "pertanyaan" Y|N -> return 0 bila ya. Tanpa terminal: pakai default.
  local q="$1" def="$2" ans="" hint="[y/N]"
  [[ "$def" == "Y" ]] && hint="[Y/n]"
  if [[ $TTY_OK -ne 1 ]]; then [[ "$def" == "Y" ]]; return; fi
  read -r -p "$q $hint: " ans || ans=""
  ans="${ans//[[:space:]]/}"
  case "$(printf '%s' "$ans" | tr '[:upper:]' '[:lower:]')" in
    "") [[ "$def" == "Y" ]] ;;
    y|ya|yes) return 0 ;;
    *) return 1 ;;
  esac
}

pilih_aksi() {
  echo
  printf '%s  kenverse%s — pilih tindakan:\n' "$C_CYN" "$C_OFF"
  echo "    1) Pasang / perbarui panel"
  echo "    2) Uninstall kenverse (bersih)"
  echo "    q) Keluar"
  local a=""
  read -r -p "  Pilihan [1/2/q]: " a || a=""
  case "${a// /}" in
    1) OPT_ACTION=install ;;
    2) OPT_ACTION=uninstall ;;
    *) echo "Dibatalkan."; exit 0 ;;
  esac
}

# Docker bisa dipakai dari akun ini? Tanpa akses, container panel tidak bisa dihentikan.
docker_installed() { command -v docker >/dev/null 2>&1; }
docker_ready() { docker_installed && docker info >/dev/null 2>&1; }

panel_dir_from_docker() {
  # folder panel dari label working_dir milik container compose berlabel project kenverse
  local d=""
  docker_ready || return 1
  d="$(docker ps -a --filter "label=com.docker.compose.project=kenverse" --format '{{.Label "com.docker.compose.project.working_dir"}}' 2>/dev/null | awk 'NF {print; exit}' || true)"
  if [[ -n "$d" && -f "$d/docker-compose.yml" ]]; then (cd "$d" && pwd); return 0; fi
  return 1
}

find_panel_dir() {
  # cari folder panel: --dir/ROOT, KENVERSE_DIR, folder kerja, folder installer, lokasi bawaan,
  # lalu folder dari label container Docker (bila folder asalnya sudah pindah/berganti nama)
  local self="" c g
  local -a cands=()
  self="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
  cands+=("$ROOT" "${KENVERSE_DIR:-}" "$PWD" "$PWD/kenverse")
  if [[ -n "$self" ]]; then cands+=("$self" "$self/kenverse"); fi
  cands+=("$HOME/kenverse" "/root/kenverse" "/opt/kenverse")
  for g in "$HOME"/kenverse* "$PWD"/kenverse*; do cands+=("$g" "$g/kenverse"); done
  for c in "${cands[@]}"; do
    if [[ -n "$c" && -f "$c/docker-compose.yml" ]] && grep -q '^name: kenverse$' "$c/docker-compose.yml"; then
      (cd "$c" && pwd); return 0
    fi
  done
  panel_dir_from_docker
}

docker_sweep() {
  # hapus container & network sisa yang berlabel $1 (aman bila docker tidak ada)
  command -v docker >/dev/null 2>&1 || return 0
  local ids=""
  ids="$(docker ps -aq --filter "label=$1" 2>/dev/null || true)"
  if [[ -n "$ids" ]]; then printf '%s\n' "$ids" | xargs docker rm -f >/dev/null 2>&1 || true; fi
  ids="$(docker network ls -q --filter "label=$1" 2>/dev/null || true)"
  if [[ -n "$ids" ]]; then printf '%s\n' "$ids" | xargs docker network rm >/dev/null 2>&1 || true; fi
  return 0
}

panel_leftovers() {
  # sisa stack panel di Docker: container, volume, network berlabel project kenverse (kosong = bersih)
  docker_ready || return 0
  {
    docker ps -a --filter "label=com.docker.compose.project=kenverse" --format 'container {{.Names}}' 2>/dev/null
    docker volume ls --filter "label=com.docker.compose.project=kenverse" --format 'volume {{.Name}}' 2>/dev/null
    docker network ls --filter "label=com.docker.compose.project=kenverse" --format 'network {{.Name}}' 2>/dev/null
  } || true
  return 0
}

do_uninstall() {
  local panel="" node_found=0 cli_found=0 remove_node=0 remove_data=0 remove_images=0 remove_cli=0
  local do_backup=0 bk="" konf="" imgs="" ids="" vols="" left="" stack_left="" stack=0 panel_ok=1 problems=0
  panel="$(find_panel_dir || true)"
  stack_left="$(panel_leftovers)"
  if [[ -n "$panel" || -n "$stack_left" ]]; then stack=1; fi
  if [[ -f /etc/kenverse/daemon.json || -f /etc/systemd/system/kenverse-daemon.service || -x /usr/local/bin/kenverse-daemon ]]; then node_found=1; fi
  if [[ -f /usr/local/bin/kenverse ]] && grep -q "kenverse CLI" /usr/local/bin/kenverse 2>/dev/null; then cli_found=1; fi
  if [[ $stack -eq 0 && $node_found -eq 0 && $cli_found -eq 0 ]]; then
    if docker_installed && ! docker_ready; then
      warn "Docker tidak bisa diakses dari akun ini. Bila panel masih jalan, ulangi dengan: sudo bash kenverse-install.sh --uninstall"
    fi
    info "Tidak ada instalasi kenverse yang terdeteksi di mesin ini. Tidak ada yang dihapus."
    return 0
  fi

  echo
  printf '%s== Uninstall kenverse ==%s\n' "$C_RED" "$C_OFF"
  if [[ -n "$panel" ]]; then
    echo "  • Panel : $panel  (container, volume database/Redis/sertifikat, .env, folder proyek)"
  elif [[ -n "$stack_left" ]]; then
    echo "  • Panel : folder proyek tidak ditemukan, tetapi container/volume panel masih ada di Docker:"
    printf '%s\n' "$stack_left" | sed 's/^/      /'
  fi
  if [[ $node_found -eq 1 ]]; then echo "  • Node  : service kenverse-daemon, /etc/kenverse, container server berlabel kenverse.managed"; fi
  if [[ $cli_found -eq 1 ]]; then echo "  • CLI   : /usr/local/bin/kenverse"; fi
  echo "  Tidak dihapus: Docker Engine, paket sistem (git/curl/openssl), dan image umum kecuali dipilih."

  # 1) Keputusan (ditanya bila interaktif; --yes memakai default aman)
  if [[ -n "$panel" && $OPT_BACKUP -eq 1 ]]; then
    if [[ $OPT_YES -eq 1 ]] || ask_yn "Cadangkan database + .env dulu ke folder HOME?" Y; then do_backup=1; fi
  fi
  if [[ $node_found -eq 1 && $OPT_KEEP_NODE -eq 0 ]]; then
    if [[ $OPT_YES -eq 1 ]] || ask_yn "Hapus juga node kenverse di mesin ini (daemon, CLI, container server)?" Y; then remove_node=1; fi
  fi
  if [[ $remove_node -eq 1 ]]; then
    if [[ $OPT_DATA -eq 1 ]]; then remove_data=1
    elif [[ $OPT_YES -ne 1 ]] && ask_yn "Hapus juga FILE SERVER di /var/lib/kenverse? (tidak bisa dikembalikan)" N; then remove_data=1
    fi
  fi
  if [[ $stack -eq 1 ]]; then
    if [[ $OPT_IMAGES -eq 1 ]]; then remove_images=1
    elif [[ $OPT_YES -ne 1 ]] && ask_yn "Hapus juga image dasar yang diunduh (postgres, redis, caddy, cloudflared)?" N; then remove_images=1
    fi
  fi
  if [[ $cli_found -eq 1 && ( $node_found -eq 0 || $remove_node -eq 1 ) ]]; then remove_cli=1; fi

  # 2) Konfirmasi akhir
  if [[ $OPT_YES -ne 1 ]]; then
    [[ $TTY_OK -eq 1 ]] || die "Uninstall butuh konfirmasi. Jalankan di terminal, atau tambahkan --yes."
    read -r -p "Ketik HAPUS (huruf kapital) untuk melanjutkan: " konf || konf=""
    if [[ "$konf" != "HAPUS" ]]; then info "Dibatalkan. Tidak ada yang dihapus."; return 0; fi
  fi

  # 3) Cadangkan dulu (sebelum apa pun dihapus)
  if [[ $do_backup -eq 1 ]]; then
    bk="$HOME/kenverse-backup-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$bk"; chmod 700 "$bk"
    if [[ -f "$panel/.env" ]]; then install -m 600 "$panel/.env" "$bk/.env"; fi
    if [[ -f "$panel/.kenverse-configured" ]]; then cp "$panel/.kenverse-configured" "$bk/"; fi
    info "Mencadangkan database..."
    if (cd "$panel" && docker compose exec -T postgres pg_dump -U kenverse kenverse) 2>/dev/null | gzip > "$bk/database.sql.gz" && [[ -s "$bk/database.sql.gz" ]]; then
      ok "Database dicadangkan: $bk/database.sql.gz"
    else
      rm -f "$bk/database.sql.gz"
      warn "Database TIDAK tercadang (container postgres mungkin mati). Nyalakan panel lalu ulangi, atau pakai --no-backup."
      if ! ask_yn "Lanjut uninstall tanpa cadangan database?" N; then
        info "Dibatalkan. Tidak ada yang dihapus (cadangan .env ada di $bk)."; return 0
      fi
    fi
  fi

  # 4) Hapus stack panel: container, volume, image berlabel project kenverse.
  #    Folder proyek hanya dihapus bila tidak ada sisa container/volume panel (agar tidak ada container yatim).
  if [[ $stack -eq 1 ]]; then
    if docker_installed && ! docker_ready; then
      warn "Docker tidak bisa diakses dari akun ini; container panel TIDAK dihentikan. Ulangi dengan: sudo bash kenverse-install.sh --uninstall"
      panel_ok=0; problems=$((problems+1))
    else
      info "Menghentikan & menghapus container panel beserta volume..."
      if [[ -n "$panel" ]]; then
        imgs="$(cd "$panel" && COMPOSE_PROFILES=caddy,tunnel docker compose config --images 2>/dev/null || true)"
        if ! (cd "$panel" && COMPOSE_PROFILES=caddy,tunnel docker compose down -v --remove-orphans --rmi local); then
          warn "docker compose down melapor error; pembersihan dilanjutkan berdasarkan label."
        fi
      fi
      docker_sweep "com.docker.compose.project=kenverse"
      if docker_ready; then
        vols="$(docker volume ls -q --filter "label=com.docker.compose.project=kenverse" 2>/dev/null || true)"
        if [[ -n "$vols" ]]; then printf '%s\n' "$vols" | xargs docker volume rm >/dev/null 2>&1 || true; fi
        ids="$(docker images --format '{{.Repository}} {{.ID}}' 2>/dev/null | awk '$1 ~ /^kenverse-/ {print $2}' | sort -u || true)"
        if [[ -n "$ids" ]]; then printf '%s\n' "$ids" | xargs docker rmi -f >/dev/null 2>&1 || true; fi
        if [[ $remove_images -eq 1 && -n "$imgs" ]]; then
          while IFS= read -r img; do
            if [[ -n "$img" ]]; then docker rmi "$img" >/dev/null 2>&1 || true; fi
          done <<<"$imgs"
        fi
      fi
      left="$(panel_leftovers)"
      if [[ -n "$left" ]]; then
        warn "Masih ada sisa panel di Docker yang gagal dihapus otomatis:"
        printf '%s\n' "$left" | sed 's/^/      /'
        panel_ok=0; problems=$((problems+1))
      fi
    fi
    if [[ -n "$panel" ]]; then
      if [[ $panel_ok -eq 1 ]]; then
        if [[ "$panel" == /* && "$panel" != "/" && "$panel" != "$HOME" ]]; then
          if $SUDO rm -rf -- "$panel"; then ok "Folder proyek dihapus: $panel"; else warn "Gagal menghapus $panel; hapus manual: sudo rm -rf $panel"; problems=$((problems+1)); fi
        else
          warn "Folder $panel tidak dihapus otomatis (lokasi tidak aman)."; problems=$((problems+1))
        fi
      else
        warn "Folder $panel TIDAK dihapus karena container panel masih ada. Setelah Docker siap, jalankan ulang uninstall."
      fi
    fi
  fi

  # 5) Hapus node
  if [[ $remove_node -eq 1 ]]; then
    info "Menghapus node kenverse..."
    $SUDO systemctl disable --now kenverse-daemon >/dev/null 2>&1 || true
    $SUDO rm -f /etc/systemd/system/kenverse-daemon.service
    $SUDO systemctl daemon-reload >/dev/null 2>&1 || true
    docker_sweep "kenverse.managed=1"
    if docker_ready && [[ -n "$(docker ps -aq --filter "label=kenverse.managed=1" 2>/dev/null || true)" ]]; then
      warn "Masih ada container server kenverse yang tersisa; hapus manual: docker ps -a --filter label=kenverse.managed=1"
      problems=$((problems+1))
    fi
    $SUDO rm -f /usr/local/bin/kenverse-daemon
    $SUDO rm -rf /etc/kenverse
    if [[ $remove_data -eq 1 ]]; then
      $SUDO rm -rf /var/lib/kenverse && ok "Data server dihapus"
    elif [[ -d /var/lib/kenverse ]]; then
      warn "File server tetap di /var/lib/kenverse. Hapus manual bila tidak perlu: sudo rm -rf /var/lib/kenverse"
    fi
    ok "Node kenverse dihapus"
  fi

  # 6) CLI
  if [[ $remove_cli -eq 1 ]]; then
    $SUDO rm -f /usr/local/bin/kenverse && ok "CLI dihapus"
  fi

  echo
  if [[ $problems -eq 0 ]]; then
    ok "Uninstall selesai."
  else
    warn "Uninstall selesai dengan $problems catatan. Lihat peringatan di atas."
  fi
  if [[ -n "$bk" && -d "$bk" ]]; then info "Cadangan (berisi .env & database, RAHASIA, simpan aman): $bk"; fi
  if [[ $node_found -eq 1 && $remove_node -eq 0 ]]; then info "Node dibiarkan terpasang (--keep-node)."; fi
  info "Pasang ulang kapan saja: bash kenverse-install.sh"
  return 0
}

if [[ -z "$OPT_ACTION" ]]; then
  if [[ $TTY_OK -eq 1 && $OPT_YES -eq 0 && -z "$OPT_MODE" && $OPT_RECONF -eq 0 ]]; then
    pilih_aksi
  else
    OPT_ACTION=install
  fi
fi
if [[ "$OPT_ACTION" == "uninstall" ]]; then
  do_uninstall
  exit 0
fi

# Folder absolut (script berpindah direktori di tahap akhir)
mkdir -p "$ROOT"
ROOT="$(cd "$ROOT" && pwd)"

# Secret dari env diambil ke memori lalu dihapus dari env agar tidak diwarisi proses anak
ADMIN_PASSWORD="${KENVERSE_ADMIN_PASSWORD:-}"
CF_TOKEN="${KENVERSE_CF_TUNNEL_TOKEN:-}"
unset KENVERSE_ADMIN_PASSWORD KENVERSE_CF_TUNNEL_TOKEN

# ───────────── Cek kebutuhan ─────────────
# git, curl, openssl, docker + compose v2, dan daemon Docker yang berjalan.
# Yang belum ada ditawarkan untuk dipasang otomatis (Debian/Ubuntu: apt + get.docker.com).
MISSING=()
prereq_scan() {
  MISSING=()
  command -v git >/dev/null 2>&1 || MISSING+=(git)
  command -v curl >/dev/null 2>&1 || MISSING+=(curl)
  command -v openssl >/dev/null 2>&1 || MISSING+=(openssl)
  command -v docker >/dev/null 2>&1 || MISSING+=(docker)
  if command -v docker >/dev/null 2>&1; then
    docker compose version >/dev/null 2>&1 || MISSING+=(compose)
    docker info >/dev/null 2>&1 || MISSING+=(daemon)
  fi
  return 0
}

prereq_hint() {
  case "$1" in
    git)     echo "git      -> apt install git" ;;
    curl)    echo "curl     -> apt install curl" ;;
    openssl) echo "openssl  -> apt install openssl" ;;
    docker)  echo "docker   -> https://docs.docker.com/engine/install/" ;;
    compose) echo "docker compose v2 -> apt install docker-compose-plugin" ;;
    daemon)  echo "akses Docker daemon -> jalankan 'systemctl start docker', atau tambahkan user ke grup 'docker' / pakai sudo" ;;
  esac
}

prereq_list() {
  local m
  for m in "${MISSING[@]}"; do printf '   - %s\n' "$(prereq_hint "$m")"; done
}

# Pemasangan otomatis. Paket apt untuk git/curl/openssl; Docker + compose lewat get.docker.com.
prereq_install() {
  local pk=() need_docker=0 m
  for m in "${MISSING[@]}"; do
    case "$m" in
      git|curl|openssl) pk+=("$m") ;;
      docker|compose) need_docker=1 ;;
    esac
  done
  if [[ ${#pk[@]} -gt 0 ]]; then
    info "Memasang paket: ${pk[*]}"
    $SUDO apt-get update -qq || warn "apt-get update gagal, mencoba memasang tetap"
    DEBIAN_FRONTEND=noninteractive $SUDO apt-get install -y -qq "${pk[@]}" || return 1
  fi
  if [[ $need_docker -eq 1 ]]; then
    info "Memasang Docker + compose lewat get.docker.com (bisa beberapa menit)..."
    curl -fsSL https://get.docker.com | $SUDO sh || return 1
  fi
  if command -v systemctl >/dev/null 2>&1; then
    $SUDO systemctl enable --now docker >/dev/null 2>&1 || true
  fi
  return 0
}

prereq_scan
if [[ ${#MISSING[@]} -gt 0 ]]; then
  printf '%s[kenverse]%s Kebutuhan belum terpenuhi:\n' "$C_YEL" "$C_OFF"
  prereq_list
  can_auto=0
  if command -v apt-get >/dev/null 2>&1; then can_auto=1; fi
  if [[ $can_auto -eq 1 ]]; then
    if [[ $OPT_YES -eq 1 ]] || { [[ $TTY_OK -eq 1 ]] && ask_yn "Pasang yang kurang sekarang secara otomatis?" Y; }; then
      prereq_install || warn "Pemasangan otomatis gagal di tahap ini."
      prereq_scan
    fi
  fi
  if [[ ${#MISSING[@]} -gt 0 ]]; then
    printf '%s[gagal]%s Kebutuhan masih kurang:\n' "$C_RED" "$C_OFF" >&2
    prereq_list >&2
    if [[ $can_auto -eq 0 ]]; then
      echo "    Sistem ini bukan Debian/Ubuntu: pasang manual, lalu jalankan ulang." >&2
    elif [[ $TTY_OK -eq 0 && $OPT_YES -eq 0 ]]; then
      echo "    Tanpa terminal interaktif: jalankan ulang dengan --yes untuk pemasangan otomatis." >&2
    fi
    exit 1
  fi
fi
ok "Kebutuhan terpenuhi (git, curl, openssl, docker + compose)"

# ═══════════════════════ WIZARD KONFIGURASI ═══════════════════════
# Isian disimpan di memori script. Password TIDAK pernah ditulis ke disk/.env/log
# dan tidak pernah dipasang sebagai argumen perintah.
MARK="$ROOT/.kenverse-configured" # hanya data non-secret: mode, domain, email, username
INTERACTIVE=0; [[ -t 0 && -t 1 ]] && INTERACTIVE=1
MODE=""; PANEL_DOMAIN=""; ADMIN_EMAIL=""; ADMIN_USER=""
ERR=""

trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
norm_domain() { lower "$(trim "$1")"; }
norm_mode() {
  case "$(lower "$(trim "$1")")" in
    1|caddy) echo caddy ;;
    2|tunnel|cloudflare) echo tunnel ;;
    3|none|tanpa) echo none ;;
    *) return 1 ;;
  esac
}

# Validator: gagal -> isi ERR dan return 1
check_domain() {
  local d="$1" re='^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$'
  case "$d" in
    "") ERR="Domain tidak boleh kosong."; return 1 ;;
    *[[:space:]]*) ERR="Domain tidak boleh mengandung spasi."; return 1 ;;
    *://*) ERR="Tulis domain saja, tanpa http:// atau https://."; return 1 ;;
    */*) ERR="Domain tidak boleh mengandung path atau garis miring."; return 1 ;;
    *:*) ERR="Domain tidak boleh mengandung port."; return 1 ;;
  esac
  if [[ ${#d} -le 253 && "$d" =~ $re ]]; then return 0; fi
  ERR="Format domain tidak valid (contoh: panel.kenverse.my.id)."; return 1
}
check_email() {
  local e="$1" re='^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$'
  if [[ ${#e} -le 254 && "$e" =~ $re ]]; then return 0; fi
  ERR="Format email tidak valid."; return 1
}
check_user() {
  local u="$1" re='^[A-Za-z0-9_.-]{3,32}$'
  if [[ "$u" =~ $re ]]; then return 0; fi
  ERR="Username 3-32 karakter: huruf, angka, _ . -"; return 1
}
check_token() {
  local t="$1" re='^[A-Za-z0-9+/=_.-]{20,}$'
  if [[ "$t" =~ $re ]]; then return 0; fi
  ERR="Token tidak valid (tanpa spasi, minimal 20 karakter)."; return 1
}
check_password() {
  local pw="$1" pl ul el
  if [[ ${#pw} -lt 12 ]]; then ERR="Password minimal 12 karakter."; return 1; fi
  pl="$(lower "$pw")"; ul="$(lower "$ADMIN_USER")"; el="$(lower "$ADMIN_EMAIL")"
  if [[ "$pl" == "$ul" || "$pl" == "$el" ]]; then
    ERR="Password tidak boleh sama dengan username atau email."; return 1
  fi
  return 0
}

# ask VAR "pertanyaan" validator [normalizer]
ask() {
  local __var="$1" __q="$2" __fn="$3" __norm="${4:-trim}" __v
  while :; do
    IFS= read -r -p "$__q" __v || die "Input dihentikan."
    __v="$("$__norm" "$__v")"
    if "$__fn" "$__v"; then printf -v "$__var" '%s' "$__v"; return 0; fi
    warn "$ERR"
  done
}

gen_password() {
  local s
  s="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9')"
  printf '%s' "${s:0:20}"
}


collect_config() {
  # Tanpa terminal, semua isian wajib sudah ada lewat flag/env
  if [[ $INTERACTIVE -eq 0 ]]; then
    local miss=()
    [[ -n "$OPT_MODE" ]]   || miss+=("--mode")
    [[ -n "$OPT_DOMAIN" ]] || miss+=("--domain")
    [[ -n "$OPT_EMAIL" ]]  || miss+=("--admin-email")
    [[ -n "$OPT_USER" ]]   || miss+=("--admin-user")
    [[ -n "$ADMIN_PASSWORD" ]] || miss+=("env KENVERSE_ADMIN_PASSWORD")
    if [[ ${#miss[@]} -gt 0 ]]; then
      die "Tidak ada terminal (non-interaktif). Wajib diberikan: ${miss[*]}"
    fi
  fi

  # 1. Mode akses
  if [[ -n "$OPT_MODE" ]]; then
    MODE="$(norm_mode "$OPT_MODE")" || die "--mode tidak valid (caddy|tunnel|none atau 1|2|3)"
  else
    echo
    echo "Mode akses panel:"
    echo "  [1] Caddy             HTTPS otomatis (Let's Encrypt), port 80/443 harus terbuka"
    echo "  [2] Cloudflare Tunnel tanpa port terbuka"
    echo "  [3] Tanpa proxy       hanya bind 127.0.0.1:3000/4000, pasang reverse proxy sendiri"
    local v
    while :; do
      IFS= read -r -p "Pilihan [1-3] (default 1): " v || die "Input dihentikan."
      if MODE="$(norm_mode "${v:-1}")"; then break; fi
      warn "Pilih 1, 2, atau 3."
    done
  fi

  # 1b. Token tunnel (input tersembunyi)
  if [[ "$MODE" == "tunnel" ]]; then
    if [[ -n "$CF_TOKEN" ]]; then
      check_token "$CF_TOKEN" || die "KENVERSE_CF_TUNNEL_TOKEN: $ERR"
    elif [[ $INTERACTIVE -eq 1 ]]; then
      local t
      while :; do
        IFS= read -r -s -p "CF_TUNNEL_TOKEN (tersembunyi; Enter = isi nanti di .env): " t \
          || die "Input dihentikan."
        echo
        t="$(trim "$t")"
        if [[ -z "$t" ]]; then warn "Token dikosongkan: isi CF_TUNNEL_TOKEN di .env sebelum menjalankan tunnel."; break; fi
        if check_token "$t"; then CF_TOKEN="$t"; break; fi
        warn "$ERR"
      done
    else
      warn "KENVERSE_CF_TUNNEL_TOKEN tidak diberikan: isi CF_TUNNEL_TOKEN di .env nanti."
    fi
  fi

  # 2. Domain
  if [[ -n "$OPT_DOMAIN" ]]; then
    PANEL_DOMAIN="$(norm_domain "$OPT_DOMAIN")"
    check_domain "$PANEL_DOMAIN" || die "--domain: $ERR"
  else
    ask PANEL_DOMAIN "Domain/subdomain panel (contoh: panel.kenverse.my.id): " check_domain norm_domain
  fi

  # 3. Email admin
  if [[ -n "$OPT_EMAIL" ]]; then
    ADMIN_EMAIL="$(trim "$OPT_EMAIL")"
    check_email "$ADMIN_EMAIL" || die "--admin-email: $ERR"
  else
    ask ADMIN_EMAIL "Email admin: " check_email trim
  fi

  # 4. Username admin
  if [[ -n "$OPT_USER" ]]; then
    ADMIN_USER="$(trim "$OPT_USER")"
    check_user "$ADMIN_USER" || die "--admin-user: $ERR"
  else
    ask ADMIN_USER "Username admin (3-32 karakter, huruf/angka/_ . -): " check_user trim
  fi

  # 5. Password admin
  if [[ -n "$ADMIN_PASSWORD" ]]; then
    check_password "$ADMIN_PASSWORD" || die "KENVERSE_ADMIN_PASSWORD: $ERR"
  else
    ask_password
  fi
}

print_summary() {
  local label tokinfo
  case "$MODE" in
    caddy) label="Caddy (HTTPS otomatis)" ;;
    tunnel) label="Cloudflare Tunnel" ;;
    *) label="Tanpa proxy" ;;
  esac
  echo
  echo "──────── Ringkasan konfigurasi ────────"
  printf '  %-16s %s\n' "Mode akses" "$label"
  printf '  %-16s %s\n' "Domain" "$PANEL_DOMAIN"
  printf '  %-16s %s\n' "APP_URL" "https://$PANEL_DOMAIN"
  if [[ "$MODE" == "caddy" ]]; then printf '  %-16s %s\n' "ACME_EMAIL" "$ADMIN_EMAIL"; fi
  if [[ "$MODE" == "tunnel" ]]; then
    if [[ -n "$CF_TOKEN" ]]; then tokinfo="terisi (disembunyikan)"; else tokinfo="kosong (isi nanti)"; fi
    printf '  %-16s %s\n' "CF_TUNNEL_TOKEN" "$tokinfo"
  fi
  printf '  %-16s %s\n' "Email admin" "$ADMIN_EMAIL"
  printf '  %-16s %s\n' "Username admin" "$ADMIN_USER"
  printf '  %-16s %s\n' "Password admin" "(disembunyikan)"
  echo "───────────────────────────────────────"
  return 0
}

# return 0 = lanjut, 1 = ulangi isian; q = keluar
confirm_config() {
  if [[ $INTERACTIVE -eq 0 || $OPT_YES -eq 1 ]]; then return 0; fi
  local a
  while :; do
    IFS= read -r -p "Lanjut dengan isian ini? [y] ya / [n] ulangi / [q] batal: " a || die "Input dihentikan."
    case "$(lower "$(trim "$a")")" in
      y|ya|yes) return 0 ;;
      n|no) return 1 ;;
      q) info "Dibatalkan. Tidak ada yang diubah."; exit 0 ;;
      *) warn "Jawab y, n, atau q." ;;
    esac
  done
}

reset_config() {
  MODE=""; PANEL_DOMAIN=""; ADMIN_EMAIL=""; ADMIN_USER=""; ADMIN_PASSWORD=""; CF_TOKEN=""
  OPT_MODE=""; OPT_DOMAIN=""; OPT_EMAIL=""; OPT_USER=""
}

# set_kv FILE KEY VALUE : ganti/tambah baris KEY=VALUE tanpa menaruh nilai di argumen proses
set_kv() {
  local file="$1" tmp
  tmp="$(mktemp)"
  touch "$file"
  KV_K="$2" KV_V="$3" awk '
    BEGIN { k = ENVIRON["KV_K"]; v = ENVIRON["KV_V"]; done = 0 }
    index($0, k "=") == 1 { print k "=" v; done = 1; next }
    { print }
    END { if (!done) print k "=" v }
  ' "$file" >"$tmp"
  cat "$tmp" >"$file"
  rm -f "$tmp"
}
mark_get() { { grep -E "^$1=" "$MARK" 2>/dev/null || true; } | head -n 1 | cut -d= -f2-; }

# ───────────── Password admin: tampil/sembunyi, buat, dan ganti ─────────────
# ADMIN_PASSWORD_NEW=1 bila password diisi di run ini (prompt atau env). Password lama
# di database tidak pernah dibaca; create-admin hanya membuat akun baru.
ADMIN_PASSWORD_NEW=0
if [[ -n "$ADMIN_PASSWORD" ]]; then ADMIN_PASSWORD_NEW=1; fi

# read_pw VAR "prompt" SHOW(0|1): input tersembunyi (default) atau terlihat saat diketik.
read_pw() {
  local __var="$1" __prompt="$2" __show="$3" __in=""
  if [[ "$__show" == "1" ]]; then
    IFS= read -r -p "$__prompt" __in || die "Input dihentikan."
  else
    IFS= read -r -s -p "$__prompt" __in || die "Input dihentikan."
    echo
  fi
  printf -v "$__var" '%s' "$__in"
}

# Tanya tampil/sembunyi sekali per sesi input password. Default: sembunyi.
ask_password() {
  local p1 p2 yn show=0
  IFS= read -r -p "Tampilkan password saat diketik? [y/N]: " yn || die "Input dihentikan."
  [[ "$(lower "${yn:-n}")" == y* ]] && show=1
  if [[ $show -eq 1 ]]; then
    info "Password akan terlihat saat diketik."
  else
    info "Password tidak terlihat saat diketik (ini normal). Ketik lalu Enter."
  fi
  while :; do
    read_pw p1 "Password admin (min. 12 karakter, kosongkan untuk usulan acak): " "$show"
    if [[ -z "$p1" ]]; then
      p1="$(gen_password)"
      printf 'Usulan password acak: %s%s%s\n' "$C_GRN" "$p1" "$C_OFF"
      warn "Simpan sekarang di password manager; tidak akan ditampilkan lagi."
      IFS= read -r -p "Pakai password ini? [Y/n]: " yn || die "Input dihentikan."
      if [[ "$(lower "${yn:-y}")" == y* ]]; then ADMIN_PASSWORD="$p1"; ADMIN_PASSWORD_NEW=1; return 0; fi
      continue
    fi
    if ! check_password "$p1"; then warn "$ERR"; continue; fi
    read_pw p2 "Ulangi password: " "$show"
    if [[ "$p1" != "$p2" ]]; then warn "Password tidak sama, ulangi."; continue; fi
    ADMIN_PASSWORD="$p1"; ADMIN_PASSWORD_NEW=1; return 0
  done
}

# Jalankan skrip reset di image migrate: mengganti password akun admin yang sudah ada.
# Exit: 0 = diganti, 11 = akun tidak ditemukan. Mengembalikan 0 bila berhasil.
reset_admin_account() {
  local rc=0
  KENVERSE_ADMIN_PASSWORD="$ADMIN_PASSWORD" docker compose run --rm -T \
    -e KENVERSE_ADMIN_PASSWORD -e "KENVERSE_ADMIN_EMAIL=$ADMIN_EMAIL" -e "KENVERSE_ADMIN_USER=$ADMIN_USER" \
    migrate node scripts/reset-admin.mjs || rc=$?
  case "$rc" in
    0)  ok "Password admin $ADMIN_USER diganti. Sesi login lama dicabut."; return 0 ;;
    11) warn "Akun admin $ADMIN_USER tidak ditemukan di database."; return 1 ;;
    *)  warn "Gagal mengganti password admin (kode $rc)."; return 1 ;;
  esac
}

# Pembuatan admin saat deploy. Kontrak create-admin: 0 = dibuat, 10 = sudah ada.
create_admin() {
  if [[ -z "$ADMIN_EMAIL" || -z "$ADMIN_USER" ]]; then
    warn "Email/username admin belum ada. Jalankan ulang dengan --reconfigure."; return 0
  fi
  # Akun sudah dibuat sebelumnya dan tidak ada password baru: jangan ganggu.
  if [[ "$(mark_get ADMIN_CREATED)" == "1" && $ADMIN_PASSWORD_NEW -ne 1 ]]; then
    info "Akun admin $ADMIN_USER sudah ada; password tidak diubah. Untuk mengganti: bash kenverse-install.sh --reset-admin-password"
    return 0
  fi
  if [[ -z "$ADMIN_PASSWORD" ]]; then
    if [[ $INTERACTIVE -eq 1 ]]; then
      info "Password admin tidak disimpan di disk; masukkan lagi untuk membuat akun."
      ask_password
    else
      warn "Set KENVERSE_ADMIN_PASSWORD untuk membuat akun admin."; return 0
    fi
  fi
  local rc=0
  KENVERSE_ADMIN_PASSWORD="$ADMIN_PASSWORD" docker compose run --rm -T \
    -e KENVERSE_ADMIN_PASSWORD -e "KENVERSE_ADMIN_EMAIL=$ADMIN_EMAIL" -e "KENVERSE_ADMIN_USER=$ADMIN_USER" \
    migrate node scripts/create-admin.mjs || rc=$?
  case "$rc" in
    0)  ok "Akun admin dibuat: $ADMIN_USER"; set_kv "$MARK" ADMIN_CREATED 1 ;;
    10)
      set_kv "$MARK" ADMIN_CREATED 1
      warn "Akun admin sudah ada di database (dari instalasi sebelumnya). Password yang baru diisi TIDAK dipakai otomatis."
      if [[ $INTERACTIVE -eq 1 ]]; then
        local yn=""
        IFS= read -r -p "Ganti password akun $ADMIN_USER dengan password yang tadi diisi? [y/N]: " yn || yn=""
        if [[ "$(lower "${yn:-n}")" == y* ]]; then
          reset_admin_account || true
        else
          info "Password lama tetap berlaku."
        fi
      else
        info "Mode tanpa terminal: tidak mengganti password otomatis. Pakai --reset-admin-password."
      fi ;;
    *)  warn "Gagal membuat admin (kode $rc)" ;;
  esac
  ADMIN_PASSWORD=""; ADMIN_PASSWORD_NEW=0
}

# Aksi --reset-admin-password: ganti password admin pada panel yang sudah terpasang.
reset_admin_cmd() {
  [[ -f "$MARK" ]] || die "Panel belum terpasang di $ROOT. Pasang dulu lewat kenverse-install.sh."
  [[ -f "$ROOT/.env" ]] || die ".env tidak ditemukan di $ROOT."
  ADMIN_EMAIL="$(mark_get ADMIN_EMAIL)"; ADMIN_USER="$(mark_get ADMIN_USER)"
  [[ -n "$ADMIN_USER" ]] || die "Username admin tidak tercatat. Jalankan: bash kenverse-install.sh --reconfigure"
  cd "$ROOT"
  if [[ -z "$ADMIN_PASSWORD" ]]; then
    [[ $INTERACTIVE -eq 1 ]] || die "Mode tanpa terminal: set KENVERSE_ADMIN_PASSWORD."
    info "Mengganti password akun admin: $ADMIN_USER"
    ask_password
  fi
  reset_admin_account || die "Password tidak diganti. Lihat pesan di atas."
  ADMIN_PASSWORD=""; ADMIN_PASSWORD_NEW=0
  info "Login sekarang memakai password baru."
}

if [[ "$OPT_ACTION" == "resetadmin" ]]; then
  reset_admin_cmd
  exit 0
fi

if [[ ! -f "$MARK" || $OPT_RECONF -eq 1 || -n "$OPT_MODE$OPT_DOMAIN$OPT_EMAIL$OPT_USER" ]]; then
  NEED_WIZARD=1
  info "Konfigurasi awal kenverse"
  while :; do
    collect_config
    print_summary
    if confirm_config; then break; fi
    reset_config
  done
else
  NEED_WIZARD=0
  MODE="$(mark_get MODE)"; PANEL_DOMAIN="$(mark_get DOMAIN)"
  ADMIN_EMAIL="$(mark_get ADMIN_EMAIL)"; ADMIN_USER="$(mark_get ADMIN_USER)"
  info "Sudah dikonfigurasi (.kenverse-configured): pertanyaan dilewati. Pakai --reconfigure untuk mengubah."
fi

# Tulis isian ke .env (tanpa password) + catat marker non-secret
apply_config() {
  [[ $NEED_WIZARD -eq 1 ]] || return 0
  set_kv .env APP_URL "https://$PANEL_DOMAIN"
  set_kv .env DOMAIN "$PANEL_DOMAIN"
  case "$MODE" in
    caddy)
      set_kv .env COMPOSE_PROFILES "caddy"
      set_kv .env ACME_EMAIL "$ADMIN_EMAIL" ;;
    tunnel)
      set_kv .env COMPOSE_PROFILES "tunnel"
      [[ -z "$CF_TOKEN" ]] || set_kv .env CF_TUNNEL_TOKEN "$CF_TOKEN" ;;
    *) set_kv .env COMPOSE_PROFILES "" ;;
  esac
  chmod 600 .env
  touch "$MARK"; chmod 600 "$MARK"
  set_kv "$MARK" MODE "$MODE"
  set_kv "$MARK" DOMAIN "$PANEL_DOMAIN"
  set_kv "$MARK" ADMIN_EMAIL "$ADMIN_EMAIL"
  set_kv "$MARK" ADMIN_USER "$ADMIN_USER"
  CF_TOKEN=""
  ok ".env dikonfigurasi (mode: $MODE, domain: $PANEL_DOMAIN)"
}

print_tunnel_help() {
  echo
  info "Atur rute di Cloudflare Zero Trust -> Networks -> Tunnels -> (tunnel kamu) -> Public Hostname."
  echo "  Urutan WAJIB (rute pertama yang cocok dipakai):"
  echo "    1) Hostname: $PANEL_DOMAIN   Path: ^/ws/    Service: HTTP  gateway:4000"
  echo "    2) Hostname: $PANEL_DOMAIN   Path: (kosong) Service: HTTP  web:3000"
  echo "  Pastikan WebSockets aktif di Cloudflare (Network -> WebSockets)."
  echo "  Tunnel aktif lewat COMPOSE_PROFILES=tunnel (sudah diisi di .env)."
}
print_none_help() {
  echo
  info "Mode tanpa proxy: pasang reverse proxy sendiri untuk $PANEL_DOMAIN (dengan TLS):"
  echo "    /ws/*      -> http://127.0.0.1:4000   (aktifkan upgrade WebSocket)"
  echo "    lainnya    -> http://127.0.0.1:3000"
}


# ───────────── Helper penulisan file ─────────────
BACKUP_DIR="$ROOT/.kenverse-backup/$(date +%Y%m%d-%H%M%S)"
CREATED=0; UPDATED=0; UNCHANGED=0
mkdir -p "$ROOT"

# emit <path-relatif> : isi dibaca dari stdin. Idempoten.
emit() {
  local rel="$1" dest="$ROOT/$1" tmp
  mkdir -p "$(dirname "$dest")"
  tmp="$(mktemp)"
  cat >"$tmp"
  if [[ -f "$dest" ]]; then
    if cmp -s "$tmp" "$dest"; then
      rm -f "$tmp"; UNCHANGED=$((UNCHANGED + 1)); return 0
    fi
    mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
    cp -p "$dest" "$BACKUP_DIR/$rel"
    UPDATED=$((UPDATED + 1))
  else
    CREATED=$((CREATED + 1))
  fi
  mv "$tmp" "$dest"
  chmod 644 "$dest"
}

info "Menulis file proyek ke: $ROOT (tahap $STAGE)"

# ═══════════════════════════ FILE PROYEK ═══════════════════════════

emit '.dockerignore' <<'__KV_EOF__'
node_modules
**/node_modules
.next
**/.next
**/dist
.env
.git
.kenverse-backup
docs
backups
__KV_EOF__

emit '.env.example' <<'__KV_EOF__'
# ───── Umum ─────
# URL publik panel (dipakai CORS, cookie, dan URL yang diberikan ke daemon)
APP_URL=https://panel.contoh.com
NODE_ENV=production

# Aktifkan profile sesuai cara akses (pilih salah satu):
#   caddy  -> HTTPS otomatis, butuh port 80/443 terbuka
#   tunnel -> Cloudflare Tunnel, tanpa port terbuka
#   (kosong) -> hanya bind 127.0.0.1:3000/4000, pasang reverse proxy sendiri
COMPOSE_PROFILES=

# Bind port host untuk web/gateway (default hanya localhost)
WEB_BIND=127.0.0.1
WEB_PORT=3000
GATEWAY_PORT=4000

# ───── Secret (diisi otomatis oleh installer jika kosong) ─────
POSTGRES_PASSWORD=
REDIS_PASSWORD=
AUTH_SECRET=
# Kunci AES-256 untuk enkripsi secret TOTP (64 karakter hex)
ENCRYPTION_KEY=
# Secret JWT pendek untuk WebSocket browser -> gateway
WS_JWT_SECRET=

# ───── Kebijakan ─────
ALLOW_REGISTRATION=false
# Jumlah proxy tepercaya di depan app (Caddy/Cloudflare = 1)
TRUST_PROXY_HOPS=1

# ───── Profile caddy ─────
DOMAIN=panel.contoh.com
ACME_EMAIL=admin@contoh.com

# ───── Profile tunnel ─────
# Token dari Cloudflare Zero Trust -> Networks -> Tunnels
CF_TUNNEL_TOKEN=
__KV_EOF__

emit '.gitignore' <<'__KV_EOF__'
node_modules
.next
dist
.env
*.log
.DS_Store
.kenverse-backup
# Go
daemon/bin
daemon/*.exe
backups
__KV_EOF__

emit 'apps/gateway/package.json' <<'__KV_EOF__'
{
  "name": "@kenverse/gateway",
  "version": "0.3.21",
  "private": true,
  "type": "module",
  "scripts": {
    "build": "esbuild src/index.ts --bundle --platform=node --format=esm --target=node20 --outfile=dist/index.mjs --external:pg-native --external:bufferutil --external:utf-8-validate --banner:js=\"import{createRequire}from'module';const require=createRequire(import.meta.url);\"",
    "typecheck": "tsc --noEmit"
  },
  "dependencies": {
    "ioredis": "^5.4.1",
    "jose": "^5.9.6",
    "pg": "^8.13.1",
    "ws": "^8.18.0"
  },
  "devDependencies": {
    "@types/node": "^20.17.0",
    "@types/pg": "^8.11.10",
    "@types/ws": "^8.5.13",
    "esbuild": "^0.24.0",
    "typescript": "^5.6.3"
  }
}
__KV_EOF__

emit 'apps/gateway/src/index.ts' <<'__KV_EOF__'
// kenverse gateway: hub WebSocket antara daemon (node), browser (klien), dan Redis (RPC dari API).
import http from "node:http";
import type { IncomingMessage } from "node:http";
import type { Duplex } from "node:stream";
import { createHash, timingSafeEqual } from "node:crypto";
import { WebSocketServer, WebSocket } from "ws";
import { Redis } from "ioredis";
import pg from "pg";
import { jwtVerify } from "jose";

const need = (k: string): string => {
  const v = process.env[k];
  if (!v) throw new Error(`env ${k} wajib diisi`);
  return v;
};

const PORT = Number(process.env.PORT ?? 4000);
const APP_ORIGIN = new URL(need("APP_URL")).origin;
const JWT_KEY = new TextEncoder().encode(need("WS_JWT_SECRET"));
const TRUST_HOPS = Number(process.env.TRUST_PROXY_HOPS ?? 1);
const REDIS_URL = need("REDIS_URL");

const pool = new pg.Pool({ connectionString: need("DATABASE_URL"), max: 5 });
const redis = new Redis(REDIS_URL, { maxRetriesPerRequest: 3 });
const sub = new Redis(REDIS_URL);
redis.on("error", (e: Error) => log("redis error:", e.message));
sub.on("error", (e: Error) => log("redis(sub) error:", e.message));

// Log TIDAK PERNAH memuat token/Authorization.
function log(...a: unknown[]): void {
  console.log(new Date().toISOString(), ...a);
}

const STATUSES = new Set(["INSTALLING", "INSTALL_FAILED", "OFFLINE", "STARTING", "RUNNING", "STOPPING", "ERROR"]);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

interface NodeConn {
  id: string;
  name: string;
  ws: WebSocket;
  alive: boolean;
}
interface Room {
  nodeId: string;
  clients: Set<WebSocket>;
  buf: string[];
  hasHistory: boolean;
}
interface ClientMeta {
  serverId: string;
  needsHistory: boolean;
  alive: boolean;
}

const nodes = new Map<string, NodeConn>();
const rooms = new Map<string, Room>();
const clientMeta = new WeakMap<WebSocket, ClientMeta>();
const lastStatus = new Map<string, string>();
const ownerCache = new Map<string, { nodeId: string; exp: number }>();

function clientIp(req: IncomingMessage): string {
  if (TRUST_HOPS > 0) {
    const cf = req.headers["cf-connecting-ip"];
    if (typeof cf === "string" && cf) return cf;
    const xff = req.headers["x-forwarded-for"];
    if (typeof xff === "string" && xff) {
      const parts = xff.split(",").map((s) => s.trim());
      return parts[Math.max(0, parts.length - TRUST_HOPS)] ?? "unknown";
    }
  }
  return req.socket.remoteAddress ?? "unknown";
}

// Pembatas percobaan autentikasi node yang gagal (per IP)
const fails = new Map<string, { n: number; reset: number }>();
function tooManyFails(ip: string): boolean {
  const f = fails.get(ip);
  return !!f && f.reset > Date.now() && f.n >= 10;
}
function noteFail(ip: string): void {
  const now = Date.now();
  const f = fails.get(ip);
  if (!f || f.reset < now) fails.set(ip, { n: 1, reset: now + 60_000 });
  else f.n++;
}

function reject(socket: Duplex, code: number, msg: string): void {
  socket.write(`HTTP/1.1 ${code} ${msg}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
  socket.destroy();
}

function sendJson(ws: WebSocket, obj: unknown): void {
  if (ws.readyState !== WebSocket.OPEN) return;
  if (ws.bufferedAmount > 4 * 1024 * 1024) return; // klien lambat: buang
  ws.send(JSON.stringify(obj));
}

// ───────────── Node (daemon) ─────────────

async function authNode(req: IncomingMessage): Promise<{ id: string; name: string } | null> {
  const h = req.headers["authorization"];
  if (typeof h !== "string" || !h.startsWith("Bearer ")) return null;
  const token = h.slice(7).trim();
  const dot = token.indexOf(".");
  if (dot < 8 || dot > 64 || token.length > 200) return null;
  const tokenId = token.slice(0, dot);
  const secret = token.slice(dot + 1);
  if (!/^[A-Za-z0-9_-]+$/.test(tokenId)) return null;
  const r = await pool.query('SELECT id, name, "tokenHash" FROM "Node" WHERE "tokenId" = $1', [tokenId]);
  const row = r.rows[0] as { id: string; name: string; tokenHash: string } | undefined;
  const given = createHash("sha256").update(secret).digest();
  const want = Buffer.from(row?.tokenHash ?? "0".repeat(64), "hex");
  const ok = want.length === given.length && timingSafeEqual(given, want);
  return row && ok ? { id: row.id, name: row.name } : null;
}

async function setPresence(id: string): Promise<void> {
  await redis.set(`node:${id}:presence`, "1", "EX", 60).catch(() => undefined);
}

async function serverBelongsToNode(serverId: string, nodeId: string): Promise<boolean> {
  if (!UUID.test(serverId)) return false;
  const c = ownerCache.get(serverId);
  if (c && c.exp > Date.now()) return c.nodeId === nodeId;
  const r = await pool.query('SELECT "nodeId" FROM "Server" WHERE id = $1::uuid', [serverId]);
  const nid = (r.rows[0] as { nodeId: string } | undefined)?.nodeId;
  if (!nid) return false;
  ownerCache.set(serverId, { nodeId: nid, exp: Date.now() + 60_000 });
  return nid === nodeId;
}

async function audit(actor: string, action: string, serverId: string, meta: object): Promise<void> {
  await pool
    .query('INSERT INTO "AuditLog" ("actorLabel", action, "targetType", "targetId", metadata) VALUES ($1,$2,$3,$4,$5::jsonb)', [
      actor,
      action,
      "server",
      serverId,
      JSON.stringify(meta),
    ])
    .catch(() => undefined);
}

function broadcast(serverId: string, obj: unknown): void {
  const room = rooms.get(serverId);
  if (!room) return;
  for (const c of room.clients) sendJson(c, obj);
}

async function onNodeMessage(node: NodeConn, raw: string): Promise<void> {
  let f: { id?: string; type?: string; data?: any };
  try {
    f = JSON.parse(raw);
  } catch {
    return;
  }
  const d = f.data ?? {};
  switch (f.type) {
    case "res":
    case "err":
      if (typeof f.id === "string" && f.id.length <= 64) {
        await redis.publish(`rpc:reply:${f.id}`, JSON.stringify({ ok: f.type === "res", data: d }));
      }
      return;
    case "hello":
      await pool
        .query('UPDATE "Node" SET "lastSeenAt" = now(), "daemonVersion" = $2 WHERE id = $1::uuid', [node.id, String(d.version ?? "").slice(0, 32)])
        .catch(() => undefined);
      log(`node ${node.name} hello v${String(d.version ?? "?")}`);
      return;
    case "server.status": {
      const sid = String(d.serverId ?? "");
      const st = String(d.status ?? "");
      if (!STATUSES.has(st) || !(await serverBelongsToNode(sid, node.id))) return;
      lastStatus.set(sid, st);
      await pool.query('UPDATE "Server" SET status = $1::"ServerStatus", "updatedAt" = now() WHERE id = $2::uuid AND "nodeId" = $3::uuid', [st, sid, node.id]);
      broadcast(sid, { t: "status", d: st });
      return;
    }
    case "install.done": {
      const sid = String(d.serverId ?? "");
      if (!(await serverBelongsToNode(sid, node.id))) return;
      const ok = d.ok === true;
      await pool.query(
        `UPDATE "Server" SET status = $1::"ServerStatus", "installedAt" = CASE WHEN $4 THEN now() ELSE "installedAt" END, "updatedAt" = now()
         WHERE id = $2::uuid AND "nodeId" = $3::uuid`,
        [ok ? "OFFLINE" : "INSTALL_FAILED", sid, node.id, ok],
      );
      lastStatus.set(sid, ok ? "OFFLINE" : "INSTALL_FAILED");
      broadcast(sid, { t: "status", d: lastStatus.get(sid) });
      await audit(`node:${node.name}`, ok ? "server.install.done" : "server.install.failed", sid, {});
      return;
    }
    case "stats": {
      const sid = String(d.serverId ?? "");
      if (!(await serverBelongsToNode(sid, node.id))) return;
      const s = {
        cpu: Number(d.cpu) || 0,
        memBytes: Number(d.memBytes) || 0,
        memLimit: Number(d.memLimit) || 0,
        netRx: Number(d.netRx) || 0,
        netTx: Number(d.netTx) || 0,
        diskBytes: Number(d.diskBytes) || 0,
        ts: Date.now(),
      };
      await redis.set(`srv:${sid}:stats`, JSON.stringify(s), "EX", 45).catch(() => undefined);
      broadcast(sid, { t: "stats", d: s });
      return;
    }
    case "console.line": {
      const sid = String(d.serverId ?? "");
      const room = rooms.get(sid);
      if (!room || room.nodeId !== node.id) return;
      const line = String(d.line ?? "").slice(0, 8192);
      room.buf.push(line);
      if (room.buf.length > 500) room.buf.splice(0, room.buf.length - 500);
      broadcast(sid, { t: "line", d: line });
      return;
    }
    case "console.history": {
      const sid = String(d.serverId ?? "");
      const room = rooms.get(sid);
      if (!room || room.nodeId !== node.id || !Array.isArray(d.lines)) return;
      room.buf = (d.lines as unknown[]).slice(-500).map((l) => String(l).slice(0, 8192));
      room.hasHistory = true;
      for (const c of room.clients) {
        const m = clientMeta.get(c);
        if (m?.needsHistory) {
          m.needsHistory = false;
          sendJson(c, { t: "history", d: room.buf });
        }
      }
      return;
    }
    default:
      return;
  }
}

function onNodeConnect(node: { id: string; name: string }, ws: WebSocket): void {
  const old = nodes.get(node.id);
  if (old) old.ws.close(4000, "digantikan koneksi baru");
  const conn: NodeConn = { ...node, ws, alive: true };
  nodes.set(node.id, conn);
  void setPresence(node.id);
  log(`node ${node.name} terhubung`);
  // minta ulang langganan console untuk room yang sudah ada
  for (const [sid, room] of rooms) {
    if (room.nodeId === node.id) {
      room.hasHistory = false;
      ws.send(JSON.stringify({ type: "console.subscribe", data: { serverId: sid } }));
    }
  }
  const presenceTimer = setInterval(() => void setPresence(node.id), 20_000);
  const pingTimer = setInterval(() => {
    if (!conn.alive) return ws.terminate();
    conn.alive = false;
    ws.ping();
  }, 25_000);
  ws.on("pong", () => {
    conn.alive = true;
    void setPresence(node.id);
  });
  ws.on("message", (data: Buffer) => {
    conn.alive = true;
    onNodeMessage(conn, data.toString("utf8")).catch((e: Error) => log("node msg error:", e.message));
  });
  ws.on("close", () => {
    clearInterval(presenceTimer);
    clearInterval(pingTimer);
    if (nodes.get(node.id) === conn) {
      nodes.delete(node.id);
      void redis.del(`node:${node.id}:presence`).catch(() => undefined);
    }
    log(`node ${node.name} terputus`);
  });
  ws.on("error", () => undefined);
}

// ───────────── Klien (browser) ─────────────

function onClientConnect(ws: WebSocket, serverId: string, nodeId: string): void {
  let room = rooms.get(serverId);
  const created = !room;
  if (!room) {
    room = { nodeId, clients: new Set(), buf: [], hasHistory: false };
    rooms.set(serverId, room);
  }
  if (room.clients.size >= 20) {
    ws.close(4429, "terlalu banyak koneksi");
    return;
  }
  room.clients.add(ws);
  const meta: ClientMeta = { serverId, needsHistory: true, alive: true };
  clientMeta.set(ws, meta);
  sendJson(ws, { t: "hello", status: lastStatus.get(serverId) ?? null, nodeOnline: nodes.has(nodeId) });
  if (room.hasHistory) {
    meta.needsHistory = false;
    sendJson(ws, { t: "history", d: room.buf });
  } else if (created || room.clients.size === 1) {
    nodes.get(nodeId)?.ws.send(JSON.stringify({ type: "console.subscribe", data: { serverId } }));
  }
  const timer = setInterval(() => {
    if (!meta.alive) return ws.terminate();
    meta.alive = false;
    ws.ping();
  }, 30_000);
  ws.on("pong", () => {
    meta.alive = true;
  });
  ws.on("message", () => {
    meta.alive = true; // klien hanya baca; pesan masuk diabaikan
  });
  ws.on("close", () => {
    clearInterval(timer);
    const r = rooms.get(serverId);
    if (!r) return;
    r.clients.delete(ws);
    if (r.clients.size === 0) {
      rooms.delete(serverId);
      nodes.get(r.nodeId)?.ws.send(JSON.stringify({ type: "console.unsubscribe", data: { serverId } }));
    }
  });
  ws.on("error", () => undefined);
}

// ───────────── RPC dari API (Redis) ─────────────

sub.on("pmessage", (_pattern: string, channel: string, message: string) => {
  const nodeId = channel.slice("rpc:node:".length);
  let req: { requestId?: string; type?: string; data?: unknown };
  try {
    req = JSON.parse(message);
  } catch {
    return;
  }
  if (typeof req.requestId !== "string" || typeof req.type !== "string") return;
  const conn = nodes.get(nodeId);
  if (!conn || conn.ws.readyState !== WebSocket.OPEN) {
    void redis.publish(`rpc:reply:${req.requestId}`, JSON.stringify({ ok: false, data: { message: "Node sedang offline" } }));
    return;
  }
  conn.ws.send(JSON.stringify({ id: req.requestId, type: req.type, data: req.data }));
});
void sub.psubscribe("rpc:node:*");

// ───────────── HTTP + upgrade ─────────────

const server = http.createServer((req, res) => {
  if (req.url === "/healthz") {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ ok: true, nodes: nodes.size, rooms: rooms.size }));
    return;
  }
  res.writeHead(404);
  res.end();
});

const wssNode = new WebSocketServer({ noServer: true, maxPayload: 16 * 1024 * 1024 });
const wssClient = new WebSocketServer({ noServer: true, maxPayload: 64 * 1024 });

server.on("upgrade", (req: IncomingMessage, socket: Duplex, head: Buffer) => {
  void (async () => {
    try {
      const url = new URL(req.url ?? "/", "http://gateway");
      if (url.pathname === "/ws/node") {
        const ip = clientIp(req);
        if (tooManyFails(ip)) return reject(socket, 429, "Too Many Requests");
        const node = await authNode(req);
        if (!node) {
          noteFail(ip);
          return reject(socket, 401, "Unauthorized");
        }
        wssNode.handleUpgrade(req, socket, head, (ws: WebSocket) => onNodeConnect(node, ws));
        return;
      }
      if (url.pathname === "/ws/client") {
        if (req.headers.origin !== APP_ORIGIN) return reject(socket, 403, "Forbidden");
        const token = url.searchParams.get("token") ?? "";
        const { payload } = await jwtVerify(token, JWT_KEY, { algorithms: ["HS256"] });
        const sid = String(payload.sid ?? "");
        const nid = String(payload.nid ?? "");
        if (!UUID.test(sid) || !UUID.test(nid)) return reject(socket, 403, "Forbidden");
        wssClient.handleUpgrade(req, socket, head, (ws: WebSocket) => onClientConnect(ws, sid, nid));
        return;
      }
      reject(socket, 404, "Not Found");
    } catch {
      reject(socket, 401, "Unauthorized");
    }
  })();
});

server.listen(PORT, "0.0.0.0", () => log(`gateway mendengarkan di :${PORT}`));

for (const sig of ["SIGTERM", "SIGINT"] as const) {
  process.on(sig, () => {
    log("menutup gateway...");
    server.close();
    void redis.quit();
    void sub.quit();
    void pool.end().finally(() => process.exit(0));
  });
}
__KV_EOF__

emit 'apps/gateway/tsconfig.json' <<'__KV_EOF__'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "ESNext",
    "moduleResolution": "Bundler",
    "strict": true,
    "esModuleInterop": true,
    "skipLibCheck": true,
    "noEmit": true,
    "types": ["node"]
  },
  "include": ["src"]
}
__KV_EOF__

emit 'apps/web/app/(app)/account/account-view.tsx' <<'__KV_EOF__'
"use client";
import { KeyRound, ShieldCheck, ShieldOff } from "lucide-react";
import * as React from "react";
import { CopyButton } from "@/components/copy-button";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input } from "@/components/ui/form";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { useUser } from "@/components/user-context";
import { api } from "@/lib/client";

export function AccountView() {
  const user = useUser();
  const toast = useToast();
  const [enabled, setEnabled] = React.useState(user.totpEnabled);
  const [setup, setSetup] = React.useState<null | { secret: string; qr: string }>(null);
  const [code, setCode] = React.useState("");
  const [recovery, setRecovery] = React.useState<string[] | null>(null);
  const [pw, setPw] = React.useState({ current: "", next: "" });
  const [dis, setDis] = React.useState({ password: "", code: "" });
  const [busy, setBusy] = React.useState<string | null>(null);

  const wrap = async (k: string, fn: () => Promise<void>) => {
    setBusy(k);
    try { await fn(); } catch (e) { toast.error(e instanceof Error ? e.message : "Gagal"); } finally { setBusy(null); }
  };

  return (
    <>
      <PageHeader title="Akun & keamanan" subtitle={`${user.username} · ${user.email}`} />
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <Card className="space-y-4 p-5">
          <div className="flex items-center justify-between"><h2 className="font-display text-lg font-semibold">Autentikasi dua faktor (TOTP)</h2>{enabled ? <Pill tone="ok"><ShieldCheck className="h-3 w-3" />Aktif</Pill> : <Pill><ShieldOff className="h-3 w-3" />Nonaktif</Pill>}</div>
          {!enabled && !setup && <><p className="text-sm text-muted">Tambahkan lapisan keamanan dengan aplikasi autentikator (Google Authenticator, Authy, dll).</p><Button variant="primary" loading={busy === "setup"} onClick={() => wrap("setup", async () => setSetup(await api("/api/auth/2fa/setup", { method: "POST" })))}>Aktifkan 2FA</Button></>}
          {!enabled && setup && (
            <form className="space-y-4" onSubmit={(e) => { e.preventDefault(); void wrap("enable", async () => { const r = await api<{ recoveryCodes: string[] }>("/api/auth/2fa/enable", { method: "POST", body: { code } }); setRecovery(r.recoveryCodes); setEnabled(true); setSetup(null); setCode(""); toast.success("2FA aktif"); }); }}>
              <p className="text-sm text-muted">Pindai QR berikut, lalu masukkan kode 6 digit.</p>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={setup.qr} alt="QR code 2FA" width={192} height={192} className="rounded-xl bg-white p-2" />
              <div className="flex items-center gap-2 font-mono text-xs"><span className="break-all">{setup.secret}</span><CopyButton text={setup.secret} /></div>
              <Field label="Kode dari aplikasi"><Input inputMode="numeric" maxLength={6} value={code} onChange={(e) => setCode(e.target.value)} placeholder="123456" required /></Field>
              <Button type="submit" variant="primary" loading={busy === "enable"}>Verifikasi &amp; aktifkan</Button>
            </form>
          )}
          {recovery && (
            <div className="space-y-2 rounded-xl border border-amber-400/30 bg-amber-400/10 p-4">
              <div className="flex items-center gap-2 text-sm font-medium text-amber-300"><KeyRound className="h-4 w-4" />Kode pemulihan (tampil sekali)</div>
              <div className="grid grid-cols-2 gap-1 font-mono text-sm">{recovery.map((c) => <span key={c}>{c}</span>)}</div>
              <CopyButton text={recovery.join("\n")} label="Salin semua" />
            </div>
          )}
          {enabled && !recovery && (
            <form className="space-y-3" onSubmit={(e) => { e.preventDefault(); void wrap("disable", async () => { await api("/api/auth/2fa/disable", { method: "POST", body: dis }); setEnabled(false); setDis({ password: "", code: "" }); toast.success("2FA dinonaktifkan"); }); }}>
              <p className="text-sm text-muted">Untuk menonaktifkan, konfirmasi dengan password dan kode saat ini.</p>
              <Field label="Password"><Input type="password" required value={dis.password} onChange={(e) => setDis({ ...dis, password: e.target.value })} autoComplete="current-password" /></Field>
              <Field label="Kode 2FA"><Input inputMode="numeric" maxLength={6} required value={dis.code} onChange={(e) => setDis({ ...dis, code: e.target.value })} /></Field>
              <Button type="submit" variant="danger" loading={busy === "disable"}>Nonaktifkan 2FA</Button>
            </form>
          )}
        </Card>

        <Card className="p-5">
          <h2 className="mb-4 font-display text-lg font-semibold">Ganti password</h2>
          <form className="space-y-4" onSubmit={(e) => { e.preventDefault(); void wrap("pw", async () => { await api("/api/auth/password", { method: "POST", body: pw }); setPw({ current: "", next: "" }); toast.success("Password diganti. Sesi lain dicabut."); }); }}>
            <Field label="Password saat ini"><Input type="password" required autoComplete="current-password" value={pw.current} onChange={(e) => setPw({ ...pw, current: e.target.value })} /></Field>
            <Field label="Password baru" hint="Minimal 12 karakter"><Input type="password" required autoComplete="new-password" value={pw.next} onChange={(e) => setPw({ ...pw, next: e.target.value })} /></Field>
            <Button type="submit" variant="primary" loading={busy === "pw"}>Simpan password</Button>
          </form>
        </Card>
      </div>
    </>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/account/page.tsx' <<'__KV_EOF__'
import { AccountView } from "./account-view";

export const metadata = { title: "Akun" };

export default function Page() {
  return <AccountView />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/audit/audit-admin.tsx' <<'__KV_EOF__'
"use client";
import { ChevronLeft, ChevronRight, Search } from "lucide-react";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card, Skeleton } from "@/components/ui/card";
import { Input } from "@/components/ui/form";
import { Pill } from "@/components/ui/status-badge";
import { useApi } from "@/lib/client";

interface Log { id: string; actorLabel: string; action: string; targetType: string | null; targetId: string | null; metadata: Record<string, unknown> | null; ip: string | null; createdAt: string }

export function AuditAdmin() {
  const [q, setQ] = React.useState("");
  const [dq, setDq] = React.useState("");
  const [page, setPage] = React.useState(1);
  React.useEffect(() => { const t = setTimeout(() => { setDq(q); setPage(1); }, 350); return () => clearTimeout(t); }, [q]);
  const { data, loading } = useApi<{ total: number; logs: Log[] }>(`/api/admin/audit?page=${page}&q=${encodeURIComponent(dq)}`, 10000);
  const pages = Math.max(1, Math.ceil((data?.total ?? 0) / 50));
  const tone = (a: string) => (a.includes("failed") || a.includes("delete") ? "bad" : a.startsWith("auth") ? "info" : a.includes("power") ? "warn" : "muted");
  return (
    <>
      <PageHeader title="Log audit" subtitle="Catatan semua aksi penting. Rahasia dan token tidak pernah disimpan." />
      <div className="relative mb-4 max-w-sm"><Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted" /><Input className="pl-9" placeholder="Filter aksi, mis. server.power" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Filter aksi" /></div>
      {loading ? <Skeleton className="h-64" /> : (
        <Card className="overflow-x-auto">
          <table className="w-full min-w-[760px] text-sm">
            <thead className="text-left text-xs uppercase tracking-wide text-muted"><tr><th className="p-3">Waktu</th><th className="p-3">Aktor</th><th className="p-3">Aksi</th><th className="p-3">Target</th><th className="p-3">IP</th><th className="p-3">Detail</th></tr></thead>
            <tbody>{data?.logs.map((l) => (
              <tr key={l.id} className="border-t border-fg/5 align-top hover:bg-fg/5">
                <td className="whitespace-nowrap p-3 text-xs text-muted">{new Date(l.createdAt).toLocaleString("id-ID")}</td>
                <td className="p-3">{l.actorLabel}</td>
                <td className="p-3"><Pill tone={tone(l.action)}>{l.action}</Pill></td>
                <td className="p-3 font-mono text-xs text-muted">{l.targetType ? `${l.targetType}:${(l.targetId ?? "").slice(0, 8)}` : "—"}</td>
                <td className="p-3 font-mono text-xs text-muted">{l.ip ?? "—"}</td>
                <td className="max-w-xs truncate p-3 font-mono text-[11px] text-muted" title={l.metadata ? JSON.stringify(l.metadata) : ""}>{l.metadata ? JSON.stringify(l.metadata) : ""}</td>
              </tr>))}
              {data?.logs.length === 0 && <tr><td colSpan={6} className="p-10 text-center text-muted">Tidak ada catatan</td></tr>}</tbody>
          </table>
        </Card>
      )}
      <div className="mt-4 flex items-center justify-between text-sm text-muted"><span>{data?.total ?? 0} catatan</span><div className="flex items-center gap-2"><Button size="sm" disabled={page <= 1} onClick={() => setPage(page - 1)} aria-label="Sebelumnya"><ChevronLeft className="h-4 w-4" /></Button><span>{page} / {pages}</span><Button size="sm" disabled={page >= pages} onClick={() => setPage(page + 1)} aria-label="Berikutnya"><ChevronRight className="h-4 w-4" /></Button></div></div>
    </>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/audit/page.tsx' <<'__KV_EOF__'
import { AuditAdmin } from "./audit-admin";

export const metadata = { title: "Log audit" };

export default function Page() {
  return <AuditAdmin />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/eggs/eggs-admin.tsx' <<'__KV_EOF__'
"use client";
import { Download, Egg as EggIcon, FileUp, FolderPlus, Pencil, Plus, Trash2 } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Confirm } from "@/components/ui/modal";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface EggRow {
  id: string;
  extId: number;
  name: string;
  description: string | null;
  author: string | null;
  dockerImage: string;
  startup: string;
  stopType: string;
  stopValue: string;
  nest: { id: string; extId: number; name: string } | null;
  variables: unknown[];
  _count: { servers: number };
}

const linkBtn = "inline-flex h-8 items-center gap-1.5 rounded-xl border border-fg/15 px-3 text-xs font-medium transition-colors hover:border-neon-cyan/50";

export function EggsAdmin() {
  const toast = useToast();
  const eggs = useApi<{ eggs: EggRow[] }>("/api/admin/eggs");
  const [del, setDel] = React.useState<EggRow | null>(null);

  // Kelompokkan per nest: "Nest — Egg" sesuai cara Pterodactyl menampilkan egg.
  const groups = React.useMemo(() => {
    const m = new Map<string, { title: string; items: EggRow[] }>();
    for (const e of eggs.data?.eggs ?? []) {
      const key = e.nest?.id ?? "none";
      const g = m.get(key) ?? { title: e.nest?.name ?? "Tanpa nest", items: [] };
      g.items.push(e);
      m.set(key, g);
    }
    return [...m.values()].sort((a, b) => a.title.localeCompare(b.title));
  }, [eggs.data]);

  const exportEgg = async (e: EggRow) => {
    try {
      const data = await api<Record<string, unknown>>(`/api/admin/eggs/${e.id}/export`);
      const blob = new Blob([JSON.stringify(data, null, 2)], { type: "application/json" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `${e.name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "egg"}.json`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal mengekspor");
    }
  };

  return (
    <>
      <PageHeader
        title="Egg"
        subtitle="Template server, dikelompokkan per nest. Format impor dan ekspor sama dengan Pterodactyl (PTDL_v2)."
        actions={
          <>
            <Link href="/admin/eggs/nests/new" className={linkBtn + " h-10 px-4 text-sm"}><FolderPlus className="h-4 w-4" />Nest baru</Link>
            <Link href="/admin/eggs/import" className={linkBtn + " h-10 px-4 text-sm"}><FileUp className="h-4 w-4" />Impor JSON</Link>
            <Link href="/admin/eggs/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] hover:bg-[#5ff7ff]"><Plus className="h-4 w-4" />Egg baru</Link>
          </>
        }
      />
      {eggs.loading ? (
        <Skeleton className="h-40" />
      ) : !eggs.data?.eggs.length ? (
        <EmptyState icon={<EggIcon className="mx-auto h-10 w-10" />} title="Belum ada egg" hint="Egg bawaan (Node.js & Minecraft) dibuat otomatis oleh installer. Kamu juga bisa mengimpor JSON egg Pterodactyl." />
      ) : (
        <div className="space-y-8">
          {groups.map((g) => (
            <section key={g.title} className="space-y-3">
              <div className="flex items-center gap-2">
                <h2 className="font-display text-base font-semibold">{g.title}</h2>
                <span className="text-xs text-muted">{g.items.length} egg</span>
                <span className="font-mono text-xs text-muted">ID nest {g.items[0]?.nest?.extId ?? "-"}</span>
              </div>
              <div className="grid grid-cols-1 gap-4 md:grid-cols-2 xl:grid-cols-3">
                {g.items.map((e) => (
                  <Card key={e.id} className="flex flex-col gap-3 p-5">
                    <div className="flex items-start justify-between gap-2">
                      <div className="min-w-0">
                        <div className="truncate font-display font-semibold">{g.title} — {e.name}</div>
                        <div className="truncate text-xs text-muted">{e.description ?? "Tanpa deskripsi"}{e.author ? ` · oleh ${e.author}` : ""}</div>
                      </div>
                      <Pill tone="info">{e._count.servers} server</Pill>
                    </div>
                    <div className="space-y-1 font-mono text-[11px] text-muted">
                      <div className="font-mono text-xs text-neon-cyan">ID egg {e.extId}</div>
                      <div className="truncate">image: {e.dockerImage}</div>
                      <div className="truncate">stop: {e.stopType === "SIGNAL" ? `sinyal ${e.stopValue}` : e.stopValue} · {e.variables.length} variabel</div>
                    </div>
                    <div className="mt-auto flex flex-wrap gap-2 border-t border-fg/10 pt-3">
                      <Link href={`/admin/eggs/${e.id}/edit`} className={linkBtn}><Pencil className="h-3.5 w-3.5" />Edit</Link>
                      <button onClick={() => void exportEgg(e)} className={linkBtn}><Download className="h-3.5 w-3.5" />Ekspor JSON</button>
                      <button onClick={() => setDel(e)} aria-label={`Hapus ${e.name}`} className="ml-auto inline-flex h-8 w-8 items-center justify-center rounded-xl text-red-400 hover:bg-red-500/10"><Trash2 className="h-3.5 w-3.5" /></button>
                    </div>
                  </Card>
                ))}
              </div>
            </section>
          ))}
        </div>
      )}

      <Confirm
        open={!!del}
        danger
        title="Hapus egg?"
        message={<>Egg <b>{del?.name}</b> akan dihapus (harus tanpa server).</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={async () => {
          try {
            await api(`/api/admin/eggs/${del!.id}`, { method: "DELETE" });
            void eggs.reload();
            toast.success("Dihapus");
          } catch (e) {
            toast.error(e instanceof Error ? e.message : "Gagal");
            throw e;
          }
        }}
      />
    </>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/eggs/page.tsx' <<'__KV_EOF__'
import { EggsAdmin } from "./eggs-admin";

export const metadata = { title: "Egg" };

export default function Page() {
  return <EggsAdmin />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/layout.tsx' <<'__KV_EOF__'
import { redirect } from "next/navigation";
import { currentSession } from "@/lib/session";

export const dynamic = "force-dynamic";

export default async function AdminLayout({ children }: { children: React.ReactNode }) {
  const s = await currentSession();
  if (!s || s.user.role !== "ADMIN") redirect("/dashboard");
  return <>{children}</>;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/locations/locations-admin.tsx' <<'__KV_EOF__'
"use client";
import { MapPin, Plus, Trash2 } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Confirm } from "@/components/ui/modal";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface Loc { id: string; extId: number; short: string; description: string | null; _count: { nodes: number } }

export function LocationsAdmin() {
  const toast = useToast();
  const { data, loading, reload } = useApi<{ locations: Loc[] }>("/api/admin/locations");
  const [del, setDel] = React.useState<Loc | null>(null);
  return (
    <>
      <PageHeader
        title="Lokasi"
        subtitle="Pengelompokan node berdasarkan wilayah atau datacenter."
        actions={
          <Link href="/admin/locations/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] transition-colors hover:bg-[#5ff7ff]">
            <Plus className="h-4 w-4" />Lokasi baru
          </Link>
        }
      />
      {loading ? (
        <Skeleton className="h-40" />
      ) : data?.locations.length === 0 ? (
        <EmptyState icon={<MapPin className="mx-auto h-10 w-10" />} title="Belum ada lokasi" hint="Contoh: id-jkt untuk Jakarta." action={<Link href="/admin/locations/new" className="text-sm font-medium text-neon-cyan hover:underline">Buat lokasi pertama</Link>} />
      ) : (
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
          {data?.locations.map((l) => (
            <Card key={l.id} className="flex items-center justify-between gap-3 p-4">
              <div className="min-w-0">
                <div className="flex items-center gap-2 font-mono font-semibold"><MapPin className="h-4 w-4 text-neon-cyan" /><span className="truncate">{l.short}</span></div>
                <div className="font-mono text-xs text-neon-cyan">ID {l.extId}</div>
                <div className="truncate text-xs text-muted">{l.description ?? "—"} · {l._count.nodes} node</div>
              </div>
              <button onClick={() => setDel(l)} aria-label={`Hapus ${l.short}`} className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-xl text-red-400 hover:bg-red-500/10"><Trash2 className="h-4 w-4" /></button>
            </Card>
          ))}
        </div>
      )}
      <Confirm
        open={!!del}
        danger
        title="Hapus lokasi?"
        message={<>Lokasi <b>{del?.short}</b> akan dihapus (harus tanpa node).</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={async () => {
          try {
            await api(`/api/admin/locations/${del!.id}`, { method: "DELETE" });
            void reload();
            toast.success("Dihapus");
          } catch (e) {
            toast.error(e instanceof Error ? e.message : "Gagal");
            throw e;
          }
        }}
      />
    </>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/locations/page.tsx' <<'__KV_EOF__'
import { LocationsAdmin } from "./locations-admin";

export const metadata = { title: "Lokasi" };

export default function Page() {
  return <LocationsAdmin />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/nodes/nodes-admin.tsx' <<'__KV_EOF__'
"use client";
import { motion } from "framer-motion";
import { Network, Pencil, Plus, Terminal, Trash2 } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Confirm } from "@/components/ui/modal";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";
import { formatMb } from "@/lib/utils";

interface NodeRow {
  id: string;
  extId: number;
  name: string;
  description: string | null;
  location: string;
  locationId: string;
  memoryMb: number;
  memoryOverallocate: number;
  diskMb: number;
  diskOverallocate: number;
  uploadLimitMb: number;
  usedMemoryMb: number;
  usedDiskMb: number;
  servers: number;
  allocations: number;
  daemonVersion: string | null;
  online: boolean;
}

function Meter({ used, total, label }: { used: number; total: number; label: string }) {
  const pct = total ? Math.min(100, (used / total) * 100) : 0;
  return (
    <div>
      <div className="mb-1.5 flex justify-between text-xs text-muted">
        <span>{label}</span>
        <span className="font-mono">{formatMb(used)} / {formatMb(total)}</span>
      </div>
      <div className="h-1.5 overflow-hidden rounded-full bg-fg/10">
        <motion.div className="h-full rounded-full bg-neon-cyan" initial={{ width: 0 }} animate={{ width: `${pct}%` }} transition={{ duration: 0.4 }} />
      </div>
    </div>
  );
}

export function NodesAdmin() {
  const toast = useToast();
  const nodes = useApi<{ nodes: NodeRow[] }>("/api/admin/nodes", 8000);
  const [del, setDel] = React.useState<NodeRow | null>(null);

  return (
    <>
      <PageHeader
        title="Node"
        subtitle="VPS fisik tempat container server berjalan. Daemon node terhubung keluar ke panel."
        actions={
          <Link href="/admin/nodes/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] transition-colors hover:bg-[#5ff7ff]">
            <Plus className="h-4 w-4" />Node baru
          </Link>
        }
      />
      {nodes.loading ? (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-2"><Skeleton className="h-52" /><Skeleton className="h-52" /></div>
      ) : nodes.data?.nodes.length === 0 ? (
        <EmptyState icon={<Network className="mx-auto h-10 w-10" />} title="Belum ada node" hint="Buat lokasi terlebih dulu, lalu tambahkan node dan jalankan perintah pemasangan di VPS node." action={<Link href="/admin/nodes/new" className="text-sm font-medium text-neon-cyan hover:underline">Buat node pertama</Link>} />
      ) : (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
          {nodes.data?.nodes.map((n) => (
            <Card key={n.id} className="space-y-5 p-5">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="truncate font-display text-lg font-semibold">{n.name}</div>
                  <div className="font-mono text-xs text-neon-cyan">ID {n.extId}</div>
                  <div className="text-xs text-muted">{n.location} · {n.servers} server · {n.allocations} port{n.daemonVersion ? ` · daemon v${n.daemonVersion}` : ""}</div>
                </div>
                <Pill tone={n.online ? "ok" : "bad"}><span className={`h-1.5 w-1.5 rounded-full bg-current ${n.online ? "animate-pulse" : ""}`} />{n.online ? "Online" : "Offline"}</Pill>
              </div>
              <Meter used={n.usedMemoryMb} total={Math.floor(n.memoryMb * (100 + n.memoryOverallocate) / 100)} label="RAM dialokasikan" />
              <Meter used={n.usedDiskMb} total={Math.floor(n.diskMb * (100 + n.diskOverallocate) / 100)} label="Disk dialokasikan" />
              <div className="flex flex-wrap gap-2 border-t border-fg/10 pt-4">
                <Link href={`/admin/nodes/${n.id}/ports`} className="inline-flex h-8 items-center gap-1.5 rounded-xl border border-fg/15 px-3 text-xs font-medium hover:border-neon-cyan/50"><Network className="h-3.5 w-3.5" />Port</Link>
                <Link href={`/admin/nodes/${n.id}/install`} className="inline-flex h-8 items-center gap-1.5 rounded-xl border border-fg/15 px-3 text-xs font-medium hover:border-neon-cyan/50"><Terminal className="h-3.5 w-3.5" />Perintah pasang</Link>
                <Link href={`/admin/nodes/${n.id}/edit`} className="inline-flex h-8 items-center gap-1.5 rounded-xl border border-fg/15 px-3 text-xs font-medium hover:border-neon-cyan/50"><Pencil className="h-3.5 w-3.5" />Edit</Link>
                <button onClick={() => setDel(n)} aria-label={`Hapus ${n.name}`} className="ml-auto inline-flex h-8 w-8 items-center justify-center rounded-xl text-red-400 hover:bg-red-500/10"><Trash2 className="h-3.5 w-3.5" /></button>
              </div>
            </Card>
          ))}
        </div>
      )}

      <Confirm
        open={!!del}
        danger
        title="Hapus node?"
        message={<>Node <b>{del?.name}</b> dan alokasi portnya akan dihapus. Node harus tidak memiliki server.</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={async () => {
          try {
            await api(`/api/admin/nodes/${del!.id}`, { method: "DELETE" });
            toast.success("Node dihapus");
            void nodes.reload();
          } catch (e) {
            toast.error(e instanceof Error ? e.message : "Gagal");
            throw e;
          }
        }}
      />
    </>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/nodes/page.tsx' <<'__KV_EOF__'
import { NodesAdmin } from "./nodes-admin";

export const metadata = { title: "Node" };

export default function Page() {
  return <NodesAdmin />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/servers/page.tsx' <<'__KV_EOF__'
import { ServersAdmin } from "./servers-admin";

export const metadata = { title: "Server (admin)" };

export default function Page() {
  return <ServersAdmin />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/servers/servers-admin.tsx' <<'__KV_EOF__'
"use client";
import { Plus, Server as ServerIcon } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { PowerButtons } from "@/components/power-buttons";
import { SuspendButton } from "@/components/suspend-button";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { StatusBadge } from "@/components/ui/status-badge";
import { useApi } from "@/lib/client";
import type { ServerDTO } from "@/lib/types";
import { formatMb, formatLimitMb } from "@/lib/utils";

export function ServersAdmin() {
  const servers = useApi<{ servers: ServerDTO[] }>("/api/servers", 6000);
  return (
    <>
      <PageHeader
        title="Server"
        subtitle="Semua server di platform."
        actions={
          <Link href="/admin/servers/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] transition-colors hover:bg-[#5ff7ff]">
            <Plus className="h-4 w-4" />Server baru
          </Link>
        }
      />
      {servers.loading ? (
        <Skeleton className="h-48" />
      ) : !servers.data?.servers.length ? (
        <EmptyState icon={<ServerIcon className="mx-auto h-10 w-10" />} title="Belum ada server" hint="Pastikan sudah ada node online dan port yang dialokasikan." action={<Link href="/admin/servers/new" className="text-sm font-medium text-neon-cyan hover:underline">Buat server pertama</Link>} />
      ) : (
        <Card className="overflow-x-auto">
          <table className="w-full min-w-[720px] text-sm">
            <thead className="text-left text-xs uppercase tracking-wide text-muted">
              <tr><th className="p-3">Nama</th><th className="p-3">Egg</th><th className="p-3">Node</th><th className="p-3">Resource</th><th className="p-3">Status</th><th className="p-3">Daya</th></tr>
            </thead>
            <tbody>
              {servers.data.servers.map((s) => (
                <tr key={s.id} className="border-t border-fg/5 hover:bg-fg/[0.03]">
                  <td className="p-3">
                    <Link href={`/servers/${s.id}`} className="font-medium hover:text-neon-cyan">{s.name}</Link>
                    <div className="font-mono text-[11px] text-muted">{s.address ? `${s.address.host}:${s.address.port}` : s.shortId}</div>
                  </td>
                  <td className="p-3 text-muted">{s.egg.name}</td>
                  <td className="p-3 text-muted">{s.node.name}{!s.node.online && <span className="text-amber-400"> (off)</span>}</td>
                  <td className="p-3 font-mono text-xs text-muted">{formatLimitMb(s.limits.memoryMb)} · {s.limits.cpuPercent > 0 ? `${s.limits.cpuPercent}%` : "Tanpa batas"} · {formatLimitMb(s.limits.diskMb)}</td>
                  <td className="p-3"><StatusBadge status={s.status} /></td>
                  <td className="p-3"><div className="flex flex-wrap items-center gap-2"><PowerButtons serverId={s.id} status={s.status} suspended={s.suspended} compact onDone={() => setTimeout(() => void servers.reload(), 1200)} /><SuspendButton serverId={s.id} suspended={s.suspended} compact onDone={() => setTimeout(() => void servers.reload(), 600)} /></div></td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}
    </>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/users/page.tsx' <<'__KV_EOF__'
import { UsersAdmin } from "./users-admin";

export const metadata = { title: "Pengguna" };

export default function Page() {
  return <UsersAdmin />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/users/users-admin.tsx' <<'__KV_EOF__'
"use client";
import { Pencil, Plus, Trash2, Users } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Confirm } from "@/components/ui/modal";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface U { id: string; email: string; username: string; role: "ADMIN" | "USER"; totpEnabled: boolean; createdAt: string; lockedUntil: string | null; _count: { servers: number } }

export function UsersAdmin() {
  const toast = useToast();
  const { data, loading, reload } = useApi<{ users: U[] }>("/api/admin/users");
  const [del, setDel] = React.useState<U | null>(null);

  return (
    <>
      <PageHeader
        title="Pengguna"
        subtitle="Akun admin dan pelanggan."
        actions={
          <Link href="/admin/users/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] hover:bg-[#5ff7ff]">
            <Plus className="h-4 w-4" />Pengguna baru
          </Link>
        }
      />
      {loading ? (
        <Skeleton className="h-48" />
      ) : !data?.users.length ? (
        <EmptyState icon={<Users className="mx-auto h-10 w-10" />} title="Belum ada pengguna" />
      ) : (
        <Card className="overflow-x-auto">
          <table className="w-full min-w-[640px] text-sm">
            <thead className="text-left text-xs uppercase tracking-wide text-muted">
              <tr><th className="p-3">Username</th><th className="p-3">Email</th><th className="p-3">Role</th><th className="p-3">2FA</th><th className="p-3">Server</th><th className="p-3 text-right">Aksi</th></tr>
            </thead>
            <tbody>
              {data.users.map((u) => (
                <tr key={u.id} className="border-t border-fg/5 hover:bg-fg/[0.03]">
                  <td className="p-3 font-medium">{u.username}{u.lockedUntil && new Date(u.lockedUntil) > new Date() && <Pill tone="bad" className="ml-2">terkunci</Pill>}</td>
                  <td className="p-3 text-muted">{u.email}</td>
                  <td className="p-3"><Pill tone={u.role === "ADMIN" ? "info" : "muted"}>{u.role === "ADMIN" ? "Admin" : "Pelanggan"}</Pill></td>
                  <td className="p-3">{u.totpEnabled ? <Pill tone="ok">aktif</Pill> : <Pill>off</Pill>}</td>
                  <td className="p-3">{u._count.servers}</td>
                  <td className="p-3 text-right">
                    <div className="inline-flex gap-1">
                      <Link href={`/admin/users/${u.id}/edit`} aria-label={`Edit ${u.username}`} className="inline-flex h-9 w-9 items-center justify-center rounded-xl hover:bg-fg/10"><Pencil className="h-4 w-4" /></Link>
                      <button onClick={() => setDel(u)} aria-label={`Hapus ${u.username}`} className="inline-flex h-9 w-9 items-center justify-center rounded-xl text-red-400 hover:bg-red-500/10"><Trash2 className="h-4 w-4" /></button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}
      <Confirm
        open={!!del}
        danger
        title="Hapus pengguna?"
        message={<>Akun <b>{del?.username}</b> akan dihapus (harus tanpa server).</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={async () => {
          try {
            await api(`/api/admin/users/${del!.id}`, { method: "DELETE" });
            void reload();
            toast.success("Dihapus");
          } catch (e) {
            toast.error(e instanceof Error ? e.message : "Gagal");
            throw e;
          }
        }}
      />
    </>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/dashboard/dashboard.tsx' <<'__KV_EOF__'
"use client";
import { motion } from "framer-motion";
import { Activity, Cpu, HardDrive, MemoryStick, Plus, Server as ServerIcon, ServerOff } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { useUser } from "@/components/user-context";
import { PageHeader } from "@/components/page-header";
import { PowerButtons } from "@/components/power-buttons";
import { TiltCard } from "@/components/tilt-card";
import { Button } from "@/components/ui/button";
import { Card, EmptyState, MotionCard, Skeleton } from "@/components/ui/card";
import { Counter } from "@/components/ui/counter";
import { StatusBadge } from "@/components/ui/status-badge";
import { CopyButton } from "@/components/copy-button";
import { useApi } from "@/lib/client";
import type { ServerDTO } from "@/lib/types";
import { formatBytes, formatMb } from "@/lib/utils";

// Server dianggap punya data live bila sedang aktif; server mati menampilkan "—", bukan angka sisa.
const isLive = (s: ServerDTO) => s.status === "RUNNING" || s.status === "STARTING" || s.status === "STOPPING";

interface Overview { nodes: number; nodesOnline: number; users: number }

function Bar({ value, tone }: { value: number; tone: string }) {
  return (
    <div className="h-1.5 overflow-hidden rounded-full bg-fg/10">
      <motion.div className={`h-full rounded-full ${tone}`} initial={{ width: 0 }} animate={{ width: `${Math.min(100, Math.max(0, value))}%` }} transition={{ duration: 0.6 }} />
    </div>
  );
}

export function Dashboard() {
  const user = useUser();
  const isAdmin = user.role === "ADMIN";
  const [scope, setScope] = React.useState<"mine" | "all">("mine");
  React.useEffect(() => {
    try {
      if (localStorage.getItem("kenverse.dashScope") === "all") setScope("all");
    } catch {
      /* penyimpanan diblokir: pakai default */
    }
  }, []);
  const pickScope = (v: "mine" | "all") => {
    setScope(v);
    try {
      localStorage.setItem("kenverse.dashScope", v);
    } catch {
      /* penyimpanan diblokir: pilihan hanya berlaku sesi ini */
    }
  };
  const effScope = isAdmin ? scope : "mine";
  const { data, loading, error, reload } = useApi<{ servers: ServerDTO[] }>(`/api/servers?scope=${effScope}`, 5000);
  const ov = useApi<Overview>(user.role === "ADMIN" ? "/api/admin/overview" : null, 15000);
  const servers = data?.servers ?? [];

  const running = servers.filter((s) => s.status === "RUNNING").length;
  const cpu = servers.reduce((a, s) => a + (s.stats?.cpu ?? 0), 0);
  const mem = servers.reduce((a, s) => a + (s.stats?.memBytes ?? 0), 0);
  const memLimit = servers.reduce((a, s) => a + s.limits.memoryMb, 0);

  // riwayat live untuk grafik (sampel tiap refresh)
  const [hist, setHist] = React.useState<{ t: string; cpu: number; mem: number }[]>([]);
  React.useEffect(() => {
    if (!data) return;
    const t = new Date().toLocaleTimeString("id-ID", { hour: "2-digit", minute: "2-digit", second: "2-digit" });
    setHist((h) => [...h.slice(-39), { t, cpu: Math.round(cpu * 10) / 10, mem: Math.round(mem / 1048576) }]);
  }, [data]); // eslint-disable-line react-hooks/exhaustive-deps

  const stats = [
    { label: "Total server", value: servers.length, icon: ServerIcon, tone: "text-neon-cyan" },
    { label: "Sedang berjalan", value: running, icon: Activity, tone: "text-emerald-400" },
    { label: "CPU terpakai", value: cpu, decimals: 1, suffix: "%", icon: Cpu, tone: "text-neon-violet" },
    { label: "RAM terpakai", text: formatBytes(mem), icon: MemoryStick, tone: "text-neon-pink" },
  ];

  return (
    <>
      <PageHeader
        title={`Halo, ${user.username} 👋`}
        subtitle={user.role === "ADMIN" && ov.data ? `${ov.data.nodesOnline}/${ov.data.nodes} node online · ${ov.data.users} pengguna` : "Ringkasan server kamu"}
        actions={user.role === "ADMIN" && <Link href="/admin/servers"><Button variant="primary"><Plus className="h-4 w-4" />Server baru</Button></Link>}
      />

      <div className="grid grid-cols-2 gap-3 sm:gap-4 lg:grid-cols-4">
        {stats.map((s, i) => (
          <MotionCard key={s.label} delay={i * 0.07} hover className="p-4 sm:p-5">
            <div className="flex items-center justify-between text-muted"><span className="text-xs font-medium uppercase tracking-wide">{s.label}</span><s.icon className={`h-4 w-4 ${s.tone}`} /></div>
            <div className="mt-3 font-display text-2xl font-bold sm:text-3xl">{loading ? <Skeleton className="h-8 w-16" /> : "text" in s ? s.text : <Counter value={s.value} decimals={s.decimals} suffix={s.suffix} />}</div>
          </MotionCard>
        ))}
      </div>

      <MotionCard delay={0.3} className="mt-4 p-4 sm:mt-6 sm:p-5">
        <div className="mb-3 flex items-center justify-between">
          <h2 className="font-display text-lg font-semibold">Aktivitas resource (live)</h2>
          <span className="flex items-center gap-1.5 text-xs text-muted"><span className="h-2 w-2 animate-pulse rounded-full bg-emerald-400" />diperbarui tiap 5 detik</span>
        </div>
        {hist.length < 2 ? (
          <div className="grid h-52 place-items-center px-6 text-center text-sm text-muted sm:h-64" role="status">Mengumpulkan data… grafik muncul setelah dua sampel (±5 detik).</div>
        ) : (
        <div className="h-52 sm:h-64">
          <ResponsiveContainer width="100%" height="100%">
            <AreaChart data={hist} margin={{ left: -12, right: 8, top: 8 }}>
              <defs>
                <linearGradient id="gcpu" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#22d3ee" stopOpacity={0.5} /><stop offset="1" stopColor="#22d3ee" stopOpacity={0} /></linearGradient>
                <linearGradient id="gmem" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#ec4899" stopOpacity={0.45} /><stop offset="1" stopColor="#ec4899" stopOpacity={0} /></linearGradient>
              </defs>
              <CartesianGrid stroke="rgb(148 163 184 / 0.15)" vertical={false} />
              <XAxis dataKey="t" tick={{ fill: "#94a3b8", fontSize: 11 }} tickLine={false} axisLine={false} minTickGap={40} />
              <YAxis yAxisId="l" tick={{ fill: "#94a3b8", fontSize: 11 }} tickLine={false} axisLine={false} unit="%" />
              <YAxis yAxisId="r" orientation="right" tick={{ fill: "#94a3b8", fontSize: 11 }} tickLine={false} axisLine={false} unit="M" />
              <Tooltip contentStyle={{ background: "rgb(8 10 18 / 0.92)", border: "1px solid rgb(255 255 255 / 0.12)", borderRadius: 12, color: "#e2e8f0" }} />
              <Area yAxisId="l" type="monotone" dataKey="cpu" name="CPU %" stroke="#22d3ee" strokeWidth={2} fill="url(#gcpu)" isAnimationActive={false} />
              <Area yAxisId="r" type="monotone" dataKey="mem" name="RAM MB" stroke="#ec4899" strokeWidth={2} fill="url(#gmem)" isAnimationActive={false} />
            </AreaChart>
          </ResponsiveContainer>
        </div>
        )}
      </MotionCard>

      <div className="mb-3 mt-8 flex flex-wrap items-center justify-between gap-3">
        <div className="flex flex-wrap items-center gap-3">
          <h2 className="font-display text-xl font-semibold">{effScope === "all" ? "Semua server" : "Server kamu"}</h2>
          {isAdmin && (
            <div role="group" aria-label="Tampilkan server" className="inline-flex rounded-xl border border-fg/15 bg-fg/[0.03] p-1 text-xs">
              {([["mine", "Server saya"], ["all", "Semua pengguna"]] as const).map(([v, label]) => (
                <button key={v} type="button" aria-pressed={effScope === v} onClick={() => pickScope(v)} className={`rounded-lg px-3 py-1.5 font-medium transition-colors ${effScope === v ? "bg-neon-cyan text-[#041014]" : "text-muted hover:text-fg"}`}>{label}</button>
              ))}
            </div>
          )}
        </div>
        <span className="text-sm text-muted">{formatMb(memLimit)} RAM dialokasikan</span>
      </div>
      {error && <Card className="mb-4 border-red-500/30 p-4 text-sm text-red-400">{error} <Button size="sm" variant="ghost" onClick={() => void reload()}>Coba lagi</Button></Card>}
      {loading ? (
        <div className="grid grid-cols-1 gap-4 md:grid-cols-2 xl:grid-cols-3">{[0, 1, 2].map((i) => <Skeleton key={i} className="h-44" />)}</div>
      ) : servers.length === 0 ? (
        <EmptyState icon={<ServerOff className="mx-auto h-10 w-10" />} title="Belum ada server" hint={user.role === "ADMIN" ? "Tambahkan node, lalu buat server pertama dari menu Admin → Server." : "Hubungi admin untuk dibuatkan server."} />
      ) : (
        <div className="grid grid-cols-1 gap-4 md:grid-cols-2 xl:grid-cols-3">
          {servers.map((s, i) => (
            <motion.div key={s.id} className="h-full" initial={{ opacity: 0, y: 16 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: i * 0.05 }}>
              <TiltCard className="h-full"><Card hover className="flex h-full flex-col gap-4 p-5">
                <div className="flex items-start justify-between gap-3">
                  <Link href={`/servers/${s.id}`} className="min-w-0 flex-1">
                    <div className="truncate font-display text-lg font-semibold hover:text-neon-cyan">{s.name}</div>
                    <div className="truncate text-xs text-muted">{s.egg.name} · Node: {s.node.name}</div>
                  </Link>
                  <div className="flex flex-col items-end gap-1"><StatusBadge status={s.status} />{s.suspended && <span className="rounded-full border border-red-400/30 bg-red-400/10 px-2 py-0.5 text-[10px] text-red-400">Ditangguhkan</span>}</div>
                </div>
                <div className="flex items-center justify-between gap-2 rounded-xl bg-fg/5 px-3 py-2 font-mono text-xs">
                  <span className="truncate">{s.address ? `${s.address.host}:${s.address.port}` : "—"}</span>
                  {s.address && <CopyButton text={`${s.address.host}:${s.address.port}`} />}
                </div>
                <div className="space-y-2.5 text-xs">
                  <div><div className="mb-1 flex justify-between text-muted"><span>CPU</span><span>{isLive(s) ? `${(s.stats?.cpu ?? 0).toFixed(1)}% / ${s.limits.cpuPercent > 0 ? `${s.limits.cpuPercent}%` : "tanpa batas"}` : "—"}</span></div><Bar value={isLive(s) && s.limits.cpuPercent > 0 ? ((s.stats?.cpu ?? 0) / s.limits.cpuPercent) * 100 : 0} tone="bg-neon-cyan" /></div>
                  <div><div className="mb-1 flex justify-between text-muted"><span>RAM</span><span>{isLive(s) ? `${formatBytes(s.stats?.memBytes ?? 0)} / ${s.limits.memoryMb > 0 ? formatMb(s.limits.memoryMb) : "tanpa batas"}` : "—"}</span></div><Bar value={isLive(s) && s.limits.memoryMb > 0 ? ((s.stats?.memBytes ?? 0) / (s.limits.memoryMb * 1048576)) * 100 : 0} tone="bg-neon-pink" /></div>
                </div>
                <div className="mt-auto flex items-center justify-between pt-1">
                  <PowerButtons serverId={s.id} status={s.status} suspended={s.suspended} compact onDone={() => setTimeout(() => void reload(), 1200)} />
                  {!s.node.online && <span className="flex items-center gap-1 text-xs text-amber-400"><HardDrive className="h-3 w-3" />node offline</span>}
                </div>
              </Card></TiltCard>
            </motion.div>
          ))}
        </div>
      )}
    </>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/dashboard/page.tsx' <<'__KV_EOF__'
import { Dashboard } from "./dashboard";

export const metadata = { title: "Dashboard" };

export default function Page() {
  return <Dashboard />;
}
__KV_EOF__

emit 'apps/web/app/(app)/layout.tsx' <<'__KV_EOF__'
import { redirect } from "next/navigation";
import { AppShell } from "@/components/app-shell";
import { currentSession } from "@/lib/session";

export const dynamic = "force-dynamic";

export default async function AppLayout({ children }: { children: React.ReactNode }) {
  const s = await currentSession();
  if (!s) redirect("/login");
  const u = s.user;
  return (
    <AppShell user={{ id: u.id, email: u.email, username: u.username, role: u.role, totpEnabled: u.totpEnabled }}>
      {children}
    </AppShell>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/servers/[id]/console-tab.tsx' <<'__KV_EOF__'
"use client";
import { ChevronRight, Cpu, HardDrive, MemoryStick, Network, Wifi, WifiOff } from "lucide-react";
import * as React from "react";
import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { Card } from "@/components/ui/card";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";
import type { LiveStats, ServerDTO, Status } from "@/lib/types";
import { cn, formatBytes, formatMb } from "@/lib/utils";

const FG: Record<number, string> = {
  30: "#6b7280", 31: "#f87171", 32: "#e5e5e5", 33: "#facc15", 34: "#60a5fa", 35: "#e879f9", 36: "#00f0ff", 37: "#e5e7eb",
  90: "#9ca3af", 91: "#fca5a5", 92: "#f5f5f5", 93: "#fde68a", 94: "#93c5fd", 95: "#f0abfc", 96: "#9ef7ff", 97: "#ffffff",
};
interface Span { text: string; color?: string; bold?: boolean }

function parseAnsi(line: string): Span[] {
  const clean = line.replace(/\x1b\[[0-9;?]*[A-Za-ln-z]/g, "").replace(/\x1b\][^\x07]*\x07/g, "");
  const out: Span[] = [];
  let color: string | undefined;
  let bold = false;
  let last = 0;
  const re = /\x1b\[([0-9;]*)m/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(clean))) {
    if (m.index > last) out.push({ text: clean.slice(last, m.index), color, bold });
    for (const c of (m[1] || "0").split(";").map(Number)) {
      if (c === 0) { color = undefined; bold = false; }
      else if (c === 1) bold = true;
      else if (c === 22) bold = false;
      else if (c === 39) color = undefined;
      else if (FG[c]) color = FG[c];
    }
    last = re.lastIndex;
  }
  if (last < clean.length) out.push({ text: clean.slice(last), color, bold });
  return out;
}

const Line = React.memo(function Line({ text }: { text: string }) {
  return (
    <div className="whitespace-pre-wrap break-all leading-relaxed">
      {parseAnsi(text).map((s, i) => (
        <span key={i} style={{ color: s.color, fontWeight: s.bold ? 700 : undefined }}>{s.text}</span>
      ))}
    </div>
  );
});

interface Pt { t: string; cpu: number; mem: number }

export function ConsoleTab({ server, status, onStatus }: { server: ServerDTO; status: Status; onStatus: (s: Status) => void }) {
  const toast = useToast();
  const [lines, setLines] = React.useState<string[]>([]);
  const [conn, setConn] = React.useState<"connecting" | "open" | "closed">("connecting");
  const [stats, setStats] = React.useState<LiveStats | null>(server.stats);
  const [hist, setHist] = React.useState<Pt[]>([]);
  const [cmd, setCmd] = React.useState("");
  const past = React.useRef<string[]>([]);
  const pastIdx = React.useRef(-1);
  const box = React.useRef<HTMLDivElement>(null);
  const input = React.useRef<HTMLInputElement>(null);
  const stick = React.useRef(true);
  const onStatusRef = React.useRef(onStatus);
  onStatusRef.current = onStatus;
  const id = server.id;

  React.useEffect(() => {
    let ws: WebSocket | null = null;
    let closed = false;
    let retry = 0;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const buf: string[] = [];
    const flush = setInterval(() => {
      if (!buf.length) return;
      const add = buf.splice(0);
      setLines((l) => {
        const n = l.concat(add);
        return n.length > 1000 ? n.slice(-1000) : n;
      });
    }, 100);

    const schedule = () => {
      if (closed) return;
      retry++;
      timer = setTimeout(connect, Math.min(1000 * 2 ** retry, 15000));
    };
    const connect = async () => {
      setConn("connecting");
      try {
        const { token } = await api<{ token: string }>(`/api/servers/${id}/ws`, { method: "POST" });
        const proto = location.protocol === "https:" ? "wss" : "ws";
        ws = new WebSocket(`${proto}://${location.host}/ws/client?token=${encodeURIComponent(token)}`);
        ws.onopen = () => { retry = 0; setConn("open"); };
        ws.onmessage = (ev) => {
          let m: { t: string; d?: any; status?: Status | null };
          try { m = JSON.parse(ev.data as string); } catch { return; }
          if (m.t === "hello" && m.status) onStatusRef.current(m.status);
          else if (m.t === "history") setLines((m.d as string[]).slice(-1000));
          else if (m.t === "line") buf.push(m.d as string);
          else if (m.t === "status") onStatusRef.current(m.d as Status);
          else if (m.t === "stats") {
            const s = m.d as LiveStats;
            setStats(s);
            setHist((h) => [...h.slice(-59), { t: new Date().toLocaleTimeString("id-ID", { minute: "2-digit", second: "2-digit" }), cpu: Math.round(s.cpu * 10) / 10, mem: Math.round(s.memBytes / 1048576) }]);
          }
        };
        ws.onclose = () => { setConn("closed"); schedule(); };
        ws.onerror = () => ws?.close();
      } catch {
        setConn("closed");
        schedule();
      }
    };
    void connect();
    return () => {
      closed = true;
      clearTimeout(timer);
      clearInterval(flush);
      ws?.close();
    };
  }, [id]);

  React.useEffect(() => {
    const el = box.current;
    if (el && stick.current) el.scrollTop = el.scrollHeight;
  }, [lines]);

  const send = async (e: React.FormEvent) => {
    e.preventDefault();
    const text = cmd.trim();
    input.current?.focus();
    if (!text) return;
    past.current = [text, ...past.current].slice(0, 50);
    pastIdx.current = -1;
    setCmd("");
    try {
      await api(`/api/servers/${id}/command`, { method: "POST", body: { text } });
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal mengirim perintah");
    }
    input.current?.focus();
  };
  const onKey = (e: React.KeyboardEvent) => {
    if (e.key === "ArrowUp") { e.preventDefault(); pastIdx.current = Math.min(pastIdx.current + 1, past.current.length - 1); setCmd(past.current[pastIdx.current] ?? ""); }
    if (e.key === "ArrowDown") { e.preventDefault(); pastIdx.current = Math.max(pastIdx.current - 1, -1); setCmd(pastIdx.current < 0 ? "" : past.current[pastIdx.current]); }
  };
  const focusInput = () => {
    if (!window.getSelection()?.toString()) input.current?.focus();
  };

  const live = status === "RUNNING" || status === "STARTING" || status === "STOPPING";
  const tiles = [
    { icon: Cpu, label: "CPU", value: live ? `${(stats?.cpu ?? 0).toFixed(1)}%` : "—", sub: server.limits.cpuPercent > 0 ? `batas ${server.limits.cpuPercent}%` : "tanpa batas" },
    { icon: MemoryStick, label: "RAM", value: live ? formatBytes(stats?.memBytes ?? 0) : "—", sub: server.limits.memoryMb > 0 ? `batas ${formatMb(server.limits.memoryMb)}` : "tanpa batas" },
    { icon: HardDrive, label: "Disk", value: formatBytes(stats?.diskBytes ?? 0), sub: server.limits.diskMb > 0 ? `batas ${formatMb(server.limits.diskMb)}` : "tanpa batas" },
    { icon: Network, label: "Jaringan", value: live ? `↓${formatBytes(stats?.netRx ?? 0)}` : "—", sub: live ? `↑${formatBytes(stats?.netTx ?? 0)}` : "tidak aktif" },
  ];
  const canType = status === "RUNNING" || status === "STARTING";

  return (
    <div className="space-y-4">
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        {tiles.map((t) => (
          <Card key={t.label} className="min-w-0 p-3 sm:p-4">
            <div className="flex items-center justify-between text-[11px] uppercase tracking-wide text-muted sm:text-xs">{t.label}<t.icon className="h-4 w-4 text-neon-cyan" /></div>
            <div className="mt-2 truncate font-display text-lg font-bold tabular-nums sm:text-xl">{t.value}</div>
            <div className="truncate text-xs text-muted">{t.sub}</div>
          </Card>
        ))}
      </div>

      <Card className="overflow-hidden">
        <div className="flex items-center justify-between gap-3 border-b border-fg/10 px-4 py-2.5 text-xs">
          <div className="flex min-w-0 items-center gap-2"><span className="h-2.5 w-2.5 rounded-full bg-fg/30" /><span className="h-2.5 w-2.5 rounded-full bg-fg/30" /><span className="h-2.5 w-2.5 rounded-full bg-neon-cyan" /><span className="ml-2 truncate font-mono text-muted">{server.shortId}@kenverse</span></div>
          <span className={cn("flex shrink-0 items-center gap-1.5 whitespace-nowrap", conn === "open" ? "text-neon-cyan" : "text-amber-300")}>
            {conn === "open" ? <Wifi className="h-3.5 w-3.5" /> : <WifiOff className="h-3.5 w-3.5" />}
            {conn === "open" ? "Terhubung" : conn === "connecting" ? "Menghubungkan…" : "Terputus, mencoba lagi…"}
          </span>
        </div>
        <div
          ref={box}
          onClick={focusInput}
          onScroll={(e) => { const el = e.currentTarget; stick.current = el.scrollHeight - el.scrollTop - el.clientHeight < 40; }}
          className="terminal h-[60dvh] min-h-[340px] cursor-text overflow-y-auto p-3 text-[12.5px] text-slate-100 sm:p-4 sm:text-[13px] lg:h-[66vh]"
          role="log"
          aria-live="off"
          aria-label="Output console"
        >
          {lines.length === 0 && <div className="text-slate-500">{conn === "open" ? "Belum ada output. Jalankan server untuk melihat log." : "Menunggu koneksi…"}</div>}
          {lines.map((l, i) => <Line key={i} text={l} />)}
        </div>
        <form onSubmit={send} className="flex items-center gap-2 border-t border-fg/10 bg-black px-3 py-3 sm:px-4">
          <ChevronRight className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden />
          <input
            ref={input}
            value={cmd}
            onChange={(e) => setCmd(e.target.value)}
            onKeyDown={onKey}
            placeholder={canType ? "Ketik perintah lalu Enter…" : "Server belum berjalan"}
            className="terminal w-full min-w-0 bg-transparent text-[14px] text-neon-cyan outline-none placeholder:text-slate-600"
            aria-label="Perintah console"
            autoComplete="off"
            autoCapitalize="off"
            spellCheck={false}
          />
        </form>
      </Card>

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        {([["cpu", "CPU (%)", "#00f0ff"], ["mem", "RAM (MB)", "#ffffff"]] as const).map(([key, title, color]) => (
          <Card key={key} className="p-4">
            <div className="mb-2 text-sm font-medium">{title}</div>
            {hist.length < 2 ? (
              <div className="grid h-36 place-items-center text-center text-xs text-muted" role="status">Mengumpulkan data… grafik muncul setelah dua sampel.</div>
            ) : (
            <div className="h-36">
              <ResponsiveContainer width="100%" height="100%">
                <AreaChart data={hist} margin={{ left: -18, right: 6, top: 4 }}>
                  <defs><linearGradient id={`g-${key}`} x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor={color} stopOpacity={0.4} /><stop offset="1" stopColor={color} stopOpacity={0} /></linearGradient></defs>
                  <CartesianGrid stroke="rgb(128 128 128 / 0.15)" vertical={false} />
                  <XAxis dataKey="t" hide />
                  <YAxis tick={{ fill: "#8c8c8c", fontSize: 10 }} tickLine={false} axisLine={false} domain={[0, key === "mem" && server.limits.memoryMb > 0 ? server.limits.memoryMb : "auto"]} />
                  <Tooltip contentStyle={{ background: "#000", border: "1px solid rgb(255 255 255 / 0.15)", borderRadius: 12, color: "#f5f5f5" }} />
                  <Area type="monotone" dataKey={key} stroke={color} strokeWidth={2} fill={`url(#g-${key})`} isAnimationActive={false} />
                </AreaChart>
              </ResponsiveContainer>
            </div>
            )}
          </Card>
        ))}
      </div>
    </div>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/servers/[id]/files-tab.tsx' <<'__KV_EOF__'
"use client";
import {
  Archive, ArrowUp, CheckSquare, ChevronDown, ChevronRight, File as FileIcon, FilePlus, Folder, FolderInput,
  FolderOpen, FolderPlus, Home, Image as ImageIcon, Pencil, RefreshCw, Save, Square, Trash2, Upload, X,
} from "lucide-react";
import dynamic from "next/dynamic";
import * as React from "react";
import { useTheme } from "@/components/theme";
import { Button } from "@/components/ui/button";
import { Card, Skeleton } from "@/components/ui/card";
import { Field, Input } from "@/components/ui/form";
import { Confirm, Modal } from "@/components/ui/modal";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";
import { cn, formatBytes } from "@/lib/utils";

const Editor = dynamic(() => import("@monaco-editor/react"), { ssr: false, loading: () => <Skeleton className="h-[420px]" /> });

interface Entry { name: string; isDir: boolean; size: number; mtime: number; mode: string; symlink: boolean }
type Kind = "newfile" | "newdir" | "rename" | "archive" | "move" | "extract";
interface ModalState { kind: Kind; target?: string }
interface JobStatus { jobId: string; state: "running" | "done" | "failed" | "canceled"; files: number; dirs: number; skipped: number; bytes: number; message?: string }

const PREVIEW_MAX = 2 * 1024 * 1024; // batas pratinjau/edit di browser (sama dengan daemon)

const join = (dir: string, name: string) => (dir === "/" ? "" : dir) + "/" + name;
const parentOf = (p: string) => p.split("/").slice(0, -1).join("/") || "/";
const baseName = (p: string) => p.split("/").pop() ?? p;
const extOf = (n: string) => n.split(".").pop()?.toLowerCase() ?? "";
const isArchive = (n: string) => /\.(zip|tar|tgz|tar\.gz)$/i.test(n);
const stemOf = (n: string) => n.replace(/\.(tar\.gz|tgz|tar|zip)$/i, "");
const todayStamp = () => new Date().toISOString().slice(0, 10);
const IMG: Record<string, string> = { png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp", bmp: "image/bmp" };
const LANG: Record<string, string> = {
  js: "javascript", mjs: "javascript", cjs: "javascript", ts: "typescript", json: "json", yml: "yaml", yaml: "yaml", md: "markdown",
  sh: "shell", py: "python", java: "java", xml: "xml", html: "html", css: "css", properties: "ini", ini: "ini", toml: "ini", txt: "plaintext", log: "plaintext",
};
const langOf = (n: string) => LANG[extOf(n)] ?? "plaintext";
const TITLE: Record<Kind, string> = {
  newfile: "File baru", newdir: "Folder baru", rename: "Ubah nama", archive: "Kompres ke arsip", move: "Pindah ke folder", extract: "Ekstrak arsip",
};

function TreeNode({ serverId, path, name, depth, cwd, onSelect, reloadKey }: { serverId: string; path: string; name: string; depth: number; cwd: string; onSelect: (p: string) => void; reloadKey: number }) {
  const [open, setOpen] = React.useState(path === "/");
  const [kids, setKids] = React.useState<Entry[] | null>(null);
  React.useEffect(() => {
    if (!open) return;
    api<{ entries: Entry[] }>(`/api/servers/${serverId}/files?path=${encodeURIComponent(path)}`)
      .then((d) => setKids(d.entries.filter((e) => e.isDir)))
      .catch(() => setKids([]));
  }, [open, path, serverId, reloadKey]);
  return (
    <div>
      <button
        onClick={() => { onSelect(path); setOpen((o) => !o || cwd !== path); }}
        className={cn("flex w-full items-center gap-1.5 rounded-lg px-2 py-1.5 text-left text-sm transition-colors hover:bg-fg/5", cwd === path && "bg-neon-cyan/15")}
        style={{ paddingLeft: 8 + depth * 12 }}
      >
        {open ? <ChevronDown className="h-3.5 w-3.5 shrink-0 text-muted" aria-hidden /> : <ChevronRight className="h-3.5 w-3.5 shrink-0 text-muted" aria-hidden />}
        <Folder className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden />
        <span className="truncate">{name}</span>
      </button>
      {open && kids?.map((k) => <TreeNode key={k.name} serverId={serverId} path={join(path, k.name)} name={k.name} depth={depth + 1} cwd={cwd} onSelect={onSelect} reloadKey={reloadKey} />)}
    </div>
  );
}

export function FilesTab({ serverId }: { serverId: string }) {
  const toast = useToast();
  const { dark } = useTheme();
  const [cwd, setCwd] = React.useState("/");
  const [entries, setEntries] = React.useState<Entry[] | null>(null);
  const [err, setErr] = React.useState<string | null>(null);
  const [reloadKey, setReloadKey] = React.useState(0);
  const [file, setFile] = React.useState<{ path: string; content: string; original: string } | null>(null);
  const [image, setImage] = React.useState<{ path: string; src: string } | null>(null);
  const [saving, setSaving] = React.useState(false);
  const [sel, setSel] = React.useState<Set<string>>(() => new Set());
  const [modal, setModal] = React.useState<ModalState | null>(null);
  const [nameVal, setNameVal] = React.useState("");
  const [busy, setBusy] = React.useState(false);
  const [del, setDel] = React.useState<string[] | null>(null);
  const [progress, setProgress] = React.useState<string | null>(null);
  const [job, setJob] = React.useState<{ id: string; name: string } | null>(null);
  const [jobStatus, setJobStatus] = React.useState<JobStatus | null>(null);
  const [cancelling, setCancelling] = React.useState(false);
  const fileInput = React.useRef<HTMLInputElement>(null);
  const saveRef = React.useRef<() => void>(() => {});
  const openingRef = React.useRef(false); // cegah klik ganda membuka file/dialog berulang

  const dirty = !!file && file.content !== file.original;
  const names = (entries ?? []).map((e) => e.name);
  const allSel = names.length > 0 && names.every((n) => sel.has(n));
  const selPaths = [...sel].map((n) => join(cwd, n));
  const crumbs = cwd.split("/").filter(Boolean);

  const load = React.useCallback(async (p: string) => {
    setEntries(null);
    setErr(null);
    try {
      const d = await api<{ entries: Entry[] }>(`/api/servers/${serverId}/files?path=${encodeURIComponent(p)}`);
      setEntries(d.entries);
    } catch (e) {
      setErr(e instanceof Error ? e.message : "Gagal memuat");
      setEntries([]);
    }
  }, [serverId]);

  React.useEffect(() => { void load(cwd); }, [cwd, load, reloadKey]);
  React.useEffect(() => { setSel(new Set()); }, [cwd]);

  const refresh = () => setReloadKey((k) => k + 1);

  // Polling status job ekstrak sampai selesai, gagal, atau dibatalkan.
  const jobId = job?.id;
  React.useEffect(() => {
    if (!jobId) return;
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const tick = async () => {
      try {
        const st = await api<JobStatus>(`/api/servers/${serverId}/files/jobs/${jobId}`);
        if (cancelled) return;
        if (st.state === "running") {
          setJobStatus(st);
          timer = setTimeout(tick, 800);
          return;
        }
        setJob(null);
        setJobStatus(null);
        setCancelling(false);
        setReloadKey((k) => k + 1);
        if (st.state === "done") {
          toast.success(`Diekstrak ${st.files} file${st.skipped ? `, ${st.skipped} dilewati (symlink atau tidak aman)` : ""}`);
        } else if (st.state === "canceled") {
          toast.info("Ekstraksi dibatalkan. File yang sudah terekstrak tetap ada.");
        } else {
          toast.error(st.message ?? "Ekstraksi gagal");
        }
      } catch (x) {
        if (cancelled) return;
        setJob(null);
        setJobStatus(null);
        setCancelling(false);
        toast.error(x instanceof Error ? x.message : "Gagal memeriksa status ekstraksi");
      }
    };
    timer = setTimeout(tick, 300);
    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
    };
    // toast stabil dari provider; hanya id job yang memicu polling ulang
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [jobId, serverId]);

  const cancelJob = async () => {
    if (!job) return;
    setCancelling(true);
    try {
      await api(`/api/servers/${serverId}/files/jobs/${job.id}`, { method: "DELETE" });
    } catch (x) {
      setCancelling(false);
      toast.error(x instanceof Error ? x.message : "Gagal membatalkan");
    }
  };

  // Pindah folder / buka file lain: tanya dulu bila editor punya perubahan belum disimpan
  const go = (p: string) => {
    if (dirty && !confirm("Perubahan belum disimpan. Tutup editor?")) return;
    setFile(null);
    setImage(null);
    setCwd(p);
  };
  const up = () => { if (cwd !== "/") go(parentOf(cwd)); };

  const openEntry = async (e: Entry) => {
    const path = join(cwd, e.name);
    if (e.isDir) return go(path);
    if (openingRef.current) return;
    if (isArchive(e.name)) return openModal("extract", path, extractDefault(cwd, e.name));
    if (dirty && !confirm("Perubahan belum disimpan. Buka file lain?")) return;
    if (e.size > PREVIEW_MAX) {
      toast.info("File terlalu besar untuk dibuka di browser (maks 2 MB).");
      return;
    }
    openingRef.current = true;
    try {
      const d = await api<{ binary: boolean; content: string; data?: string }>(`/api/servers/${serverId}/files/content?path=${encodeURIComponent(path)}`);
      if (d.binary) {
        const mime = IMG[extOf(e.name)];
        if (mime && d.data) {
          setFile(null);
          setImage({ path, src: `data:${mime};base64,${d.data}` });
          return;
        }
        toast.info("File biner tidak bisa dilihat di browser.");
        return;
      }
      setImage(null);
      setFile({ path, content: d.content, original: d.content });
    } catch (x) {
      toast.error(x instanceof Error ? x.message : "Gagal membuka file");
    } finally {
      openingRef.current = false;
    }
  };

  const save = async () => {
    if (!file) return;
    setSaving(true);
    try {
      await api(`/api/servers/${serverId}/files/content`, { method: "PUT", body: { path: file.path, content: file.content } });
      setFile({ ...file, original: file.content });
      toast.success("File disimpan");
    } catch (x) {
      toast.error(x instanceof Error ? x.message : "Gagal menyimpan");
    } finally {
      setSaving(false);
    }
  };
  saveRef.current = () => void save();

  const fileOp = <T = unknown,>(body: object) => api<T>(`/api/servers/${serverId}/files/op`, { method: "POST", body });

  const runEach = async (paths: string[], make: (p: string) => object) => {
    let fail = 0;
    for (const p of paths) {
      try { await fileOp(make(p)); } catch { fail++; }
    }
    return fail;
  };
  const finish = (fail: number, okMsg: string) => {
    if (fail) toast.error(`${fail} item gagal diproses`);
    else toast.success(okMsg);
    setSel(new Set());
    refresh();
  };

  const openModal = (kind: Kind, target?: string, initial = "") => {
    setNameVal(initial);
    setModal({ kind, target });
  };

  const submit = async () => {
    if (!modal || busy) return;
    const v = nameVal.trim();
    setBusy(true);
    try {
      if (modal.kind === "archive") {
        if (!v || /[\\/]/.test(v)) return toast.error("Nama arsip tidak valid");
        const to = join(cwd, /\.(zip|tar\.gz)$/i.test(v) ? v : `${v}.zip`);
        await fileOp({ op: "archive", paths: selPaths, to });
        toast.success("Arsip dibuat");
        setSel(new Set());
        refresh();
      } else if (modal.kind === "extract") {
        if (!modal.target) return;
        const dir = v.replace(/^\/+|\/+$/g, "");
        if (/\\/.test(dir) || dir.split("/").includes("..")) return toast.error("Folder tujuan tidak valid");
        // Folder tujuan dihitung dari root; kosong berarti root (/).
        const to = "/" + dir;
        const r = await fileOp<{ jobId: string }>({ op: "extract", path: modal.target, to });
        setJob({ id: r.jobId, name: baseName(modal.target) });
        setSel(new Set());
      } else if (modal.kind === "move") {
        const dest = "/" + v.replace(/^\/+|\/+$/g, "");
        if (dest.split("/").includes("..")) return toast.error("Path tujuan tidak valid");
        if (dest !== "/") {
          try { await fileOp({ op: "mkdir", path: dest }); } catch { /* sudah ada */ }
        }
        const fail = await runEach(selPaths, (p) => ({ op: "rename", path: p, to: join(dest, baseName(p)) }));
        finish(fail, "Dipindahkan");
      } else {
        if (!v || v.includes("/") || v === "." || v === "..") return toast.error("Nama tidak valid");
        if (modal.kind === "newdir") await fileOp({ op: "mkdir", path: join(cwd, v) });
        else if (modal.kind === "newfile") await api(`/api/servers/${serverId}/files/content`, { method: "PUT", body: { path: join(cwd, v), content: "" } });
        else if (modal.target) await fileOp({ op: "rename", path: modal.target, to: join(cwd, v) });
        toast.success("Berhasil");
        refresh();
      }
      setModal(null);
    } catch (x) {
      toast.error(x instanceof Error ? x.message : "Gagal");
    } finally {
      setBusy(false);
    }
  };

  const doDelete = async () => {
    if (!del) return;
    const fail = await runEach(del, (p) => ({ op: "delete", path: p }));
    finish(fail, "Dihapus");
  };

  const toggle = (n: string) => {
    setSel((s) => {
      const x = new Set(s);
      if (x.has(n)) x.delete(n);
      else x.add(n);
      return x;
    });
  };
  const selectAll = () => setSel(allSel ? new Set() : new Set(names));

  const upload = async (files: FileList | null) => {
    if (!files) return;
    const CH = 1024 * 1024;
    try {
      for (const f of Array.from(files)) {
        const path = join(cwd, f.name);
        for (let off = 0; off < Math.max(f.size, 1); off += CH) {
          setProgress(`${f.name} — ${Math.min(100, Math.round(((off + CH) / Math.max(f.size, 1)) * 100))}%`);
          const last = off + CH >= f.size;
          await api(`/api/servers/${serverId}/files/upload?path=${encodeURIComponent(path)}&offset=${off}&size=${f.size}&last=${last ? 1 : 0}`, { method: "POST", raw: f.slice(off, off + CH) });
        }
      }
      toast.success("Unggah selesai");
      refresh();
    } catch (x) {
      toast.error(x instanceof Error ? x.message : "Unggah gagal");
    } finally {
      setProgress(null);
      if (fileInput.current) fileInput.current.value = "";
    }
  };

  const Tree = (
    <Card className="max-h-[70dvh] overflow-y-auto p-2">
      <TreeNode serverId={serverId} path="/" name="/ (root)" depth={0} cwd={cwd} onSelect={go} reloadKey={reloadKey} />
    </Card>
  );

  return (
    <div className="grid grid-cols-1 gap-4 lg:grid-cols-[240px_minmax(0,1fr)]">
      <div className="hidden lg:block">{Tree}</div>

      <Card className="min-w-0 overflow-hidden">
        {file ? (
          <div>
            <div className="flex flex-wrap items-center justify-between gap-2 border-b border-fg/10 px-3 py-2.5 sm:px-4">
              <div className="flex min-w-0 items-center gap-2 text-sm"><FileIcon className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden /><span className="truncate font-mono">{file.path}</span>{dirty && <span className="rounded-full border border-neon-cyan/40 px-2 py-0.5 text-[11px] text-neon-cyan">belum disimpan</span>}</div>
              <div className="flex gap-2">
                <Button size="sm" variant="primary" loading={saving} disabled={!dirty} onClick={() => void save()}><Save className="h-3.5 w-3.5" />Simpan</Button>
                <Button size="sm" variant="ghost" onClick={() => { if (!dirty || confirm("Buang perubahan?")) setFile(null); }}><X className="h-3.5 w-3.5" />Tutup</Button>
              </div>
            </div>
            <Editor
              height="60dvh"
              language={langOf(file.path)}
              theme={dark ? "vs-dark" : "light"}
              value={file.content}
              onChange={(v) => setFile((f) => (f ? { ...f, content: v ?? "" } : f))}
              onMount={(ed, monaco) => ed.addCommand(monaco.KeyMod.CtrlCmd | monaco.KeyCode.KeyS, () => saveRef.current())}
              options={{ minimap: { enabled: false }, fontSize: 13, fontFamily: "JetBrains Mono, monospace", scrollBeyondLastLine: false, automaticLayout: true, wordWrap: "on" }}
            />
          </div>
        ) : image ? (
          <div>
            <div className="flex items-center justify-between gap-2 border-b border-fg/10 px-3 py-2.5 sm:px-4">
              <span className="truncate font-mono text-sm">{image.path}</span>
              <Button size="sm" variant="ghost" onClick={() => setImage(null)}><X className="h-3.5 w-3.5" />Tutup</Button>
            </div>
            <div className="grid min-h-[300px] place-items-center bg-black p-4">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={image.src} alt={baseName(image.path)} className="max-h-[60dvh] max-w-full rounded-lg" />
            </div>
          </div>
        ) : (
          <div>
            <div className="flex flex-wrap items-center justify-between gap-2 border-b border-fg/10 px-3 py-2.5 sm:px-4">
              <nav className="flex min-w-0 items-center gap-1 overflow-x-auto text-sm" aria-label="Lokasi">
                <button onClick={() => go("/")} className="shrink-0 rounded p-1 text-neon-cyan hover:bg-fg/5" aria-label="Root"><Home className="h-4 w-4" aria-hidden /></button>
                {crumbs.map((c, i) => (
                  <React.Fragment key={i}>
                    <ChevronRight className="h-3 w-3 shrink-0 text-muted" aria-hidden />
                    <button onClick={() => go("/" + crumbs.slice(0, i + 1).join("/"))} className="shrink-0 rounded px-1.5 py-0.5 hover:bg-fg/5">{c}</button>
                  </React.Fragment>
                ))}
              </nav>
              <div className="flex flex-wrap gap-2">
                <Button size="sm" variant="ghost" onClick={up} disabled={cwd === "/"} aria-label="Naik satu folder" className="whitespace-nowrap"><ArrowUp className="h-3.5 w-3.5" /><span className="whitespace-nowrap">Naik</span></Button>
                <Button size="sm" variant="ghost" onClick={refresh} aria-label="Muat ulang"><RefreshCw className="h-3.5 w-3.5" /></Button>
                <Button size="sm" onClick={() => openModal("newfile")}><FilePlus className="h-3.5 w-3.5" /><span className="hidden sm:inline">File</span></Button>
                <Button size="sm" onClick={() => openModal("newdir")}><FolderPlus className="h-3.5 w-3.5" /><span className="hidden sm:inline">Folder</span></Button>
                <Button size="sm" variant="primary" onClick={() => fileInput.current?.click()}><Upload className="h-3.5 w-3.5" />Unggah</Button>
                <input ref={fileInput} type="file" multiple hidden onChange={(e) => void upload(e.target.files)} />
              </div>
            </div>

            {sel.size > 0 && (
              <div className="flex flex-wrap items-center gap-2 border-b border-neon-cyan/30 bg-neon-cyan/10 px-3 py-2 text-sm sm:px-4">
                <span className="font-medium">{sel.size} dipilih</span>
                <Button size="sm" variant="ghost" onClick={selectAll}>{allSel ? "Batal pilih semua" : "Pilih semua"}</Button>
                <div className="ml-auto flex flex-wrap gap-2">
                  {sel.size === 1 && isArchive([...sel][0]) && (
                    <Button size="sm" onClick={() => { const n = [...sel][0]; openModal("extract", join(cwd, n), extractDefault(cwd, n)); }}><FolderOpen className="h-3.5 w-3.5" />Ekstrak</Button>
                  )}
                  <Button size="sm" onClick={() => openModal("move", undefined, cwd === "/" ? "" : cwd.slice(1))}><FolderInput className="h-3.5 w-3.5" />Pindah</Button>
                  <Button size="sm" onClick={() => openModal("archive", undefined, `arsip-${todayStamp()}.zip`)}><Archive className="h-3.5 w-3.5" />Kompres</Button>
                  <Button size="sm" variant="danger" onClick={() => setDel(selPaths)}><Trash2 className="h-3.5 w-3.5" />Hapus</Button>
                  <Button size="sm" variant="ghost" onClick={() => setSel(new Set())} aria-label="Kosongkan pilihan"><X className="h-3.5 w-3.5" /></Button>
                </div>
              </div>
            )}

            {job && (
              <div role="status" className="flex flex-wrap items-center justify-between gap-2 border-b border-neon-cyan/30 bg-neon-cyan/10 px-3 py-2 text-sm sm:px-4">
                <span className="min-w-0 truncate">
                  Mengekstrak <span className="font-mono">{job.name}</span>
                  {jobStatus ? ` — ${jobStatus.files} file${jobStatus.bytes ? `, ${formatBytes(jobStatus.bytes)}` : ""}` : "…"}
                </span>
                <Button size="sm" variant="ghost" loading={cancelling} disabled={cancelling} onClick={() => void cancelJob()}>Batalkan</Button>
              </div>
            )}
            {progress && <div className="border-b border-fg/10 bg-neon-cyan/10 px-4 py-2 text-xs text-neon-cyan">Mengunggah: {progress}</div>}
            {err && <div className="px-4 py-3 text-sm text-red-400">{err}</div>}

            <div className="max-h-[60dvh] overflow-auto lg:max-h-[62vh]">
              <table className="w-full text-sm">
                <thead className="sticky top-0 z-10 bg-bg/90 text-left text-xs uppercase tracking-wide text-muted backdrop-blur">
                  <tr>
                    <th className="w-10 px-3 py-2">
                      <button onClick={selectAll} aria-label="Pilih semua" className="grid place-items-center">
                        {allSel ? <CheckSquare className="h-4 w-4 text-neon-cyan" aria-hidden /> : <Square className="h-4 w-4" aria-hidden />}
                      </button>
                    </th>
                    <th className="px-2 py-2">Nama</th>
                    <th className="hidden px-2 py-2 sm:table-cell">Ukuran</th>
                    <th className="hidden px-2 py-2 md:table-cell">Diubah</th>
                    <th className="px-2 py-2 text-right">Aksi</th>
                  </tr>
                </thead>
                <tbody>
                  {entries === null && [0, 1, 2, 3].map((i) => <tr key={i}><td colSpan={5} className="px-4 py-2"><Skeleton className="h-6" /></td></tr>)}
                  {entries?.length === 0 && !err && <tr><td colSpan={5} className="px-4 py-10 text-center text-muted">Folder kosong</td></tr>}
                  {entries?.map((e) => {
                    const checked = sel.has(e.name);
                    return (
                      <tr key={e.name} className={cn("group border-t border-fg/5 hover:bg-fg/5", checked && "bg-neon-cyan/10")}>
                        <td className="px-3 py-2">
                          <button onClick={() => toggle(e.name)} aria-label={`Pilih ${e.name}`} className="grid place-items-center">
                            {checked ? <CheckSquare className="h-4 w-4 text-neon-cyan" aria-hidden /> : <Square className="h-4 w-4 text-muted" aria-hidden />}
                          </button>
                        </td>
                        <td className="px-2 py-2">
                          <button className="flex min-w-0 items-center gap-2 text-left" onClick={() => void openEntry(e)}>
                            {e.isDir ? <Folder className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden /> : isArchive(e.name) ? <Archive className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden /> : IMG[extOf(e.name)] ? <ImageIcon className="h-4 w-4 shrink-0 text-muted" aria-hidden /> : <FileIcon className="h-4 w-4 shrink-0 text-muted" aria-hidden />}
                            <span className="break-all">{e.name}</span>
                            {e.symlink && <span className="text-[10px] text-muted">symlink</span>}
                          </button>
                        </td>
                        <td className="hidden px-2 py-2 text-muted sm:table-cell">{e.isDir ? "—" : formatBytes(e.size)}</td>
                        <td className="hidden px-2 py-2 text-muted md:table-cell">{new Date(e.mtime * 1000).toLocaleString("id-ID", { dateStyle: "short", timeStyle: "short" })}</td>
                        <td className="px-2 py-2 text-right">
                          <div className="inline-flex gap-1">
                            {!e.isDir && isArchive(e.name) && (
                              <Button size="icon" variant="ghost" aria-label={`Ekstrak ${e.name}`} onClick={() => openModal("extract", join(cwd, e.name), extractDefault(cwd, e.name))}><FolderOpen className="h-3.5 w-3.5" /></Button>
                            )}
                            <Button size="icon" variant="ghost" aria-label={`Ubah nama ${e.name}`} onClick={() => openModal("rename", join(cwd, e.name), e.name)}><Pencil className="h-3.5 w-3.5" /></Button>
                            <Button size="icon" variant="ghost" aria-label={`Hapus ${e.name}`} onClick={() => setDel([join(cwd, e.name)])}><Trash2 className="h-3.5 w-3.5 text-red-400" /></Button>
                          </div>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>
        )}
      </Card>

      <Modal open={!!modal} onClose={() => { if (!busy) setModal(null); }} title={modal ? TITLE[modal.kind] : ""}>
        <form onSubmit={(e) => { e.preventDefault(); void submit(); }} className="space-y-4">
          <Field
            label={
              modal?.kind === "move" ? "Folder tujuan (dari root)"
                : modal?.kind === "archive" ? "Nama arsip"
                : modal?.kind === "extract" ? "Folder tujuan (dari root)"
                : "Nama"
            }
            hint={
              modal?.kind === "move" ? "Contoh: / untuk root, atau /plugins"
                : modal?.kind === "archive" ? `Dibuat di ${cwd}. Format dari akhiran: .zip atau .tar.gz`
                : modal?.kind === "extract" ? "Kosongkan untuk root (/). Folder dibuat bila belum ada; file dengan nama sama akan ditimpa."
                : undefined
            }
          >
            <Input value={nameVal} onChange={(e) => setNameVal(e.target.value)} autoFocus disabled={busy} />
          </Field>
          <div className="flex justify-end gap-2">
            <Button variant="ghost" onClick={() => setModal(null)} disabled={busy}>Batal</Button>
            <Button type="submit" variant="primary" loading={busy} disabled={busy}>{modal?.kind === "extract" ? "Ekstrak" : "Simpan"}</Button>
          </div>
        </form>
      </Modal>

      <Confirm
        open={!!del}
        danger
        title="Hapus permanen?"
        message={<>Yang akan dihapus ({del?.length ?? 0} item): <code className="break-all font-mono text-xs">{(del ?? []).slice(0, 5).join(", ")}{(del?.length ?? 0) > 5 ? " …" : ""}</code>. Tindakan ini tidak bisa dibatalkan.</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={doDelete}
      />
    </div>
  );
}

// Nama folder tujuan default untuk ekstrak: folder bernama sama dengan arsip, dari root.
function extractDefault(cwd: string, name: string): string {
  const stem = stemOf(name);
  return (cwd === "/" ? "" : cwd.slice(1) + "/") + stem;
}
__KV_EOF__

emit 'apps/web/app/(app)/servers/[id]/page.tsx' <<'__KV_EOF__'
import { ServerView } from "./server-view";

export const metadata = { title: "Server" };

export default function Page({ params }: { params: { id: string } }) {
  return <ServerView id={params.id} />;
}
__KV_EOF__

emit 'apps/web/app/(app)/servers/[id]/server-view.tsx' <<'__KV_EOF__'
"use client";
import { ArrowLeft, FolderOpen, HardDrive, Settings2, SquareTerminal } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { CopyButton } from "@/components/copy-button";
import { PowerButtons } from "@/components/power-buttons";
import { ReinstallButton } from "@/components/reinstall-button";
import { SuspendButton } from "@/components/suspend-button";
import { useUser } from "@/components/user-context";
import { Card, Skeleton } from "@/components/ui/card";
import { StatusBadge } from "@/components/ui/status-badge";
import { Tabs } from "@/components/ui/tabs";
import { useApi } from "@/lib/client";
import type { ServerDTO, Status } from "@/lib/types";
import { ConsoleTab } from "./console-tab";
import { FilesTab } from "./files-tab";
import { SettingsTab } from "./settings-tab";

export function ServerView({ id }: { id: string }) {
  const { data, error, loading, reload } = useApi<{ server: ServerDTO }>(`/api/servers/${id}`, 5000);
  const [tab, setTab] = React.useState("console");
  // Status dari WebSocket. Komponen anak TIDAK di-unmount saat refresh 5 detik,
  // sehingga fokus kolom ketik console tidak hilang.
  const [wsStatus, setWsStatus] = React.useState<Status | null>(null);
  const isAdmin = useUser().role === "ADMIN";

  if (loading && !data) return <div className="space-y-4"><Skeleton className="h-20" /><Skeleton className="h-[420px]" /></div>;
  if (error || !data) return <Card className="p-6 text-red-400">{error ?? "Server tidak ditemukan"} <Link href="/dashboard" className="underline">Kembali</Link></Card>;
  const s = data.server;
  const status = wsStatus ?? s.status;

  return (
    <div className="space-y-5">
      <Link href="/dashboard" className="inline-flex items-center gap-1.5 text-sm text-muted hover:text-fg"><ArrowLeft className="h-4 w-4" />Dashboard</Link>
      <Card className="flex flex-col gap-4 p-4 sm:flex-row sm:flex-wrap sm:items-center sm:justify-between sm:p-5">
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-3">
            <h1 className="truncate font-display text-xl font-bold sm:text-2xl">{s.name}</h1>
            <StatusBadge status={status} />
            {s.suspended && <span className="rounded-full border border-red-400/30 bg-red-400/10 px-2 py-0.5 text-xs text-red-400">Ditangguhkan</span>}
          </div>
          <div className="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted">
            <span>{s.egg.name}</span><span>·</span>
            <span className="inline-flex items-center gap-1"><HardDrive className="h-3 w-3" />{s.node.name}{!s.node.online && <span className="text-amber-300"> (offline)</span>}</span>
            {s.address && <span className="inline-flex items-center gap-2 font-mono text-fg/80">{s.address.host}:{s.address.port}<CopyButton text={`${s.address.host}:${s.address.port}`} /></span>}
          </div>
        </div>
        <PowerButtons serverId={s.id} status={status} suspended={s.suspended} onDone={() => setTimeout(() => void reload(), 1500)} />
      </Card>
      <div className="flex flex-wrap items-center gap-2">
        <ReinstallButton serverId={s.id} disabled={s.suspended} onDone={() => setTimeout(() => void reload(), 1500)} />
        {isAdmin && <SuspendButton serverId={s.id} suspended={s.suspended} onDone={() => void reload()} />}
      </div>
      {s.suspended && (
        <div className="rounded-2xl border border-red-400/30 bg-red-400/10 p-4 text-sm text-red-300">
          Server ini ditangguhkan admin. Tidak bisa dinyalakan sampai diaktifkan kembali{isAdmin ? " (klik Aktifkan di atas)." : ". Hubungi admin."}
        </div>
      )}

      <div className="-mx-4 overflow-x-auto px-4 sm:mx-0 sm:px-0">
        <Tabs id="server" value={tab} onChange={setTab} tabs={[
          { key: "console", label: "Konsol", icon: <SquareTerminal className="h-4 w-4" /> },
          { key: "files", label: "File", icon: <FolderOpen className="h-4 w-4" /> },
          { key: "settings", label: "Pengaturan", icon: <Settings2 className="h-4 w-4" /> },
        ]} />
      </div>

      <div className={tab === "console" ? "" : "hidden"}><ConsoleTab server={s} status={status} onStatus={setWsStatus} /></div>
      {tab === "files" && <FilesTab serverId={s.id} />}
      {tab === "settings" && <SettingsTab server={s} onSaved={() => void reload()} />}
    </div>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/servers/[id]/settings-tab.tsx' <<'__KV_EOF__'
"use client";
import { Save, Trash2 } from "lucide-react";
import { useRouter } from "next/navigation";
import * as React from "react";
import { useUser } from "@/components/user-context";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input, Select } from "@/components/ui/form";
import { Confirm } from "@/components/ui/modal";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";
import type { ServerDTO } from "@/lib/types";
import { formatMb, formatLimitMb } from "@/lib/utils";

export function SettingsTab({ server, onSaved }: { server: ServerDTO; onSaved: () => void }) {
  const user = useUser();
  const toast = useToast();
  const router = useRouter();
  const admin = user.role === "ADMIN";
  const [name, setName] = React.useState(server.name);
  const [vars, setVars] = React.useState<Record<string, string>>(Object.fromEntries(server.variables.map((v) => [v.envKey, v.value])));
  const [limits, setLimits] = React.useState(server.limits);
  const [busy, setBusy] = React.useState(false);
  const [delOpen, setDelOpen] = React.useState(false);

  const save = async () => {
    setBusy(true);
    try {
      const changed = Object.fromEntries(server.variables.filter((v) => v.editable && vars[v.envKey] !== v.value).map((v) => [v.envKey, vars[v.envKey]]));
      const r = await api<{ synced: boolean }>(`/api/servers/${server.id}`, {
        method: "PATCH",
        body: { name, ...(Object.keys(changed).length ? { variables: changed } : {}), ...(admin ? { limits } : {}) },
      });
      toast.success(r.synced ? "Tersimpan. Perubahan berlaku saat server dijalankan ulang." : "Tersimpan (node offline: akan disinkronkan saat server dijalankan).");
      onSaved();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal menyimpan");
    } finally {
      setBusy(false);
    }
  };

  const info: [string, string][] = [
    ["ID server", server.shortId],
    ["Template (egg)", server.egg.name],
    ["Node", `${server.node.name} (${server.node.location})`],
    ["Alamat", server.address ? `${server.address.host}:${server.address.port}` : "—"],
    ["RAM", formatLimitMb(server.limits.memoryMb)],
    ["CPU", server.limits.cpuPercent > 0 ? `${server.limits.cpuPercent}%` : "Tanpa batas"],
    ["Disk (batas lunak)", formatLimitMb(server.limits.diskMb)],
  ];

  return (
    <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
      <Card className="space-y-4 p-5">
        <h2 className="font-display text-lg font-semibold">Informasi</h2>
        <dl className="grid grid-cols-2 gap-x-4 gap-y-3 text-sm">
          {info.map(([k, v]) => (<React.Fragment key={k}><dt className="text-muted">{k}</dt><dd className="break-all font-mono text-xs">{v}</dd></React.Fragment>))}
        </dl>
      </Card>

      <Card className="space-y-4 p-5">
        <h2 className="font-display text-lg font-semibold">Pengaturan</h2>
        <Field label="Nama server"><Input value={name} onChange={(e) => setName(e.target.value)} maxLength={80} /></Field>
        {server.variables.map((v) => {
          const rules = v.rules ?? {};
          return (
            <Field key={v.id} label={v.name} hint={v.description ?? (v.editable ? undefined : "Hanya admin yang bisa mengubah")}>
              {rules.type === "enum" ? (
                <Select value={vars[v.envKey]} disabled={!v.editable} onChange={(e) => setVars({ ...vars, [v.envKey]: e.target.value })}>{(rules.options ?? []).map((o: string) => <option key={o}>{o}</option>)}</Select>
              ) : (
                <Input value={vars[v.envKey]} disabled={!v.editable} onChange={(e) => setVars({ ...vars, [v.envKey]: e.target.value })} />
              )}
            </Field>
          );
        })}
        {admin && (
          <div className="grid grid-cols-2 gap-3 rounded-xl border border-neon-violet/25 p-3">
            <div className="col-span-2 text-xs font-medium uppercase tracking-wide text-neon-violet">Batas resource (admin)</div>
            <Field label="RAM (MB)" hint="0 = tanpa batas"><Input type="number" min={0} value={limits.memoryMb} onChange={(e) => setLimits({ ...limits, memoryMb: Number(e.target.value) })} /></Field>
            <Field label="Swap (MB)" hint="-1 = tanpa batas · 0 = tanpa swap"><Input type="number" min={-1} value={limits.swapMb} onChange={(e) => setLimits({ ...limits, swapMb: Number(e.target.value) })} /></Field>
            <Field label="CPU (%)" hint="100 = 1 core · 0 = tanpa batas"><Input type="number" min={0} value={limits.cpuPercent} onChange={(e) => setLimits({ ...limits, cpuPercent: Number(e.target.value) })} /></Field>
            <Field label="Disk (MB)" hint="0 = tanpa batas"><Input type="number" min={0} value={limits.diskMb} onChange={(e) => setLimits({ ...limits, diskMb: Number(e.target.value) })} /></Field>
          </div>
        )}
        <Button variant="primary" loading={busy} onClick={() => void save()}><Save className="h-4 w-4" />Simpan perubahan</Button>
      </Card>

      {admin && (
        <Card className="space-y-3 border-red-500/30 p-5 lg:col-span-2">
          <h2 className="font-display text-lg font-semibold text-red-400">Zona berbahaya</h2>
          <p className="text-sm text-muted">Menghapus server akan menghentikan container dan menghapus seluruh file server di node.</p>
          <Button variant="danger" onClick={() => setDelOpen(true)}><Trash2 className="h-4 w-4" />Hapus server</Button>
        </Card>
      )}
      <Confirm open={delOpen} danger title="Hapus server ini?" message={<>Semua data <b>{server.name}</b> akan hilang permanen.</>} confirmLabel="Hapus permanen" onClose={() => setDelOpen(false)}
        onConfirm={async () => {
          try { await api(`/api/servers/${server.id}`, { method: "DELETE" }); toast.success("Server dihapus"); router.push("/dashboard"); }
          catch (e) { toast.error(e instanceof Error ? e.message : "Gagal menghapus"); throw e; }
        }} />
    </div>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/template.tsx' <<'__KV_EOF__'
"use client";
import { motion, useReducedMotion } from "framer-motion";

/** Transisi 3D setiap pindah halaman: naik, miring ke depan, dan membesar. Menghormati pengaturan reduced-motion. */
export default function Template({ children }: { children: React.ReactNode }) {
  const reduce = useReducedMotion();
  return (
    <motion.div
      style={{ transformPerspective: 1400, transformOrigin: "50% 0%" }}
      initial={reduce ? { opacity: 0 } : { opacity: 0, y: 22, rotateX: 12, scale: 0.97 }}
      animate={reduce ? { opacity: 1 } : { opacity: 1, y: 0, rotateX: 0, scale: 1 }}
      transition={{ duration: 0.55, ease: [0.22, 1, 0.36, 1] }}
    >
      {children}
    </motion.div>
  );
}
__KV_EOF__

emit 'apps/web/app/api/admin/allocations/[id]/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, notFound, route, uuid } from "@/lib/http";

export const dynamic = "force-dynamic";

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id);
  const a = await prisma.allocation.findUnique({ where: { id } });
  if (!a) throw notFound("Alokasi");
  if (a.serverId) throw new HttpError(409, "Alokasi sedang dipakai server", "in_use");
  await prisma.allocation.delete({ where: { id } });
  await audit({ user, ip, req }, "allocation.delete", "node", a.nodeId, { port: a.port });
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/admin/audit/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { route } from "@/lib/http";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "admin" }, async ({ req }) => {
  const sp = new URL(req.url).searchParams;
  const page = Math.max(1, Number(sp.get("page") ?? 1) || 1);
  const q = (sp.get("q") ?? "").slice(0, 60);
  const where = q ? { action: { contains: q } } : {};
  const [rows, total] = await Promise.all([
    prisma.auditLog.findMany({ where, orderBy: { id: "desc" }, skip: (page - 1) * 50, take: 50 }),
    prisma.auditLog.count({ where }),
  ]);
  return {
    total,
    page,
    logs: rows.map((r) => ({ ...r, id: String(r.id) })),
  };
});
__KV_EOF__

emit 'apps/web/app/api/admin/eggs/[id]/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";
import { eggBodySchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

export const PATCH = route({ auth: "admin", body: eggBodySchema }, async ({ body, params, user, req, ip }) => {
  const id = uuid(params.id, "Egg");
  const { variables, ...egg } = body;
  try {
    await prisma.$transaction(async (tx) => {
      await tx.egg.update({ where: { id }, data: { ...egg, installImage: egg.installImage || null } });
      const keys = variables.map((v) => v.envKey);
      await tx.eggVariable.deleteMany({ where: { eggId: id, envKey: { notIn: keys } } });
      for (const v of variables) {
        const data = { ...v, rules: v.rules as object };
        await tx.eggVariable.upsert({ where: { eggId_envKey: { eggId: id, envKey: v.envKey } }, update: data, create: { ...data, eggId: id } });
      }
    });
  } catch (e) {
    throw mapDbError(e);
  }
  await audit({ user, ip, req }, "egg.update", "egg", id, { name: egg.name });
  return { ok: true };
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id, "Egg");
  if ((await prisma.server.count({ where: { eggId: id } })) > 0) throw new HttpError(409, "Egg masih dipakai server", "in_use");
  await prisma.egg.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "egg.delete", "egg", id);
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/admin/eggs/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";
import { eggBodySchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "admin" }, async () => {
  const eggs = await prisma.egg.findMany({
    orderBy: [{ nest: { name: "asc" } }, { name: "asc" }],
    include: { nest: { select: { id: true, extId: true, name: true } }, variables: { orderBy: { name: "asc" } }, _count: { select: { servers: true } } },
  });
  return { eggs };
});

export const POST = route({ auth: "admin", body: eggBodySchema }, async ({ body, user, req, ip }) => {
  const { variables, ...egg } = body;
  try {
    const e = await prisma.egg.create({
      data: {
        ...egg,
        installImage: egg.installImage || null,
        variables: { create: variables.map((v) => ({ ...v, rules: v.rules as object })) },
      },
    });
    await audit({ user, ip, req }, "egg.create", "egg", e.id, { name: e.name });
    return { egg: e };
  } catch (e) {
    throw mapDbError(e);
  }
});
__KV_EOF__

emit 'apps/web/app/api/admin/locations/[id]/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";
import { descSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({ short: z.string().trim().regex(/^[a-z0-9-]{2,32}$/).optional(), description: descSchema });

export const PATCH = route({ auth: "admin", body }, async ({ body, params, user, req, ip }) => {
  try {
    const l = await prisma.location.update({ where: { id: uuid(params.id) }, data: body });
    await audit({ user, ip, req }, "location.update", "location", l.id);
    return { location: l };
  } catch (e) {
    throw mapDbError(e);
  }
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id);
  if ((await prisma.node.count({ where: { locationId: id } })) > 0) throw new HttpError(409, "Lokasi masih dipakai node", "in_use");
  await prisma.location.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "location.delete", "location", id);
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/admin/locations/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";
import { descSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({ short: z.string().trim().regex(/^[a-z0-9-]{2,32}$/, "huruf kecil, angka, strip (2-32)"), description: descSchema });

export const GET = route({ auth: "admin" }, async () => {
  const rows = await prisma.location.findMany({ orderBy: { short: "asc" }, include: { _count: { select: { nodes: true } } } });
  return { locations: rows };
});

export const POST = route({ auth: "admin", body }, async ({ body, user, req, ip }) => {
  try {
    const l = await prisma.location.create({ data: body });
    await audit({ user, ip, req }, "location.create", "location", l.id, { short: l.short });
    return { location: l };
  } catch (e) {
    throw mapDbError(e);
  }
});
__KV_EOF__

emit 'apps/web/app/api/admin/nodes/[id]/allocations/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route, uuid } from "@/lib/http";

export const dynamic = "force-dynamic";

const body = z
  .object({
    ip: z.string().ip(),
    portStart: z.number().int().min(1024).max(65535),
    portEnd: z.number().int().min(1024).max(65535),
    alias: z.string().trim().max(253).optional().nullable(),
  })
  .refine((v) => v.portEnd >= v.portStart && v.portEnd - v.portStart < 1000, "rentang port maksimal 1000");

export const GET = route({ auth: "admin" }, async ({ params, req }) => {
  const nodeId = uuid(params.id, "Node");
  const free = new URL(req.url).searchParams.get("free") === "1";
  const rows = await prisma.allocation.findMany({
    where: { nodeId, ...(free ? { serverId: null } : {}) },
    orderBy: [{ ip: "asc" }, { port: "asc" }],
    include: { server: { select: { id: true, name: true } } },
    take: 2000,
  });
  return { allocations: rows };
});

export const POST = route({ auth: "admin", body }, async ({ body, params, user, req, ip }) => {
  const nodeId = uuid(params.id, "Node");
  const data = [];
  for (let p = body.portStart; p <= body.portEnd; p++) data.push({ nodeId, ip: body.ip, port: p, alias: body.alias || null });
  const r = await prisma.allocation.createMany({ data, skipDuplicates: true });
  if (r.count === 0) throw new HttpError(409, "Semua port dalam rentang itu sudah ada", "conflict");
  await audit({ user, ip, req }, "allocation.create", "node", nodeId, { ip: body.ip, from: body.portStart, to: body.portEnd, count: r.count });
  return { created: r.count };
});
__KV_EOF__

emit 'apps/web/app/api/admin/nodes/[id]/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";
import { nodePatch } from "@/lib/schemas";

export const dynamic = "force-dynamic";

export const PATCH = route({ auth: "admin", body: nodePatch }, async ({ body, params, user, req, ip }) => {
  try {
    const n = await prisma.node.update({ where: { id: uuid(params.id) }, data: body });
    await audit({ user, ip, req }, "node.update", "node", n.id, { name: n.name });
    return { ok: true };
  } catch (e) {
    throw mapDbError(e);
  }
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id);
  if ((await prisma.server.count({ where: { nodeId: id } })) > 0) throw new HttpError(409, "Node masih memiliki server", "in_use");
  await prisma.node.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "node.delete", "node", id);
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/admin/nodes/[id]/token/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { route, uuid } from "@/lib/http";
import { createEnrollCommand, newNodeToken } from "@/lib/nodes";

export const dynamic = "force-dynamic";

/** Rotasi token: token lama langsung tidak berlaku untuk koneksi baru. */
export const POST = route({ auth: "admin", limit: { key: "node-token", max: 20, windowSec: 600 } }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id);
  const t = newNodeToken();
  await prisma.node.update({ where: { id }, data: { tokenId: t.tokenId, tokenHash: t.hash, tokenRotatedAt: new Date() } });
  await audit({ user, ip, req }, "node.token.rotate", "node", id);
  const enroll = await createEnrollCommand(id, t.token);
  return { token: t.token, installCommand: enroll.command, expiresInSec: enroll.expiresInSec };
});
__KV_EOF__

emit 'apps/web/app/api/admin/nodes/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";
import { createEnrollCommand, newNodeToken } from "@/lib/nodes";
import { redis } from "@/lib/redis";
import { nodeBody } from "@/lib/schemas";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "admin" }, async () => {
  const nodes = await prisma.node.findMany({
    orderBy: { name: "asc" },
    include: { location: true, _count: { select: { servers: true, allocations: true } } },
  });
  const usage = await prisma.server.groupBy({ by: ["nodeId"], _sum: { memoryMb: true, diskMb: true } });
  const out = [];
  for (const n of nodes) {
    const u = usage.find((x) => x.nodeId === n.id);
    out.push({
      id: n.id,
      name: n.name,
      description: n.description,
      location: n.location.short,
      locationId: n.locationId,
      memoryMb: n.memoryMb,
      memoryOverallocate: n.memoryOverallocate,
      diskMb: n.diskMb,
      diskOverallocate: n.diskOverallocate,
      uploadLimitMb: n.uploadLimitMb,
      usedMemoryMb: u?._sum.memoryMb ?? 0,
      usedDiskMb: u?._sum.diskMb ?? 0,
      servers: n._count.servers,
      allocations: n._count.allocations,
      daemonVersion: n.daemonVersion,
      lastSeenAt: n.lastSeenAt,
      online: (await redis().exists(`node:${n.id}:presence`)) === 1,
    });
  }
  return { nodes: out };
});

export const POST = route({ auth: "admin", body: nodeBody }, async ({ body, user, req, ip }) => {
  const t = newNodeToken();
  try {
    const n = await prisma.node.create({ data: { ...body, tokenId: t.tokenId, tokenHash: t.hash } });
    await audit({ user, ip, req }, "node.create", "node", n.id, { name: n.name });
    const enroll = await createEnrollCommand(n.id, t.token);
    // token ditampilkan SEKALI; setelah ini hanya hash yang tersimpan
    return { node: { id: n.id, name: n.name }, token: t.token, installCommand: enroll.command, expiresInSec: enroll.expiresInSec };
  } catch (e) {
    throw mapDbError(e);
  }
});
__KV_EOF__

emit 'apps/web/app/api/admin/overview/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { route } from "@/lib/http";
import { redis } from "@/lib/redis";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "admin" }, async () => {
  const [users, servers, nodes, eggs, byStatus] = await Promise.all([
    prisma.user.count(),
    prisma.server.count(),
    prisma.node.findMany({ select: { id: true } }),
    prisma.egg.count(),
    prisma.server.groupBy({ by: ["status"], _count: true }),
  ]);
  let online = 0;
  for (const n of nodes) if ((await redis().exists(`node:${n.id}:presence`)) === 1) online++;
  return {
    users,
    servers,
    eggs,
    nodes: nodes.length,
    nodesOnline: online,
    byStatus: Object.fromEntries(byStatus.map((r) => [r.status, r._count])),
  };
});
__KV_EOF__

emit 'apps/web/app/api/admin/users/[id]/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";
import { hashPassword } from "@/lib/password";
import { emailSchema, passwordSchema, usernameSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({
  email: emailSchema.optional(),
  username: usernameSchema.optional(),
  role: z.enum(["ADMIN", "USER"]).optional(),
  password: passwordSchema.optional(),
  resetTotp: z.boolean().optional(),
  unlock: z.boolean().optional(),
});

export const PATCH = route({ auth: "admin", body }, async ({ body, params, user, req, ip }) => {
  const id = uuid(params.id, "User");
  if (id === user!.id && body.role && body.role !== "ADMIN") throw new HttpError(400, "Tidak bisa menurunkan role akunmu sendiri", "validation");
  const data: Record<string, unknown> = {};
  if (body.email) data.email = body.email;
  if (body.username) data.username = body.username.toLowerCase();
  if (body.role) data.role = body.role;
  if (body.password) {
    data.passwordHash = await hashPassword(body.password);
  }
  if (body.resetTotp) Object.assign(data, { totpEnabled: false, totpSecretEnc: null, totpLastStep: null });
  if (body.unlock) Object.assign(data, { failedLogins: 0, lockedUntil: null });
  try {
    await prisma.$transaction(async (tx) => {
      await tx.user.update({ where: { id }, data });
      if (body.resetTotp) await tx.recoveryCode.deleteMany({ where: { userId: id } });
      if (body.password) await tx.session.deleteMany({ where: { userId: id } });
    });
  } catch (e) {
    throw mapDbError(e);
  }
  await audit({ user, ip, req }, "user.update", "user", id, { fields: Object.keys(body).filter((k) => k !== "password") });
  return { ok: true };
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id, "User");
  if (id === user!.id) throw new HttpError(400, "Tidak bisa menghapus akunmu sendiri", "validation");
  if ((await prisma.server.count({ where: { ownerId: id } })) > 0) throw new HttpError(409, "User masih memiliki server", "in_use");
  await prisma.user.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "user.delete", "user", id);
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/admin/users/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";
import { hashPassword } from "@/lib/password";
import { emailSchema, passwordSchema, usernameSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({ email: emailSchema, username: usernameSchema, password: passwordSchema, role: z.enum(["ADMIN", "USER"]).default("USER") });

export const GET = route({ auth: "admin" }, async () => {
  const users = await prisma.user.findMany({
    orderBy: { createdAt: "asc" },
    select: { id: true, email: true, username: true, role: true, totpEnabled: true, createdAt: true, lockedUntil: true, _count: { select: { servers: true } } },
  });
  return { users };
});

export const POST = route({ auth: "admin", body }, async ({ body, user, req, ip }) => {
  try {
    const u = await prisma.user.create({
      data: { email: body.email, username: body.username.toLowerCase(), role: body.role, passwordHash: await hashPassword(body.password) },
    });
    await audit({ user, ip, req }, "user.create", "user", u.id, { username: u.username, role: u.role });
    return { user: { id: u.id } };
  } catch (e) {
    throw mapDbError(e);
  }
});
__KV_EOF__

emit 'apps/web/app/api/auth/2fa/disable/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { decryptSecret } from "@/lib/crypto";
import { HttpError, route } from "@/lib/http";
import { verifyPassword } from "@/lib/password";
import { verifyTotp } from "@/lib/totp";

export const dynamic = "force-dynamic";

const body = z.object({ password: z.string().min(1).max(256), code: z.string().regex(/^\d{6}$/, "kode 6 digit") });

export const POST = route({ body, limit: { key: "2fa-disable", max: 10, windowSec: 600 } }, async ({ body, user, req, ip }) => {
  if (!user!.totpEnabled || !user!.totpSecretEnc) throw new HttpError(409, "2FA belum aktif", "bad_state");
  if (!(await verifyPassword(body.password, user!.passwordHash))) throw new HttpError(403, "Password salah", "bad_password");
  if (verifyTotp(decryptSecret(user!.totpSecretEnc), body.code) === null) throw new HttpError(400, "Kode salah", "bad_code");
  await prisma.$transaction([
    prisma.user.update({ where: { id: user!.id }, data: { totpEnabled: false, totpSecretEnc: null, totpLastStep: null } }),
    prisma.recoveryCode.deleteMany({ where: { userId: user!.id } }),
  ]);
  await audit({ user, ip, req }, "auth.2fa.disable", "user", user!.id);
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/auth/2fa/enable/route.ts' <<'__KV_EOF__'
import { randomBytes } from "node:crypto";
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { decryptSecret } from "@/lib/crypto";
import { HttpError, route } from "@/lib/http";
import { hashPassword } from "@/lib/password";
import { verifyTotp } from "@/lib/totp";

export const dynamic = "force-dynamic";

const body = z.object({ code: z.string().regex(/^\d{6}$/, "kode 6 digit") });

export const POST = route({ body, limit: { key: "2fa-enable", max: 10, windowSec: 600 } }, async ({ body, user, req, ip }) => {
  if (user!.totpEnabled || !user!.totpSecretEnc) throw new HttpError(409, "Mulai dari pengaturan 2FA terlebih dulu", "bad_state");
  const step = verifyTotp(decryptSecret(user!.totpSecretEnc), body.code);
  if (step === null) throw new HttpError(400, "Kode salah atau kedaluwarsa", "bad_code");
  const codes = Array.from({ length: 8 }, () => {
    const h = randomBytes(5).toString("hex");
    return `${h.slice(0, 5)}-${h.slice(5)}`;
  });
  const hashes = await Promise.all(codes.map((c) => hashPassword(c)));
  await prisma.$transaction([
    prisma.user.update({ where: { id: user!.id }, data: { totpEnabled: true, totpLastStep: step } }),
    prisma.recoveryCode.deleteMany({ where: { userId: user!.id } }),
    prisma.recoveryCode.createMany({ data: hashes.map((codeHash) => ({ userId: user!.id, codeHash })) }),
  ]);
  await audit({ user, ip, req }, "auth.2fa.enable", "user", user!.id);
  return { recoveryCodes: codes };
});
__KV_EOF__

emit 'apps/web/app/api/auth/2fa/setup/route.ts' <<'__KV_EOF__'
import QRCode from "qrcode";
import { prisma } from "@kenverse/db";
import { encryptSecret } from "@/lib/crypto";
import { HttpError, route } from "@/lib/http";
import { generateSecret, otpauthUri } from "@/lib/totp";

export const dynamic = "force-dynamic";

export const POST = route({ limit: { key: "2fa-setup", max: 10, windowSec: 600 } }, async ({ user }) => {
  if (user!.totpEnabled) throw new HttpError(409, "2FA sudah aktif", "already_enabled");
  const secret = generateSecret();
  await prisma.user.update({ where: { id: user!.id }, data: { totpSecretEnc: encryptSecret(secret) } });
  const uri = otpauthUri(user!.email, "kenverse", secret);
  const qr = await QRCode.toDataURL(uri, { margin: 1, width: 224 });
  return { secret, uri, qr };
});
__KV_EOF__

emit 'apps/web/app/api/auth/config/route.ts' <<'__KV_EOF__'
import { env } from "@/lib/env";
import { route } from "@/lib/http";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "none" }, async () => ({ allowRegistration: env().allowRegistration }));
__KV_EOF__

emit 'apps/web/app/api/auth/login/route.ts' <<'__KV_EOF__'
import { NextResponse } from "next/server";
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { decryptSecret, sha256Hex } from "@/lib/crypto";
import { HttpError, rateLimit, route } from "@/lib/http";
import { dummyHash, verifyPassword } from "@/lib/password";
import { createSession, setAuthCookies } from "@/lib/session";
import { verifyTotp } from "@/lib/totp";

export const dynamic = "force-dynamic";

const body = z.object({
  identifier: z.string().min(1).max(254),
  password: z.string().min(1).max(256),
  totp: z.string().max(20).optional(),
});

const MAX_FAILS = 5;
const LOCK_MIN = 15;

export const POST = route({ auth: "none", body, limit: { key: "login", max: 15, windowSec: 60 } }, async ({ body, req, ip }) => {
  const ident = body.identifier.trim();
  await rateLimit(`login-id:${sha256Hex(ident.toLowerCase())}`, 8, 300);

  const user = await prisma.user.findFirst({
    where: { OR: [{ email: { equals: ident, mode: "insensitive" } }, { username: { equals: ident, mode: "insensitive" } }] },
  });
  if (user?.lockedUntil && user.lockedUntil > new Date()) {
    throw new HttpError(423, "Akun dikunci sementara karena terlalu banyak percobaan gagal. Coba lagi nanti.", "locked");
  }

  const fail = async (reason: string): Promise<never> => {
    if (user) {
      const n = user.failedLogins + 1;
      await prisma.user.update({
        where: { id: user.id },
        data: n >= MAX_FAILS ? { failedLogins: 0, lockedUntil: new Date(Date.now() + LOCK_MIN * 60_000) } : { failedLogins: n },
      });
    }
    await audit({ user: null, ip, req }, "auth.login.failed", "user", user?.id, { reason, userExists: !!user });
    throw new HttpError(401, "Email/username atau password salah", "bad_credentials");
  };

  let valid = false;
  if (user) valid = await verifyPassword(body.password, user.passwordHash);
  else await verifyPassword(body.password, await dummyHash());
  if (!user || !valid) return fail("password");

  let totpStep: number | null = null;
  if (user.totpEnabled && user.totpSecretEnc) {
    const code = (body.totp ?? "").trim();
    if (!code) return NextResponse.json({ needTotp: true });
    if (/^\d{6}$/.test(code)) {
      totpStep = verifyTotp(decryptSecret(user.totpSecretEnc), code, Date.now(), user.totpLastStep);
      if (totpStep === null) return fail("totp");
    } else {
      // kode pemulihan sekali pakai
      const codes = await prisma.recoveryCode.findMany({ where: { userId: user.id, usedAt: null } });
      let used = false;
      for (const rc of codes) {
        if (await verifyPassword(code.toLowerCase(), rc.codeHash)) {
          await prisma.recoveryCode.update({ where: { id: rc.id }, data: { usedAt: new Date() } });
          used = true;
          break;
        }
      }
      if (!used) return fail("recovery");
    }
  }

  await prisma.user.update({
    where: { id: user.id },
    data: { failedLogins: 0, lockedUntil: null, ...(totpStep !== null ? { totpLastStep: totpStep } : {}) },
  });
  const s = await createSession(user.id, ip, req.headers.get("user-agent"));
  await audit({ user, ip, req }, "auth.login", "user", user.id);
  const res = NextResponse.json({ ok: true, user: { id: user.id, username: user.username, role: user.role } });
  setAuthCookies(res, s.token, s.csrf, s.expiresAt);
  return res;
});
__KV_EOF__

emit 'apps/web/app/api/auth/logout/route.ts' <<'__KV_EOF__'
import { NextResponse } from "next/server";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { route } from "@/lib/http";
import { clearAuthCookies } from "@/lib/session";

export const dynamic = "force-dynamic";

export const POST = route({}, async ({ session, user, req, ip }) => {
  if (session) await prisma.session.delete({ where: { id: session.id } }).catch(() => undefined);
  await audit({ user, ip, req }, "auth.logout");
  const res = NextResponse.json({ ok: true });
  clearAuthCookies(res);
  return res;
});
__KV_EOF__

emit 'apps/web/app/api/auth/me/route.ts' <<'__KV_EOF__'
import { NextResponse } from "next/server";
import { route } from "@/lib/http";
import { CSRF_COOKIE, csrfTokenFor } from "@/lib/session";
import { env } from "@/lib/env";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ user, session }) => {
  const csrf = csrfTokenFor(session!.csrfSecret);
  const res = NextResponse.json({
    user: { id: user!.id, email: user!.email, username: user!.username, role: user!.role, totpEnabled: user!.totpEnabled },
    csrf,
  });
  res.cookies.set(CSRF_COOKIE, csrf, { httpOnly: false, secure: env().secure, sameSite: "lax", path: "/", expires: session!.expiresAt });
  return res;
});
__KV_EOF__

emit 'apps/web/app/api/auth/password/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { hashPassword, verifyPassword } from "@/lib/password";
import { passwordSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({ current: z.string().min(1).max(256), next: passwordSchema });

export const POST = route({ body, limit: { key: "pwchange", max: 10, windowSec: 600 } }, async ({ body, user, session, req, ip }) => {
  if (!(await verifyPassword(body.current, user!.passwordHash))) throw new HttpError(403, "Password saat ini salah", "bad_password");
  if (body.next.toLowerCase() === user!.username.toLowerCase() || body.next.toLowerCase() === user!.email.toLowerCase()) {
    throw new HttpError(400, "Password tidak boleh sama dengan username/email", "validation");
  }
  await prisma.user.update({ where: { id: user!.id }, data: { passwordHash: await hashPassword(body.next) } });
  // sesi lain dicabut
  await prisma.session.deleteMany({ where: { userId: user!.id, id: { not: session!.id } } });
  await audit({ user, ip, req }, "auth.password.change", "user", user!.id);
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/auth/register/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { env } from "@/lib/env";
import { HttpError, mapDbError, route } from "@/lib/http";
import { hashPassword } from "@/lib/password";
import { emailSchema, passwordSchema, usernameSchema } from "@/lib/schemas";
import { audit } from "@/lib/audit";

export const dynamic = "force-dynamic";

const body = z.object({ email: emailSchema, username: usernameSchema, password: passwordSchema });

export const POST = route(
  { auth: "none", body, limit: { key: "register", max: 5, windowSec: 3600 } },
  async ({ body, req, ip }) => {
    if (!env().allowRegistration) throw new HttpError(403, "Pendaftaran ditutup. Hubungi admin.", "registration_closed");
    const passwordHash = await hashPassword(body.password);
    try {
      const u = await prisma.user.create({ data: { email: body.email, username: body.username.toLowerCase(), passwordHash } });
      await audit({ user: null, ip, req }, "auth.register", "user", u.id, { username: u.username }, u.username);
    } catch (e) {
      throw mapDbError(e);
    }
    return { ok: true };
  },
);
__KV_EOF__

emit 'apps/web/app/api/health/route.ts' <<'__KV_EOF__'
import { NextResponse } from "next/server";
import { prisma } from "@kenverse/db";
import { redis } from "@/lib/redis";

export const dynamic = "force-dynamic";

export async function GET() {
  try {
    await prisma.$queryRaw`SELECT 1`;
    await redis().ping();
    return NextResponse.json({ ok: true });
  } catch {
    return NextResponse.json({ ok: false }, { status: 503 });
  }
}
__KV_EOF__

emit 'apps/web/app/api/install/daemon/route.ts' <<'__KV_EOF__'
import { NextResponse } from "next/server";
import { HttpError, route } from "@/lib/http";
import { daemonBinary } from "@/lib/installScript";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "none", limit: { key: "dl-daemon", max: 20, windowSec: 60 } }, async ({ req }) => {
  const arch = new URL(req.url).searchParams.get("arch");
  if (arch !== "amd64" && arch !== "arm64") throw new HttpError(400, "arch harus amd64 atau arm64", "validation");
  const bin = await daemonBinary(arch);
  if (!bin) throw new HttpError(503, "Binary daemon tidak tersedia", "no_daemon");
  return new NextResponse(new Uint8Array(bin.buf), {
    headers: { "content-type": "application/octet-stream", "content-length": String(bin.buf.length), "x-sha256": bin.sha, "cache-control": "no-store" },
  });
});
__KV_EOF__

emit 'apps/web/app/api/install/node/[code]/route.ts' <<'__KV_EOF__'
import { NextResponse } from "next/server";
import { HttpError, rateLimit, route } from "@/lib/http";
import { buildNodeInstallScript, daemonBinary } from "@/lib/installScript";
import { consumeEnroll } from "@/lib/nodes";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";

export const dynamic = "force-dynamic";

/** Publik tetapi dilindungi kode sekali pakai (15 menit). Mengembalikan skrip bash. */
export const GET = route({ auth: "none", limit: { key: "install", max: 20, windowSec: 60 } }, async ({ params, req, ip }) => {
  const bin = { amd64: await daemonBinary("amd64"), arm64: await daemonBinary("arm64") };
  if (!bin.amd64 && !bin.arm64) {
    throw new HttpError(503, "Binary daemon tidak tersedia di panel (build daemon gagal). Jalankan: kenverse doctor", "no_daemon");
  }
  await rateLimit(`install-code:${ip}`, 30, 600);
  const e = await consumeEnroll(params.code);
  if (!e) throw new HttpError(404, "Kode pemasangan tidak valid atau sudah dipakai/kedaluwarsa. Buat ulang dari panel.", "not_found");
  const node = await prisma.node.findUnique({ where: { id: e.nodeId }, select: { name: true } });
  await audit({ user: null, ip, req }, "node.install.script", "node", e.nodeId, { node: node?.name }, "installer");
  const script = buildNodeInstallScript(e.token, { amd64: bin.amd64?.sha ?? "", arm64: bin.arm64?.sha ?? "" });
  return new NextResponse(script, { headers: { "content-type": "text/x-shellscript; charset=utf-8", "cache-control": "no-store" } });
});
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/command/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { audit } from "@/lib/audit";
import { route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const body = z.object({ text: z.string().min(1).max(4096).refine((t) => !/[\r\n\0]/.test(t), "tidak boleh berisi baris baru") });

export const POST = route({ body, limit: { key: "cmd", max: 120, windowSec: 60 } }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  await rpc(s.nodeId, "server.command", { serverId: s.id, text: body.text });
  // isi perintah tidak dicatat (bisa memuat rahasia); hanya panjangnya
  await audit({ user, ip, req }, "server.command", "server", s.id, { length: body.text.length });
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/files/content/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { audit } from "@/lib/audit";
import { route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ params, user, req }) => {
  const s = await getServerFor(user!, params.id);
  const path = (new URL(req.url).searchParams.get("path") ?? "").slice(0, 1024);
  return rpc(s.nodeId, "fs.read", { serverId: s.id, path });
});

const body = z.object({ path: z.string().min(1).max(1024), content: z.string().max(5 * 1024 * 1024) });

export const PUT = route({ body }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  const r = await rpc(s.nodeId, "fs.write", { serverId: s.id, path: body.path, content: body.content }, 30000);
  await audit({ user, ip, req }, "server.file.write", "server", s.id, { path: body.path, bytes: body.content.length });
  return r;
});
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/files/op/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { audit } from "@/lib/audit";
import { route, HttpError } from "@/lib/http";
import { PROTOCOL_VERSION } from "@/lib/protocol";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const p = z.string().min(1).max(1024);
const archiveName = p.refine((v) => /\.(zip|tar\.gz)$/i.test(v), "Nama arsip harus berakhiran .zip atau .tar.gz");
const body = z.discriminatedUnion("op", [
  z.object({ op: z.literal("rename"), path: p, to: p }),
  z.object({ op: z.literal("delete"), path: p }),
  z.object({ op: z.literal("mkdir"), path: p }),
  z.object({ op: z.literal("archive"), paths: z.array(p).min(1).max(500), to: archiveName }),
  z.object({ op: z.literal("extract"), path: p, to: p }),
]);

export const POST = route({ body }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  if (body.op === "extract") {
    // Cegah ekstrak ke daemon yang protokolnya berbeda (mis. node belum diperbarui).
    const info = await rpc<{ protocol: number; version: string }>(s.nodeId, "node.info", {}, 5000);
    if (info.protocol !== PROTOCOL_VERSION) {
      throw new HttpError(
        409,
        `Node perlu diperbarui: daemon v${info.version} (protokol ${info.protocol}), panel butuh protokol ${PROTOCOL_VERSION}. Pasang ulang daemon dari halaman Node.`,
        "node_outdated",
      );
    }
  }
  const r = await rpc(s.nodeId, `fs.${body.op}`, { serverId: s.id, ...body }, body.op === "extract" ? 15000 : 120000);
  await audit({ user, ip, req }, `server.file.${body.op}`, "server", s.id, {
    path: "path" in body ? body.path : undefined,
    to: body.op === "rename" || body.op === "archive" || body.op === "extract" ? body.to : undefined,
    count: "paths" in body ? body.paths.length : undefined,
  });
  return r;
});
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/files/route.ts' <<'__KV_EOF__'
import { route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ params, user, req }) => {
  const s = await getServerFor(user!, params.id);
  const path = (new URL(req.url).searchParams.get("path") ?? "/").slice(0, 1024);
  return rpc(s.nodeId, "fs.list", { serverId: s.id, path });
});
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/files/upload/route.ts' <<'__KV_EOF__'
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const CHUNK_MAX = 1024 * 1024 + 1024;

/**
 * Unggah per potongan (<= 1 MB) supaya tidak terkena batas body Cloudflare.
 * Query: path, offset, size (total), last=1 pada potongan terakhir.
 */
export const POST = route({ raw: true, limit: { key: "upload", max: 600, windowSec: 60 } }, async ({ params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  const q = new URL(req.url).searchParams;
  const path = (q.get("path") ?? "").slice(0, 1024);
  const offset = Number(q.get("offset") ?? NaN);
  const size = Number(q.get("size") ?? NaN);
  const last = q.get("last") === "1";
  if (!path || !Number.isInteger(offset) || offset < 0 || !Number.isFinite(size) || size < 0) {
    throw new HttpError(400, "Parameter unggahan tidak valid", "validation");
  }
  const limitBytes = s.node.uploadLimitMb * 1024 * 1024;
  if (size > limitBytes) throw new HttpError(413, `Ukuran file melebihi batas ${s.node.uploadLimitMb} MB`, "too_large");
  const buf = Buffer.from(await req.arrayBuffer());
  if (buf.length > CHUNK_MAX) throw new HttpError(413, "Potongan terlalu besar", "too_large");
  if (offset + buf.length > size) throw new HttpError(400, "Potongan melebihi ukuran yang dideklarasikan", "validation");
  const r = await rpc(s.nodeId, "fs.upload", { serverId: s.id, path, offset, last, data: buf.toString("base64") }, 30000);
  if (last) await audit({ user, ip, req }, "server.file.upload", "server", s.id, { path, bytes: size });
  return r;
});
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/power/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { buildDaemonConfig, getServerFor, serverInclude } from "@/lib/servers";

export const dynamic = "force-dynamic";

const body = z.object({ action: z.enum(["start", "stop", "restart", "kill"]) });

export const POST = route({ body }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  if (s.suspended && body.action !== "stop" && body.action !== "kill") {
    throw new HttpError(403, "Server ditangguhkan admin. Aktifkan dulu untuk menyalakan.", "suspended");
  }
  if (body.action === "start" || body.action === "restart") {
    // pastikan daemon memakai konfigurasi terbaru
    const fresh = await prisma.server.findUniqueOrThrow({ where: { id: s.id }, include: serverInclude });
    await rpc(s.nodeId, "server.sync", buildDaemonConfig(fresh));
  }
  await rpc(s.nodeId, "server.power", { serverId: s.id, action: body.action });
  await audit({ user, ip, req }, `server.power.${body.action}`, "server", s.id, { name: s.name });
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { isNodeOnline, rpc } from "@/lib/rpc";
import { checkValue, descSchema, envKeySchema, nameSchema } from "@/lib/schemas";
import { buildDaemonConfig, getServerFor, getStats, serverInclude, toDTO } from "@/lib/servers";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ params, user }) => {
  const s = await getServerFor(user!, params.id);
  const stats = await getStats([s.id]);
  return { server: await toDTO(s, user!, { stats: stats[s.id] }) };
});

const patch = z.object({
  name: nameSchema.optional(),
  description: descSchema,
  variables: z.record(envKeySchema, z.string().max(4096)).optional(),
  // hanya admin
  limits: z
    .object({
      memoryMb: z.number().int().min(0).max(4194304).refine((v) => v === 0 || v >= 64, "0 (tanpa batas) atau minimal 64"),
      swapMb: z.number().int().min(-1).max(4194304),
      cpuPercent: z.number().int().min(0).max(6400).refine((v) => v === 0 || v >= 5, "0 (tanpa batas) atau minimal 5"),
      diskMb: z.number().int().min(0).max(268435456).refine((v) => v === 0 || v >= 100, "0 (tanpa batas) atau minimal 100"),
    })
    .optional(),
});

export const PATCH = route({ body: patch }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  const admin = user!.role === "ADMIN";
  if (body.limits && !admin) throw new HttpError(403, "Hanya admin yang boleh mengubah batas resource", "forbidden");

  const changedVars: string[] = [];
  if (body.variables) {
    for (const [k, val] of Object.entries(body.variables)) {
      const ev = s.egg.variables.find((v) => v.envKey === k);
      if (!ev) throw new HttpError(400, `Variabel ${k} tidak dikenal`, "validation");
      if (!admin && !ev.userEditable) throw new HttpError(403, `Variabel ${ev.name} tidak boleh diubah`, "forbidden");
      const err = checkValue(ev.rules, val);
      if (err) throw new HttpError(400, `Variabel ${ev.name}: ${err}`, "validation");
      await prisma.serverVariable.upsert({
        where: { serverId_eggVariableId: { serverId: s.id, eggVariableId: ev.id } },
        update: { value: val },
        create: { serverId: s.id, eggVariableId: ev.id, value: val },
      });
      changedVars.push(k);
    }
  }
  await prisma.server.update({
    where: { id: s.id },
    data: {
      ...(body.name ? { name: body.name } : {}),
      ...(body.description !== undefined ? { description: body.description } : {}),
      ...(body.limits ?? {}),
    },
  });

  // sinkronkan ke daemon (jika offline, konfigurasi dikirim ulang otomatis saat server dijalankan)
  let synced = false;
  if (await isNodeOnline(s.nodeId)) {
    const fresh = await prisma.server.findUniqueOrThrow({ where: { id: s.id }, include: serverInclude });
    try {
      await rpc(s.nodeId, "server.sync", buildDaemonConfig(fresh));
      synced = true;
    } catch {
      synced = false;
    }
  }
  await audit({ user, ip, req }, "server.update", "server", s.id, { name: body.name, vars: changedVars, limits: body.limits });
  return { ok: true, synced };
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  const force = new URL(req.url).searchParams.get("force") === "1";
  if (await isNodeOnline(s.nodeId)) {
    await rpc(s.nodeId, "server.delete", { serverId: s.id }, 20000);
  } else if (!force) {
    throw new HttpError(503, "Node offline. Gunakan hapus paksa untuk menghapus data di panel saja (file di node tetap ada).", "node_offline");
  }
  await prisma.server.delete({ where: { id: s.id } });
  await audit({ user, ip, req }, "server.delete", "server", s.id, { name: s.name, force });
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/ws/route.ts' <<'__KV_EOF__'
import { SignJWT } from "jose";
import { env } from "@/lib/env";
import { route } from "@/lib/http";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

/** JWT pendek (60 detik) untuk membuka WebSocket console ke gateway. */
export const POST = route({ limit: { key: "ws-token", max: 60, windowSec: 60 } }, async ({ params, user }) => {
  const s = await getServerFor(user!, params.id);
  const key = new TextEncoder().encode(env().WS_JWT_SECRET);
  const token = await new SignJWT({ sid: s.id, nid: s.nodeId, uid: user!.id })
    .setProtectedHeader({ alg: "HS256" })
    .setIssuedAt()
    .setExpirationTime("60s")
    .sign(key);
  return { token };
});
__KV_EOF__

emit 'apps/web/app/api/servers/route.ts' <<'__KV_EOF__'
import { randomBytes } from "node:crypto";
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route } from "@/lib/http";
import { redis } from "@/lib/redis";
import { rpc } from "@/lib/rpc";
import { checkValue, descSchema, envKeySchema, nameSchema } from "@/lib/schemas";
import { buildDaemonConfig, getStats, serverInclude, toDTO } from "@/lib/servers";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ user, req }) => {
  // scope=mine: hanya server milik sendiri (admin sekalipun). Tanpa scope: admin melihat semua server.
  const scope = new URL(req.url).searchParams.get("scope");
  const all = user!.role === "ADMIN" && scope !== "mine";
  const rows = await prisma.server.findMany({
    where: all ? {} : { ownerId: user!.id },
    include: serverInclude,
    orderBy: { createdAt: "desc" },
  });
  const stats = await getStats(rows.map((r) => r.id));
  const online = new Map<string, boolean>();
  for (const nid of new Set(rows.map((r) => r.nodeId))) online.set(nid, (await redis().exists(`node:${nid}:presence`)) === 1);
  const servers = await Promise.all(rows.map((r) => toDTO(r, user!, { stats: stats[r.id], online: online.get(r.nodeId) })));
  return { servers };
});

const body = z.object({
  name: nameSchema,
  description: descSchema,
  ownerId: z.string().uuid(),
  nodeId: z.string().uuid(),
  eggId: z.string().uuid(),
  allocationId: z.string().uuid(),
  memoryMb: z.number().int().min(0).max(4194304).refine((v) => v === 0 || v >= 64, "0 (tanpa batas) atau minimal 64"),
  swapMb: z.number().int().min(-1).max(4194304).default(0),
  cpuPercent: z.number().int().min(0).max(6400).refine((v) => v === 0 || v >= 5, "0 (tanpa batas) atau minimal 5"),
  diskMb: z.number().int().min(0).max(268435456).refine((v) => v === 0 || v >= 100, "0 (tanpa batas) atau minimal 100"),
  variables: z.record(envKeySchema, z.string().max(4096)).default({}),
});

export const POST = route({ auth: "admin", body }, async ({ body, user, req, ip }) => {
  const [node, egg, owner, alloc] = await Promise.all([
    prisma.node.findUnique({ where: { id: body.nodeId } }),
    prisma.egg.findUnique({ where: { id: body.eggId }, include: { variables: true } }),
    prisma.user.findUnique({ where: { id: body.ownerId } }),
    prisma.allocation.findUnique({ where: { id: body.allocationId } }),
  ]);
  if (!node) throw new HttpError(404, "Node tidak ditemukan", "not_found");
  if (!egg) throw new HttpError(404, "Egg tidak ditemukan", "not_found");
  if (!owner) throw new HttpError(404, "Pemilik tidak ditemukan", "not_found");
  if (!alloc || alloc.nodeId !== node.id || alloc.serverId) throw new HttpError(409, "Alokasi tidak tersedia di node ini", "conflict");
  if (node.maintenance) throw new HttpError(409, "Node sedang maintenance", "conflict");

  // kapasitas node (dengan overallocate)
  const used = await prisma.server.aggregate({ where: { nodeId: node.id }, _sum: { memoryMb: true, diskMb: true } });
  const memCap = Math.floor((node.memoryMb * (100 + node.memoryOverallocate)) / 100);
  const diskCap = Math.floor((node.diskMb * (100 + node.diskOverallocate)) / 100);
  if ((used._sum.memoryMb ?? 0) + body.memoryMb > memCap) throw new HttpError(409, `Memori node tidak cukup (kapasitas ${memCap} MB)`, "capacity");
  if ((used._sum.diskMb ?? 0) + body.diskMb > diskCap) throw new HttpError(409, `Disk node tidak cukup (kapasitas ${diskCap} MB)`, "capacity");

  // validasi variabel egg
  const values: { eggVariableId: string; value: string }[] = [];
  for (const v of egg.variables) {
    const val = body.variables[v.envKey] ?? v.defaultValue;
    const err = checkValue(v.rules, val);
    if (err) throw new HttpError(400, `Variabel ${v.name}: ${err}`, "validation");
    values.push({ eggVariableId: v.id, value: val });
  }
  for (const k of Object.keys(body.variables)) {
    if (!egg.variables.some((v) => v.envKey === k)) throw new HttpError(400, `Variabel ${k} tidak dikenal oleh egg`, "validation");
  }

  let created = null;
  for (let i = 0; i < 5 && !created; i++) {
    try {
      created = await prisma.$transaction(async (tx) => {
        const s = await tx.server.create({
          data: {
            shortId: randomBytes(4).toString("hex"),
            name: body.name,
            description: body.description ?? null,
            ownerId: owner.id,
            nodeId: node.id,
            eggId: egg.id,
            memoryMb: body.memoryMb,
            swapMb: body.swapMb,
            cpuPercent: body.cpuPercent,
            diskMb: body.diskMb,
            primaryAllocationId: alloc.id,
            variables: { create: values },
          },
        });
        const claimed = await tx.allocation.updateMany({ where: { id: alloc.id, serverId: null }, data: { serverId: s.id } });
        if (claimed.count !== 1) throw new HttpError(409, "Alokasi baru saja dipakai server lain", "conflict");
        return s;
      });
    } catch (e) {
      if ((e as { code?: string }).code === "P2002" && i < 4 && !(await prisma.allocation.findFirst({ where: { id: alloc.id, serverId: { not: null } } }))) continue;
      throw mapDbError(e);
    }
  }
  if (!created) throw new HttpError(500, "Gagal membuat server", "internal");

  const full = await prisma.server.findUniqueOrThrow({ where: { id: created.id }, include: serverInclude });
  try {
    await rpc(node.id, "server.create", buildDaemonConfig(full), 20000);
  } catch (e) {
    // batalkan: hapus baris DB agar alokasi bebas lagi
    await prisma.server.delete({ where: { id: created.id } }).catch(() => undefined);
    throw e;
  }
  await audit({ user, ip, req }, "server.create", "server", created.id, { name: body.name, node: node.name, egg: egg.name });
  return { server: { id: created.id } };
});
__KV_EOF__

emit 'apps/web/app/globals.css' <<'__KV_EOF__'
@tailwind base;
@tailwind components;
@tailwind utilities;

/* Token warna: gelap sebagai default (ringan & kontras), terang tersedia lewat toggle. */
:root {
  --bg: 255 255 255;
  --fg: 17 19 24;
  --muted: 92 99 112;
  --surface: 255 255 255;
  --surface-solid: rgb(255 255 255 / 0.97);
  --glass: rgb(255 255 255 / 0.85);
  --glass-border: rgb(0 0 0 / 0.1);
  --glass-shadow: 0 1px 2px rgb(0 0 0 / 0.04), 0 8px 24px rgb(0 0 0 / 0.06);
  --field: rgb(0 0 0 / 0.03);
  --term-bg: rgb(12 12 12 / 0.97);
  color-scheme: light;
}
.dark {
  --bg: 9 10 13;
  --fg: 236 238 242;
  --muted: 148 154 166;
  --surface: 18 20 26;
  --surface-solid: rgb(18 20 26 / 0.97);
  --glass: rgb(22 25 32 / 0.9);
  --glass-border: rgb(255 255 255 / 0.09);
  --glass-shadow: 0 1px 2px rgb(0 0 0 / 0.5), 0 12px 32px rgb(0 0 0 / 0.45);
  --field: rgb(255 255 255 / 0.04);
  --term-bg: rgb(0 0 0 / 0.92);
  color-scheme: dark;
}

html { scroll-behavior: smooth; -webkit-text-size-adjust: 100%; }
html, body { overflow-x: hidden; }
body {
  background: rgb(var(--bg));
  color: rgb(var(--fg));
  font-family: Inter, ui-sans-serif, system-ui, sans-serif;
  -webkit-font-smoothing: antialiased;
  min-height: 100vh;
  min-height: 100dvh;
}

@layer components {
  /* Panel: solid & ringan. Blur hanya di layar lebar (lihat media query). */
  .glass {
    background: var(--glass);
    border: 1px solid var(--glass-border);
    box-shadow: var(--glass-shadow);
  }
  .glass-hover { transition: border-color .2s ease, background-color .2s ease; }
  .glass-hover:hover { border-color: rgb(0 240 255 / 0.4); }
  /* Aksen: warna solid (bukan gradien) agar selalu terbaca */
  .gradient-text { color: #22e4f5; }
  .field {
    width: 100%;
    background: var(--field);
    border: 1px solid var(--glass-border);
    border-radius: 0.6rem;
    padding: 0.6rem 0.8rem;
    font-size: 0.875rem;
    color: rgb(var(--fg));
    outline: none;
    transition: border-color .15s, box-shadow .15s;
  }
  .field:focus { border-color: #00f0ff; box-shadow: 0 0 0 3px rgb(0 240 255 / 0.2); }
  .field::placeholder { color: rgb(var(--muted) / 0.75); }
  .terminal { background: var(--term-bg); font-family: "JetBrains Mono", ui-monospace, Menlo, monospace; }
}

/* HP: input 16px agar iOS tidak auto-zoom */
@media (max-width: 640px) {
  .field { font-size: 16px; }
  .terminal input { font-size: 16px !important; }
}

/* Performa HP: tanpa blur, tanpa animasi berulang, tanpa dekorasi 3D. */
@media (max-width: 767px) {
  .glass { background: var(--surface-solid); }
  .cine-hex, .cine-scan, .cine-floor { animation: none !important; }
  .cine-hex, .cine-floor { display: none; }
}

/* Latar login: grid statis & gradien radial ringan (tanpa animasi terus-menerus). */
.cine { position: fixed; inset: 0; overflow: hidden; }
.cine-glow {
  position: absolute; inset: 0;
  background:
    radial-gradient(60% 45% at 80% 0%, rgb(0 240 255 / 0.10), transparent 70%),
    radial-gradient(50% 40% at 0% 100%, rgb(0 240 255 / 0.06), transparent 70%);
}
.cine-floor {
  position: absolute; inset: 0;
  background-image:
    linear-gradient(rgb(var(--fg) / 0.05) 1px, transparent 1px),
    linear-gradient(90deg, rgb(var(--fg) / 0.05) 1px, transparent 1px);
  background-size: 56px 56px;
  -webkit-mask-image: radial-gradient(70% 60% at 50% 40%, #000, transparent);
  mask-image: radial-gradient(70% 60% at 50% 40%, #000, transparent);
}
.cine-hex { position: absolute; width: 120px; height: 120px; opacity: 0.45; }
.cine-hex svg { width: 100%; height: 100%; overflow: visible; }
.cine-hex polygon { fill: none; stroke: #00f0ff; stroke-width: 1; }
.cine-hex-0 { top: 12%; left: 6%; }
.cine-hex-1 { top: 20%; right: 8%; width: 90px; height: 90px; }
.cine-hex-2 { bottom: 14%; left: 12%; width: 70px; height: 70px; }
.cine-hex-3 { bottom: 10%; right: 10%; width: 110px; height: 110px; }
.cine-scan { display: none; }


/* Teks kode/ID/URL panjang boleh turun baris agar tidak mendorong tombol keluar layar (pre tetap digulir). */
code { overflow-wrap: anywhere; }

::selection { background: rgb(0 240 255 / 0.3); }
:focus-visible { outline: 2px solid #00f0ff; outline-offset: 2px; }
* { scrollbar-width: thin; scrollbar-color: rgb(var(--muted) / 0.5) transparent; }
*::-webkit-scrollbar { width: 8px; height: 8px; }
*::-webkit-scrollbar-thumb { background: rgb(var(--muted) / 0.4); border-radius: 8px; }

@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after { animation-duration: 0.01ms !important; transition-duration: 0.01ms !important; scroll-behavior: auto !important; }
}
__KV_EOF__

emit 'apps/web/app/layout.tsx' <<'__KV_EOF__'
import type { Metadata, Viewport } from "next";
import "./globals.css";
import { ToastProvider } from "@/components/ui/toast";

export const metadata: Metadata = {
  title: { default: "Kenverse Server Container", template: "%s · Kenverse" },
  description: "Kenverse Server Container — panel pengelolaan container server game dan bot.",
  applicationName: "Kenverse",
  appleWebApp: { capable: true, title: "Kenverse", statusBarStyle: "black-translucent" },
  icons: { icon: "/icon.svg" },
};
export const viewport: Viewport = { themeColor: "#090a0d", width: "device-width", initialScale: 1 };

const themeScript = `try{if(localStorage.getItem('kv-theme')==='light')document.documentElement.classList.remove('dark')}catch(e){}`;

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="id" className="dark" suppressHydrationWarning>
      <head>
        <link rel="preconnect" href="https://fonts.googleapis.com" />
        <link rel="preconnect" href="https://fonts.gstatic.com" crossOrigin="anonymous" />
        <link
          rel="stylesheet"
          href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&family=JetBrains+Mono:wght@400;500&family=Space+Grotesk:wght@500;600;700&display=swap"
        />
        <script dangerouslySetInnerHTML={{ __html: themeScript }} />
      </head>
      <body>
        <a href="#konten" className="sr-only focus:not-sr-only focus:fixed focus:left-3 focus:top-3 focus:z-[100] focus:rounded-lg focus:bg-neon-cyan focus:px-3 focus:py-2 focus:text-[#041014]">
          Lewati ke konten
        </a>
        <ToastProvider>{children}</ToastProvider>
      </body>
    </html>
  );
}
__KV_EOF__

emit 'apps/web/app/login/login-view.tsx' <<'__KV_EOF__'
"use client";
import { KeyRound, Lock, User } from "lucide-react";
import * as React from "react";
import { CinematicBg } from "@/components/cinematic-bg";
import { LogoMark } from "@/components/logo";
import { ThemeToggle } from "@/components/theme";
import { Button } from "@/components/ui/button";
import { Field, Input } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

export function LoginView() {
  const toast = useToast();
  const cfg = useApi<{ allowRegistration: boolean }>("/api/auth/config");
  const [mode, setMode] = React.useState<"login" | "register">("login");
  const [identifier, setIdentifier] = React.useState("");
  const [email, setEmail] = React.useState("");
  const [password, setPassword] = React.useState("");
  const [totp, setTotp] = React.useState("");
  const [needTotp, setNeedTotp] = React.useState(false);
  const [busy, setBusy] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      if (mode === "register") {
        await api("/api/auth/register", { method: "POST", body: { email, username: identifier, password } });
        toast.success("Akun dibuat. Silakan masuk.");
        setMode("login");
        setPassword("");
      } else {
        const r = await api<{ needTotp?: boolean }>("/api/auth/login", { method: "POST", body: { identifier, password, totp: needTotp ? totp : undefined } });
        if (r.needTotp) {
          setNeedTotp(true);
          toast.info("Masukkan kode 2FA dari aplikasi autentikator.");
        } else {
          location.href = "/dashboard";
        }
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "Gagal");
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="relative min-h-[100dvh]">
      <CinematicBg />
      <div className="absolute right-4 top-4 z-10"><ThemeToggle /></div>

      <main className="relative z-10 mx-auto flex min-h-[100dvh] w-full max-w-md flex-col justify-center px-4 py-12 sm:px-6">
        <div className="mb-8 flex items-center gap-3">
          <LogoMark size={44} />
          <div>
            <div className="font-display text-xl font-bold leading-tight">Kenverse Server Container</div>
            <div className="text-xs text-muted">Panel pengelolaan server</div>
          </div>
        </div>

        <section className="glass rounded-2xl p-6 sm:p-8" aria-labelledby="login-title">
          <h1 id="login-title" className="font-display text-2xl font-semibold">{mode === "login" ? "Masuk" : "Buat akun"}</h1>
          <p className="mb-6 mt-1.5 text-sm text-muted">{mode === "login" ? "Gunakan email atau username dan password akun kamu." : "Daftar sebagai pengguna baru."}</p>
          <form onSubmit={submit} className="space-y-4" noValidate>
            {mode === "register" && (
              <Field label="Email"><Input type="email" autoComplete="email" required value={email} onChange={(e) => setEmail(e.target.value)} placeholder="kamu@contoh.com" /></Field>
            )}
            <Field label={mode === "login" ? "Email atau username" : "Username"}>
              <div className="relative"><User className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted" /><Input className="pl-9" autoComplete="username" required value={identifier} onChange={(e) => setIdentifier(e.target.value)} disabled={needTotp} /></div>
            </Field>
            <Field label="Password" hint={mode === "register" ? "Minimal 12 karakter" : undefined}>
              <div className="relative"><Lock className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted" /><Input className="pl-9" type="password" autoComplete={mode === "login" ? "current-password" : "new-password"} required value={password} onChange={(e) => setPassword(e.target.value)} disabled={needTotp} /></div>
            </Field>
            {needTotp && (
              <Field label="Kode 2FA atau kode pemulihan">
                <div className="relative"><KeyRound className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted" /><Input className="pl-9 tracking-widest" inputMode="numeric" autoComplete="one-time-code" autoFocus value={totp} onChange={(e) => setTotp(e.target.value)} placeholder="123456" /></div>
              </Field>
            )}
            {error && <p role="alert" className="rounded-lg border border-red-500/40 bg-red-500/10 px-3 py-2 text-sm text-red-300">{error}</p>}
            <Button type="submit" variant="primary" size="lg" className="w-full" loading={busy}>
              {mode === "login" ? (needTotp ? "Verifikasi" : "Masuk") : "Daftar"}
            </Button>
          </form>
          {cfg.data?.allowRegistration && (
            <button className="mt-5 w-full text-center text-sm text-muted transition-colors hover:text-fg" onClick={() => { setMode(mode === "login" ? "register" : "login"); setError(null); setNeedTotp(false); }}>
              {mode === "login" ? "Belum punya akun? Daftar" : "Sudah punya akun? Masuk"}
            </button>
          )}
        </section>
        <p className="mt-6 text-center text-xs text-muted">Kenverse Server Container</p>
      </main>
    </div>
  );
}
__KV_EOF__

emit 'apps/web/app/login/page.tsx' <<'__KV_EOF__'
import { redirect } from "next/navigation";
import { currentSession } from "@/lib/session";
import { LoginView } from "./login-view";

export const dynamic = "force-dynamic";
export const metadata = { title: "Masuk" };

export default async function LoginPage() {
  if (await currentSession()) redirect("/dashboard");
  return <LoginView />;
}
__KV_EOF__

emit 'apps/web/app/page.tsx' <<'__KV_EOF__'
import { redirect } from "next/navigation";
import { currentSession } from "@/lib/session";

export const dynamic = "force-dynamic";

export default async function Home() {
  redirect((await currentSession()) ? "/dashboard" : "/login");
}
__KV_EOF__

emit 'apps/web/components/app-shell.tsx' <<'__KV_EOF__'
"use client";
import { AnimatePresence, motion } from "framer-motion";
import { ChevronsLeft, ChevronsRight, FileClock, Globe2, KeyRound, LayoutDashboard, LogOut, Menu, MapPin, Search, Server, ShieldCheck, Egg, Users, UserCircle, X, HardDrive } from "lucide-react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import * as React from "react";
import type { Me } from "@/lib/types";
import { api } from "@/lib/client";
import { APP_VERSION } from "@/lib/version";
import { cn } from "@/lib/utils";
import { CommandPalette } from "./command-palette";
import { Logo } from "./logo";
import { ThemeToggle } from "./theme";
import { UserProvider } from "./user-context";
import { Button } from "./ui/button";

const MAIN = [
  { href: "/dashboard", label: "Dashboard", icon: LayoutDashboard },
  { href: "/account", label: "Akun & 2FA", icon: UserCircle },
  { href: "/account/api", label: "API Key", icon: KeyRound },
];
const ADMIN = [
  { href: "/admin/servers", label: "Server", icon: Server },
  { href: "/admin/nodes", label: "Node", icon: HardDrive },
  { href: "/admin/locations", label: "Lokasi", icon: MapPin },
  { href: "/admin/eggs", label: "Egg", icon: Egg },
  { href: "/admin/users", label: "Pengguna", icon: Users },
  { href: "/admin/audit", label: "Log audit", icon: FileClock },
];

function NavItem({ href, label, icon: Icon, collapsed, active, onClick }: { href: string; label: string; icon: React.ElementType; collapsed: boolean; active: boolean; onClick?: () => void }) {
  return (
    <Link href={href} onClick={onClick} title={collapsed ? label : undefined} aria-label={collapsed ? label : undefined} aria-current={active ? "page" : undefined} className={cn("group relative flex items-center gap-3 rounded-xl px-3 py-2.5 text-sm font-medium transition-colors", active ? "text-fg" : "text-muted hover:text-fg hover:bg-fg/5")}>
      {active && <motion.span layoutId="nav-active" className="absolute inset-0 rounded-xl border border-neon-cyan/30 bg-gradient-to-r from-neon-cyan/15 to-neon-violet/15 shadow-glow" transition={{ type: "spring", damping: 28, stiffness: 340 }} />}
      <Icon className={cn("relative h-[18px] w-[18px] shrink-0", active && "text-neon-cyan")} aria-hidden />
      {!collapsed && <span className="relative truncate">{label}</span>}
    </Link>
  );
}

export function AppShell({ user, children }: { user: Me; children: React.ReactNode }) {
  const path = usePathname();
  const [collapsed, setCollapsed] = React.useState(false);
  const [mobile, setMobile] = React.useState(false);
  const [palette, setPalette] = React.useState(false);
  // item menu yang paling spesifik yang aktif (agar /account tidak ikut menyala di /account/api)
  const activeHref = [...MAIN, ...ADMIN].map((n) => n.href).filter((h) => path === h || path.startsWith(h + "/")).sort((a, b) => b.length - a.length)[0];

  React.useEffect(() => {
    try { setCollapsed(localStorage.getItem("kv-sidebar") === "1"); } catch { /* abaikan */ }
  }, []);
  React.useEffect(() => setMobile(false), [path]);
  const toggle = () => setCollapsed((c) => { try { localStorage.setItem("kv-sidebar", c ? "0" : "1"); } catch { /* abaikan */ } return !c; });

  // Menu bisa panjang: hanya area menu yang di-scroll (min-h-0 agar flex child boleh menyusut).
  const nav = (isCollapsed: boolean, onClick?: () => void) => (
    <nav className="flex min-h-0 flex-1 flex-col gap-1 overflow-y-auto overscroll-contain px-3 py-2" aria-label="Navigasi utama">
      {MAIN.map((n) => <NavItem key={n.href} {...n} collapsed={isCollapsed} active={activeHref === n.href} onClick={onClick} />)}
      {user.role === "ADMIN" && (
        <>
          <div className={cn("mt-4 flex items-center gap-2 px-3 pb-1 text-[11px] font-semibold uppercase tracking-widest text-muted/70", isCollapsed && "justify-center px-0")}>
            <ShieldCheck className="h-3.5 w-3.5" aria-hidden />
            {!isCollapsed && "Admin"}
          </div>
          {ADMIN.map((n) => <NavItem key={n.href} {...n} collapsed={isCollapsed} active={activeHref === n.href} onClick={onClick} />)}
        </>
      )}
    </nav>
  );

  const logout = async () => {
    await api("/api/auth/logout", { method: "POST" }).catch(() => undefined);
    location.href = "/login";
  };

  return (
    <UserProvider value={user}>
      {/* Satu layar penuh (100dvh). Hanya <main> yang di-scroll; sidebar dan topbar tetap di tempat. */}
      <div className="flex h-dvh overflow-hidden">
        {/* sidebar desktop */}
        <aside
          className={cn(
            "glass hidden h-dvh shrink-0 flex-col overflow-hidden border-y-0 border-l-0 bg-bg/95 transition-[width] duration-300 md:flex",
            collapsed ? "w-[76px]" : "w-64",
          )}
        >
          <div className={cn("flex h-16 shrink-0 items-center px-4", collapsed && "justify-center px-0")}><Logo collapsed={collapsed} /></div>
          {nav(collapsed)}
          <div className="shrink-0 border-t border-fg/10 p-3">
            <Button variant="ghost" size="sm" className="w-full justify-center" onClick={toggle} aria-label={collapsed ? "Perluas sidebar" : "Ciutkan sidebar"} aria-expanded={!collapsed}>
              {collapsed ? <ChevronsRight className="h-4 w-4" aria-hidden /> : <><ChevronsLeft className="h-4 w-4" aria-hidden /> Ciutkan</>}
            </Button>
          </div>
        </aside>

        {/* sidebar mobile (drawer) */}
        <AnimatePresence>
          {mobile && (
            <motion.div className="fixed inset-0 z-40 md:hidden" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
              <div className="absolute inset-0 bg-black/60" onClick={() => setMobile(false)} aria-hidden />
              <motion.aside
                initial={{ x: -288 }}
                animate={{ x: 0 }}
                exit={{ x: -288 }}
                transition={{ type: "spring", damping: 30, stiffness: 320 }}
                className="glass absolute inset-y-0 left-0 flex h-dvh w-72 flex-col overflow-hidden bg-bg/95"
                role="dialog"
                aria-modal="true"
                aria-label="Menu navigasi"
              >
                <div className="flex h-16 shrink-0 items-center justify-between px-4"><Logo /><Button variant="ghost" size="icon" onClick={() => setMobile(false)} aria-label="Tutup menu"><X className="h-4 w-4" aria-hidden /></Button></div>
                {nav(false, () => setMobile(false))}
              </motion.aside>
            </motion.div>
          )}
        </AnimatePresence>

        <div className="flex min-w-0 flex-1 flex-col">
          {/* topbar tetap di atas, background solid agar teks konten tidak tembus */}
          <header className="relative z-30 flex h-16 shrink-0 items-center gap-3 border-b border-fg/10 bg-bg/90 px-4 backdrop-blur-md sm:px-6">
            <Button variant="ghost" size="icon" className="md:hidden" onClick={() => setMobile(true)} aria-label="Buka menu"><Menu className="h-5 w-5" aria-hidden /></Button>
            <button onClick={() => setPalette(true)} className="glass flex h-10 min-w-0 flex-1 items-center gap-3 rounded-xl px-3 text-left text-sm text-muted transition-colors hover:border-neon-cyan/40 sm:max-w-sm" aria-label="Buka pencarian dan perintah">
              <Search className="h-4 w-4 shrink-0" aria-hidden />
              <span className="flex-1 truncate">Cari atau jalankan perintah…</span>
              <kbd className="hidden rounded border border-fg/15 px-1.5 py-0.5 text-[10px] sm:block">Ctrl K</kbd>
            </button>
            <div className="ml-auto flex shrink-0 items-center gap-2">
              <ThemeToggle />
              <div className="hidden items-center gap-2 pl-2 sm:flex">
                <div className="grid h-9 w-9 place-items-center rounded-full bg-gradient-to-br from-neon-cyan to-neon-violet text-sm font-bold text-white" aria-hidden>{user.username[0]?.toUpperCase()}</div>
                <div className="leading-tight"><div className="max-w-[10rem] truncate text-sm font-medium">{user.username}</div><div className="text-[11px] text-muted">{user.role === "ADMIN" ? "Administrator" : "Pelanggan"}</div></div>
              </div>
              <Button variant="ghost" size="icon" onClick={logout} aria-label="Keluar"><LogOut className="h-4 w-4" aria-hidden /></Button>
            </div>
          </header>

          <main id="konten" className="min-h-0 min-w-0 flex-1 overflow-y-auto overscroll-contain" style={{ scrollPaddingTop: 16 }}>
            <div className="mx-auto w-full max-w-7xl px-4 py-6 sm:px-6 lg:py-8">{children}</div>
            <footer className="flex items-center justify-center gap-1.5 pb-6 text-xs text-muted/70"><Globe2 className="h-3 w-3" aria-hidden /> kenverse v{APP_VERSION} · panel server game &amp; bot</footer>
          </main>
        </div>
      </div>
      <CommandPalette open={palette} setOpen={setPalette} />
    </UserProvider>
  );
}
__KV_EOF__

emit 'apps/web/components/cinematic-bg.tsx' <<'__KV_EOF__'
"use client";
import * as React from "react";

/** Latar sinematik 3D murni CSS (ringan, tanpa library, otomatis dimatikan bila reduced-motion). */
export function CinematicBg() {
  return (
    <div aria-hidden className="cine pointer-events-none fixed inset-0 overflow-hidden">
      <div className="cine-glow" />
      <div className="cine-floor" />
      {[0, 1, 2, 3].map((i) => (
        <span key={i} className={`cine-hex cine-hex-${i}`}>
          <svg viewBox="0 0 100 100">
            <polygon points="50,4 93,27 93,73 50,96 7,73 7,27" />
            <polygon points="50,20 78,35 78,65 50,80 22,65 22,35" />
          </svg>
        </span>
      ))}
      <div className="cine-scan" />
    </div>
  );
}
__KV_EOF__

emit 'apps/web/components/command-palette.tsx' <<'__KV_EOF__'
"use client";
import { AnimatePresence, motion } from "framer-motion";
import { CornerDownLeft, LayoutDashboard, LogOut, Moon, Search, Server, Shield, UserCircle } from "lucide-react";
import { useRouter } from "next/navigation";
import * as React from "react";
import { api } from "@/lib/client";
import type { ServerDTO } from "@/lib/types";
import { cn } from "@/lib/utils";
import { useTheme } from "./theme";
import { useUser } from "./user-context";

interface Cmd {
  id: string;
  label: string;
  hint?: string;
  icon: React.ReactNode;
  run: () => void;
}

export function CommandPalette({ open, setOpen }: { open: boolean; setOpen: (v: boolean) => void }) {
  const router = useRouter();
  const user = useUser();
  const { toggle } = useTheme();
  const [q, setQ] = React.useState("");
  const [idx, setIdx] = React.useState(0);
  const [servers, setServers] = React.useState<ServerDTO[]>([]);
  const inputRef = React.useRef<HTMLInputElement>(null);

  React.useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        setOpen(!open);
      }
      if (e.key === "Escape") setOpen(false);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, setOpen]);

  React.useEffect(() => {
    if (!open) return;
    setQ("");
    setIdx(0);
    setTimeout(() => inputRef.current?.focus(), 30);
    api<{ servers: ServerDTO[] }>("/api/servers").then((d) => setServers(d.servers)).catch(() => undefined);
  }, [open]);

  const go = (href: string) => () => {
    setOpen(false);
    router.push(href);
  };
  const cmds: Cmd[] = [
    { id: "dash", label: "Dashboard", icon: <LayoutDashboard className="h-4 w-4" />, run: go("/dashboard") },
    { id: "acc", label: "Akun & keamanan (2FA)", icon: <UserCircle className="h-4 w-4" />, run: go("/account") },
    ...(user.role === "ADMIN"
      ? [
          { id: "a-nodes", label: "Admin: Node", icon: <Shield className="h-4 w-4" />, run: go("/admin/nodes") },
          { id: "a-servers", label: "Admin: Server", icon: <Shield className="h-4 w-4" />, run: go("/admin/servers") },
          { id: "a-eggs", label: "Admin: Egg", icon: <Shield className="h-4 w-4" />, run: go("/admin/eggs") },
          { id: "a-users", label: "Admin: Pengguna", icon: <Shield className="h-4 w-4" />, run: go("/admin/users") },
          { id: "a-loc", label: "Admin: Lokasi", icon: <Shield className="h-4 w-4" />, run: go("/admin/locations") },
          { id: "a-audit", label: "Admin: Log audit", icon: <Shield className="h-4 w-4" />, run: go("/admin/audit") },
        ]
      : []),
    ...servers.map((s) => ({ id: `s-${s.id}`, label: s.name, hint: s.egg.name, icon: <Server className="h-4 w-4" />, run: go(`/servers/${s.id}`) })),
    { id: "theme", label: "Ganti tema terang/gelap", icon: <Moon className="h-4 w-4" />, run: () => { toggle(); setOpen(false); } },
    {
      id: "logout",
      label: "Keluar",
      icon: <LogOut className="h-4 w-4" />,
      run: async () => {
        await api("/api/auth/logout", { method: "POST" }).catch(() => undefined);
        location.href = "/login";
      },
    },
  ];
  const list = cmds.filter((c) => (c.label + " " + (c.hint ?? "")).toLowerCase().includes(q.toLowerCase()));

  const onKeyDown = (e: React.KeyboardEvent) => {
    if (e.key === "ArrowDown") { e.preventDefault(); setIdx((i) => Math.min(i + 1, list.length - 1)); }
    if (e.key === "ArrowUp") { e.preventDefault(); setIdx((i) => Math.max(i - 1, 0)); }
    if (e.key === "Enter") { e.preventDefault(); list[idx]?.run(); }
  };

  return (
    <AnimatePresence>
      {open && (
        <motion.div className="fixed inset-0 z-[70] flex items-start justify-center px-4 pt-[14vh]" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
          <div className="absolute inset-0 bg-black/60 backdrop-blur-sm" onClick={() => setOpen(false)} aria-hidden />
          <motion.div role="dialog" aria-modal="true" aria-label="Command palette" initial={{ y: -20, scale: 0.97 }} animate={{ y: 0, scale: 1 }} exit={{ y: -10, opacity: 0 }} className="glass relative w-full max-w-xl overflow-hidden rounded-2xl bg-bg/90">
            <div className="flex items-center gap-3 border-b border-fg/10 px-4">
              <Search className="h-4 w-4 text-muted" />
              <input ref={inputRef} value={q} onChange={(e) => { setQ(e.target.value); setIdx(0); }} onKeyDown={onKeyDown} placeholder="Cari halaman, server, atau aksi…" className="h-14 w-full bg-transparent text-sm outline-none placeholder:text-muted" aria-label="Cari perintah" />
              <kbd className="rounded border border-fg/15 px-1.5 py-0.5 text-[10px] text-muted">ESC</kbd>
            </div>
            <ul className="max-h-[52vh] overflow-y-auto p-2" role="listbox">
              {list.length === 0 && <li className="px-3 py-6 text-center text-sm text-muted">Tidak ada hasil</li>}
              {list.map((c, i) => (
                <li key={c.id} role="option" aria-selected={i === idx}>
                  <button onMouseEnter={() => setIdx(i)} onClick={c.run} className={cn("flex w-full items-center gap-3 rounded-xl px-3 py-2.5 text-left text-sm transition-colors", i === idx ? "bg-neon-violet/20 text-fg" : "text-fg/80")}>
                    <span className="text-neon-cyan">{c.icon}</span>
                    <span className="flex-1">{c.label}</span>
                    {c.hint && <span className="text-xs text-muted">{c.hint}</span>}
                    {i === idx && <CornerDownLeft className="h-3.5 w-3.5 text-muted" />}
                  </button>
                </li>
              ))}
            </ul>
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
__KV_EOF__

emit 'apps/web/components/copy-button.tsx' <<'__KV_EOF__'
"use client";
import { Check, Copy } from "lucide-react";
import * as React from "react";
import { Button } from "./ui/button";

export function CopyButton({ text, label = "Salin" }: { text: string; label?: string }) {
  const [ok, setOk] = React.useState(false);
  return (
    <Button
      size="sm"
      variant="outline"
      aria-label={label}
      onClick={async () => {
        try {
          await navigator.clipboard.writeText(text);
          setOk(true);
          setTimeout(() => setOk(false), 1500);
        } catch {
          /* clipboard diblokir */
        }
      }}
    >
      {ok ? <Check className="h-3.5 w-3.5 text-emerald-400" /> : <Copy className="h-3.5 w-3.5" />}
      {ok ? "Tersalin" : label}
    </Button>
  );
}
__KV_EOF__

emit 'apps/web/components/logo.tsx' <<'__KV_EOF__'
"use client";
import { motion } from "framer-motion";
import { cn } from "@/lib/utils";

/** Logo: heksagon monokrom dengan simbol prompt terminal (>_) berpendar neon. */
export function LogoMark({ size = 36 }: { size?: number }) {
  return (
    <motion.svg
      width={size}
      height={size}
      viewBox="0 0 48 48"
      fill="none"
      aria-hidden
      initial={{ opacity: 0, rotateY: -90 }}
      animate={{ opacity: 1, rotateY: 0 }}
      transition={{ duration: 0.9, ease: "easeOut" }}
      style={{ transformStyle: "preserve-3d" }}
    >
      <defs>
        <filter id="kv-glow" x="-30%" y="-30%" width="160%" height="160%">
          <feGaussianBlur stdDeviation="1.6" result="b" />
          <feMerge>
            <feMergeNode in="b" />
            <feMergeNode in="SourceGraphic" />
          </feMerge>
        </filter>
      </defs>
      <polygon points="24,3 43,13.5 43,34.5 24,45 5,34.5 5,13.5" strokeWidth="2" style={{ stroke: "rgb(var(--fg))", fill: "rgb(var(--bg))" }} />
      <polygon points="24,9 37,16.5 37,31.5 24,39 11,31.5 11,16.5" strokeWidth="1" strokeOpacity="0.35" style={{ stroke: "#00f0ff", fill: "none" }} />
      <path d="M15 19 L22 24 L15 29" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" filter="url(#kv-glow)" style={{ stroke: "#00f0ff", fill: "none" }} />
      <path d="M25 30 H34" strokeWidth="3" strokeLinecap="round" style={{ stroke: "rgb(var(--fg))" }} />
    </motion.svg>
  );
}

export function Logo({ className, collapsed }: { className?: string; collapsed?: boolean }) {
  return (
    <div className={cn("flex items-center gap-2.5", className)}>
      <LogoMark />
      {!collapsed && <span className="font-display text-xl font-bold tracking-tight gradient-text">kenverse</span>}
    </div>
  );
}
__KV_EOF__

emit 'apps/web/components/page-header.tsx' <<'__KV_EOF__'
import * as React from "react";

export function PageHeader({ title, subtitle, actions }: { title: string; subtitle?: string; actions?: React.ReactNode }) {
  return (
    <div className="mb-6 flex flex-wrap items-end justify-between gap-4">
      <div>
        <h1 className="font-display text-2xl font-bold tracking-tight sm:text-3xl">{title}</h1>
        {subtitle && <p className="mt-1 text-sm text-muted">{subtitle}</p>}
      </div>
      {actions && <div className="flex flex-wrap items-center gap-2">{actions}</div>}
    </div>
  );
}
__KV_EOF__

emit 'apps/web/components/particles.tsx' <<'__KV_EOF__'
"use client";
import * as React from "react";

/** Latar partikel + garis penghubung (canvas). Berhenti bila pengguna memilih reduced-motion. */
export function Particles({ className }: { className?: string }) {
  const ref = React.useRef<HTMLCanvasElement>(null);
  React.useEffect(() => {
    const canvas = ref.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    let w = 0;
    let h = 0;
    let raf = 0;
    const mouse = { x: -999, y: -999 };
    type P = { x: number; y: number; vx: number; vy: number; c: string };
    let pts: P[] = [];
    const colors = ["34,211,238", "139,92,246", "236,72,153"];

    const resize = () => {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      w = canvas.clientWidth;
      h = canvas.clientHeight;
      canvas.width = w * dpr;
      canvas.height = h * dpr;
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      const n = Math.min(80, Math.floor((w * h) / 17000));
      pts = Array.from({ length: n }, (_, i) => ({ x: Math.random() * w, y: Math.random() * h, vx: (Math.random() - 0.5) * 0.35, vy: (Math.random() - 0.5) * 0.35, c: colors[i % 3] }));
    };
    const draw = () => {
      ctx.clearRect(0, 0, w, h);
      const dark = document.documentElement.classList.contains("dark");
      const base = dark ? 0.9 : 0.55;
      for (const p of pts) {
        if (!reduce) {
          p.x += p.vx;
          p.y += p.vy;
          if (p.x < 0 || p.x > w) p.vx *= -1;
          if (p.y < 0 || p.y > h) p.vy *= -1;
        }
        ctx.beginPath();
        ctx.arc(p.x, p.y, 1.6, 0, Math.PI * 2);
        ctx.fillStyle = `rgba(${p.c},${base})`;
        ctx.fill();
      }
      for (let i = 0; i < pts.length; i++) {
        for (let j = i + 1; j < pts.length; j++) {
          const dx = pts[i].x - pts[j].x;
          const dy = pts[i].y - pts[j].y;
          const d = Math.hypot(dx, dy);
          if (d < 130) {
            ctx.strokeStyle = `rgba(${pts[i].c},${(1 - d / 130) * 0.28 * base})`;
            ctx.lineWidth = 1;
            ctx.beginPath();
            ctx.moveTo(pts[i].x, pts[i].y);
            ctx.lineTo(pts[j].x, pts[j].y);
            ctx.stroke();
          }
        }
        const mx = pts[i].x - mouse.x;
        const my = pts[i].y - mouse.y;
        const md = Math.hypot(mx, my);
        if (md < 160) {
          ctx.strokeStyle = `rgba(34,211,238,${(1 - md / 160) * 0.5})`;
          ctx.beginPath();
          ctx.moveTo(pts[i].x, pts[i].y);
          ctx.lineTo(mouse.x, mouse.y);
          ctx.stroke();
        }
      }
      if (!reduce) raf = requestAnimationFrame(draw);
    };
    const onMove = (e: MouseEvent) => {
      const r = canvas.getBoundingClientRect();
      mouse.x = e.clientX - r.left;
      mouse.y = e.clientY - r.top;
    };
    resize();
    draw();
    window.addEventListener("resize", resize);
    window.addEventListener("mousemove", onMove);
    return () => {
      cancelAnimationFrame(raf);
      window.removeEventListener("resize", resize);
      window.removeEventListener("mousemove", onMove);
    };
  }, []);
  return <canvas ref={ref} className={className} aria-hidden />;
}
__KV_EOF__

emit 'apps/web/components/power-buttons.tsx' <<'__KV_EOF__'
"use client";
import { Play, RotateCw, Skull, Square } from "lucide-react";
import * as React from "react";
import { api } from "@/lib/client";
import type { Status } from "@/lib/types";
import { Button } from "./ui/button";
import { useToast } from "./ui/toast";

// Konvensi bahasa antarmuka: Mulai, Mulai ulang, Hentikan, Paksa berhenti (bahasa Indonesia di seluruh UI).
const LABEL = { start: "Mulai", restart: "Mulai ulang", stop: "Hentikan", kill: "Paksa berhenti" } as const;
const DONE = { start: "Perintah mulai dikirim", restart: "Perintah mulai ulang dikirim", stop: "Perintah hentikan dikirim", kill: "Server dihentikan paksa" } as const;

export function PowerButtons({ serverId, status, suspended, compact, onDone }: { serverId: string; status: Status; suspended?: boolean; compact?: boolean; onDone?: () => void }) {
  const toast = useToast();
  const [busy, setBusy] = React.useState<string | null>(null);
  const run = async (action: keyof typeof LABEL) => {
    setBusy(action);
    try {
      await api(`/api/servers/${serverId}/power`, { method: "POST", body: { action } });
      toast.success(DONE[action]);
      onDone?.();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal mengirim perintah");
    } finally {
      setBusy(null);
    }
  };
  const off = status === "OFFLINE" || status === "ERROR" || status === "INSTALL_FAILED";
  const on = status === "RUNNING" || status === "STARTING";
  const locked = status === "INSTALLING" || status === "STOPPING";
  const size = compact ? "icon" : "md";
  return (
    <div className="flex flex-wrap items-center gap-2">
      <Button variant="success" size={size} disabled={!off || locked || suspended} loading={busy === "start"} onClick={() => run("start")} aria-label={LABEL.start} title={LABEL.start}>
        <Play className="h-4 w-4" aria-hidden />{!compact && LABEL.start}
      </Button>
      <Button variant="outline" size={size} disabled={!on || locked || suspended} loading={busy === "restart"} onClick={() => run("restart")} aria-label={LABEL.restart} title={LABEL.restart}>
        <RotateCw className="h-4 w-4" aria-hidden />{!compact && LABEL.restart}
      </Button>
      <Button variant="outline" size={size} disabled={!on || locked} loading={busy === "stop"} onClick={() => run("stop")} aria-label={LABEL.stop} title={LABEL.stop}>
        <Square className="h-4 w-4" aria-hidden />{!compact && LABEL.stop}
      </Button>
      {!compact && (
        <Button variant="danger" size={size} disabled={off || status === "INSTALLING"} loading={busy === "kill"} onClick={() => run("kill")} aria-label={LABEL.kill} title={LABEL.kill}>
          <Skull className="h-4 w-4" aria-hidden />{LABEL.kill}
        </Button>
      )}
    </div>
  );
}
__KV_EOF__

emit 'apps/web/components/theme.tsx' <<'__KV_EOF__'
"use client";
import { Moon, Sun } from "lucide-react";
import * as React from "react";
import { Button } from "@/components/ui/button";

export function useTheme() {
  const [dark, setDark] = React.useState(true);
  React.useEffect(() => setDark(document.documentElement.classList.contains("dark")), []);
  const toggle = React.useCallback(() => {
    const next = !document.documentElement.classList.contains("dark");
    document.documentElement.classList.toggle("dark", next);
    try {
      localStorage.setItem("kv-theme", next ? "dark" : "light");
    } catch {
      /* penyimpanan dinonaktifkan */
    }
    setDark(next);
  }, []);
  return { dark, toggle };
}

export function ThemeToggle() {
  const { dark, toggle } = useTheme();
  return (
    <Button variant="outline" size="icon" onClick={toggle} aria-label={dark ? "Ganti ke tema terang" : "Ganti ke tema gelap"} title={dark ? "Tema terang" : "Tema gelap"}>
      {dark ? <Sun className="h-4 w-4 text-amber-300" /> : <Moon className="h-4 w-4 text-neon-violet" />}
    </Button>
  );
}
__KV_EOF__

emit 'apps/web/components/ui/button.tsx' <<'__KV_EOF__'
"use client";
import { cva, type VariantProps } from "class-variance-authority";
import { Loader2 } from "lucide-react";
import * as React from "react";
import { cn } from "@/lib/utils";

// Primer: warna solid dengan teks gelap agar kontras tinggi (tidak lagi gradien putih yang menelan teks).
const button = cva(
  "inline-flex items-center justify-center gap-2 rounded-xl text-sm font-medium transition-colors duration-150 disabled:pointer-events-none disabled:opacity-50 select-none whitespace-nowrap focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-neon-cyan",
  {
    variants: {
      variant: {
        primary: "bg-neon-cyan text-[#041014] font-semibold hover:bg-[#5ff7ff]",
        outline: "border border-fg/15 bg-fg/[0.03] text-fg hover:border-neon-cyan/50 hover:bg-fg/[0.06]",
        ghost: "text-fg/80 hover:bg-fg/10 hover:text-fg",
        danger: "bg-red-500 text-white hover:bg-red-400",
        success: "bg-emerald-500 text-white hover:bg-emerald-400",
      },
      size: { sm: "h-8 px-3 text-xs", md: "h-10 px-4", lg: "h-12 px-6 text-base", icon: "h-9 w-9" },
    },
    defaultVariants: { variant: "outline", size: "md" },
  },
);

export interface ButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement>, VariantProps<typeof button> {
  loading?: boolean;
}

export const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(function Button(
  { className, variant, size, loading, children, disabled, type = "button", ...props },
  ref,
) {
  return (
    <button ref={ref} type={type} className={cn(button({ variant, size }), className)} disabled={disabled || loading} aria-busy={loading || undefined} {...props}>
      {loading ? <Loader2 className="h-4 w-4 animate-spin" aria-hidden /> : children}
    </button>
  );
});
__KV_EOF__

emit 'apps/web/components/ui/card.tsx' <<'__KV_EOF__'
"use client";
import { motion } from "framer-motion";
import * as React from "react";
import { cn } from "@/lib/utils";

export function Card({ className, hover, ...props }: React.HTMLAttributes<HTMLDivElement> & { hover?: boolean }) {
  return <div className={cn("glass rounded-2xl", hover && "glass-hover", className)} {...props} />;
}

/** Kartu dengan animasi masuk berurutan. */
export function MotionCard({ className, delay = 0, hover, children }: { className?: string; delay?: number; hover?: boolean; children: React.ReactNode }) {
  return (
    <motion.div
      initial={{ opacity: 0, y: 14 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.4, delay, ease: "easeOut" }}
      className={cn("glass rounded-2xl", hover && "glass-hover", className)}
    >
      {children}
    </motion.div>
  );
}

export function Skeleton({ className }: { className?: string }) {
  return (
    <div className={cn("relative overflow-hidden rounded-xl bg-fg/10", className)} aria-hidden>
      <div className="absolute inset-0 -translate-x-full animate-shimmer bg-gradient-to-r from-transparent via-fg/10 to-transparent" />
    </div>
  );
}

export function EmptyState({ icon, title, hint, action }: { icon?: React.ReactNode; title: string; hint?: string; action?: React.ReactNode }) {
  return (
    <div className="glass flex flex-col items-center gap-3 rounded-2xl px-6 py-14 text-center">
      {icon && <div className="text-neon-cyan">{icon}</div>}
      <h3 className="font-display text-lg font-semibold">{title}</h3>
      {hint && <p className="max-w-md text-sm text-muted">{hint}</p>}
      {action}
    </div>
  );
}
__KV_EOF__

emit 'apps/web/components/ui/counter.tsx' <<'__KV_EOF__'
"use client";
import * as React from "react";

/** Angka yang naik halus menuju nilai target. */
export function Counter({ value, decimals = 0, suffix = "" }: { value: number; decimals?: number; suffix?: string }) {
  const [shown, setShown] = React.useState(0);
  const from = React.useRef(0);
  React.useEffect(() => {
    const start = performance.now();
    const a = from.current;
    let raf = 0;
    const tick = (t: number) => {
      const p = Math.min((t - start) / 900, 1);
      const eased = 1 - Math.pow(1 - p, 3);
      setShown(a + (value - a) * eased);
      if (p < 1) raf = requestAnimationFrame(tick);
      else from.current = value;
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [value]);
  return (
    <span className="tabular-nums">
      {shown.toFixed(decimals)}
      {suffix}
    </span>
  );
}
__KV_EOF__

emit 'apps/web/components/ui/form.tsx' <<'__KV_EOF__'
"use client";
import * as React from "react";
import { cn } from "@/lib/utils";

export function Field({ label, hint, children, className }: { label: string; hint?: string; children: React.ReactNode; className?: string }) {
  return (
    <label className={cn("block space-y-1.5", className)}>
      <span className="text-xs font-medium uppercase tracking-wide text-muted">{label}</span>
      {children}
      {hint && <span className="block text-xs text-muted/80">{hint}</span>}
    </label>
  );
}

export const Input = React.forwardRef<HTMLInputElement, React.InputHTMLAttributes<HTMLInputElement>>(function Input({ className, ...p }, ref) {
  return <input ref={ref} className={cn("field", className)} {...p} />;
});

export const Textarea = React.forwardRef<HTMLTextAreaElement, React.TextareaHTMLAttributes<HTMLTextAreaElement>>(function Textarea({ className, ...p }, ref) {
  return <textarea ref={ref} className={cn("field min-h-[90px] font-mono text-xs", className)} {...p} />;
});

export function Select({ className, children, ...p }: React.SelectHTMLAttributes<HTMLSelectElement>) {
  return (
    <select className={cn("field appearance-none bg-no-repeat pr-8", className)} {...p}>
      {children}
    </select>
  );
}

export function Checkbox({ label, ...p }: React.InputHTMLAttributes<HTMLInputElement> & { label: string }) {
  return (
    <label className="inline-flex cursor-pointer items-center gap-2 text-sm">
      <input type="checkbox" className="h-4 w-4 rounded border-fg/30 accent-[#8b5cf6]" {...p} />
      {label}
    </label>
  );
}
__KV_EOF__

emit 'apps/web/components/ui/modal.tsx' <<'__KV_EOF__'
"use client";
import { AnimatePresence, motion } from "framer-motion";
import { X } from "lucide-react";
import * as React from "react";
import { cn } from "@/lib/utils";
import { Button } from "./button";

/**
 * Dialog HANYA untuk konfirmasi singkat (mis. hapus). Form pembuatan/edit memakai halaman.
 * Fokus awal diberikan SEKALI saat dialog dibuka dan diarahkan ke kolom isian pertama
 * (bukan tombol tutup). Sebelumnya efek fokus ikut jalan ulang di setiap render sehingga
 * kursor melompat ke tombol X saat mengetik.
 */
export function Modal({
  open,
  onClose,
  title,
  children,
  wide,
}: {
  open: boolean;
  onClose: () => void;
  title: string;
  children: React.ReactNode;
  wide?: boolean;
}) {
  const ref = React.useRef<HTMLDivElement>(null);
  const closeRef = React.useRef(onClose);
  React.useEffect(() => {
    closeRef.current = onClose;
  }, [onClose]);

  React.useEffect(() => {
    if (!open) return;
    const prev = document.activeElement as HTMLElement | null;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") closeRef.current();
    };
    window.addEventListener("keydown", onKey);
    const first = ref.current?.querySelector<HTMLElement>("input:not([disabled]),select,textarea");
    (first ?? ref.current)?.focus({ preventScroll: true });
    document.body.style.overflow = "hidden";
    return () => {
      window.removeEventListener("keydown", onKey);
      document.body.style.overflow = "";
      prev?.focus?.();
    };
  }, [open]);

  return (
    <AnimatePresence>
      {open && (
        <motion.div className="fixed inset-0 z-50 flex items-end justify-center sm:items-center sm:p-4" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
          <div className="absolute inset-0 bg-black/70" onClick={() => closeRef.current()} aria-hidden />
          <motion.div
            ref={ref}
            tabIndex={-1}
            role="dialog"
            aria-modal="true"
            aria-label={title}
            initial={{ opacity: 0, y: 24 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: 16 }}
            transition={{ duration: 0.18 }}
            className={cn(
              "relative max-h-[92dvh] w-full overflow-y-auto rounded-t-2xl border border-fg/10 bg-bg p-5 shadow-2xl outline-none sm:rounded-2xl sm:p-6",
              wide ? "sm:max-w-2xl" : "sm:max-w-md",
            )}
          >
            <div className="mb-4 flex items-center justify-between gap-4">
              <h2 className="font-display text-lg font-semibold">{title}</h2>
              <Button variant="ghost" size="icon" onClick={() => closeRef.current()} aria-label="Tutup">
                <X className="h-4 w-4" />
              </Button>
            </div>
            {children}
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}

export function Confirm({
  open,
  title,
  message,
  confirmLabel = "Ya, lanjutkan",
  danger,
  onConfirm,
  onClose,
}: {
  open: boolean;
  title: string;
  message: React.ReactNode;
  confirmLabel?: string;
  danger?: boolean;
  onConfirm: () => Promise<void> | void;
  onClose: () => void;
}) {
  const [busy, setBusy] = React.useState(false);
  return (
    <Modal open={open} onClose={onClose} title={title}>
      <div className="space-y-5">
        <div className="text-sm text-muted">{message}</div>
        <div className="flex justify-end gap-2">
          <Button variant="ghost" onClick={onClose}>
            Batal
          </Button>
          <Button
            variant={danger ? "danger" : "primary"}
            loading={busy}
            onClick={async () => {
              setBusy(true);
              try {
                await onConfirm();
                onClose();
              } catch {
                /* pemanggil sudah menampilkan error; dialog tetap terbuka */
              } finally {
                setBusy(false);
              }
            }}
          >
            {confirmLabel}
          </Button>
        </div>
      </div>
    </Modal>
  );
}
__KV_EOF__

emit 'apps/web/components/ui/status-badge.tsx' <<'__KV_EOF__'
import { cn } from "@/lib/utils";
import type { Status } from "@/lib/types";

const MAP: Record<Status, { label: string; cls: string; pulse?: boolean }> = {
  RUNNING: { label: "Berjalan", cls: "text-emerald-400 bg-emerald-400/10 border-emerald-400/30", pulse: true },
  OFFLINE: { label: "Mati", cls: "text-slate-400 bg-slate-400/10 border-slate-400/25" },
  STARTING: { label: "Memulai", cls: "text-amber-400 bg-amber-400/10 border-amber-400/30", pulse: true },
  STOPPING: { label: "Menghentikan", cls: "text-amber-400 bg-amber-400/10 border-amber-400/30", pulse: true },
  INSTALLING: { label: "Menginstal", cls: "text-neon-cyan bg-neon-cyan/10 border-neon-cyan/30", pulse: true },
  INSTALL_FAILED: { label: "Instal gagal", cls: "text-red-400 bg-red-400/10 border-red-400/30" },
  ERROR: { label: "Error", cls: "text-red-400 bg-red-400/10 border-red-400/30" },
};

export function StatusBadge({ status, className }: { status: Status; className?: string }) {
  const m = MAP[status] ?? MAP.OFFLINE;
  return (
    <span className={cn("inline-flex items-center gap-1.5 rounded-full border px-2.5 py-0.5 text-xs font-medium", m.cls, className)}>
      <span className={cn("h-1.5 w-1.5 rounded-full bg-current", m.pulse && "animate-pulse")} aria-hidden />
      {m.label}
    </span>
  );
}

export function Pill({ children, tone = "muted", className }: { children: React.ReactNode; tone?: "muted" | "ok" | "warn" | "bad" | "info"; className?: string }) {
  const t = {
    muted: "text-muted bg-fg/5 border-fg/10",
    ok: "text-emerald-400 bg-emerald-400/10 border-emerald-400/30",
    warn: "text-amber-400 bg-amber-400/10 border-amber-400/30",
    bad: "text-red-400 bg-red-400/10 border-red-400/30",
    info: "text-neon-cyan bg-neon-cyan/10 border-neon-cyan/30",
  }[tone];
  return <span className={cn("inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-xs", t, className)}>{children}</span>;
}
__KV_EOF__

emit 'apps/web/components/ui/tabs.tsx' <<'__KV_EOF__'
"use client";
import { motion } from "framer-motion";
import * as React from "react";
import { cn } from "@/lib/utils";

export function Tabs({ tabs, value, onChange, id }: { tabs: { key: string; label: string; icon?: React.ReactNode }[]; value: string; onChange: (k: string) => void; id: string }) {
  return (
    <div role="tablist" className="glass flex w-full max-w-full gap-1 overflow-x-auto rounded-xl p-1 sm:inline-flex sm:w-auto">
      {tabs.map((t) => (
        <button
          key={t.key}
          role="tab"
          aria-selected={value === t.key}
          onClick={() => onChange(t.key)}
          className={cn("relative flex items-center gap-2 rounded-lg px-4 py-2 text-sm font-medium transition-colors", value === t.key ? "text-white" : "text-muted hover:text-fg")}
        >
          {value === t.key && (
            <motion.span layoutId={`tab-${id}`} className="absolute inset-0 rounded-lg bg-gradient-to-r from-neon-cyan/80 via-neon-violet/80 to-neon-pink/80 shadow-glow" transition={{ type: "spring", damping: 28, stiffness: 340 }} />
          )}
          <span className="relative flex items-center gap-2">
            {t.icon}
            {t.label}
          </span>
        </button>
      ))}
    </div>
  );
}
__KV_EOF__

emit 'apps/web/components/ui/toast.tsx' <<'__KV_EOF__'
"use client";
import { AnimatePresence, motion } from "framer-motion";
import { AlertCircle, CheckCircle2, Info, X } from "lucide-react";
import * as React from "react";
import { DISMISS_MS, pushToast, type ToastItem, type ToastKind } from "@/lib/toast-queue";

interface Api {
  success: (t: string) => void;
  error: (t: string) => void;
  info: (t: string) => void;
}

const Ctx = React.createContext<Api>({ success: () => {}, error: () => {}, info: () => {} });
export const useToast = () => React.useContext(Ctx);

const ICON: Record<ToastKind, React.ReactNode> = {
  success: <CheckCircle2 className="h-4 w-4 text-emerald-400" aria-hidden />,
  error: <AlertCircle className="h-4 w-4 text-red-400" aria-hidden />,
  info: <Info className="h-4 w-4 text-neon-cyan" aria-hidden />,
};

export function ToastProvider({ children }: { children: React.ReactNode }) {
  const [items, setItems] = React.useState<ToastItem[]>([]);
  const itemsRef = React.useRef<ToastItem[]>([]);
  const nextId = React.useRef(0);
  const timers = React.useRef(new Map<number, ReturnType<typeof setTimeout>>());

  const dismiss = React.useCallback((id: number) => {
    clearTimeout(timers.current.get(id));
    timers.current.delete(id);
    itemsRef.current = itemsRef.current.filter((t) => t.id !== id);
    setItems(itemsRef.current);
  }, []);

  const push = React.useCallback(
    (kind: ToastKind, text: string) => {
      const r = pushToast(itemsRef.current, kind, text, nextId.current + 1);
      if (r.created) nextId.current += 1;
      itemsRef.current = r.items;
      setItems(r.items);
      // Timer hilang diatur ulang setiap kali pesan (sama) muncul lagi.
      clearTimeout(timers.current.get(r.id));
      timers.current.set(r.id, setTimeout(() => dismiss(r.id), DISMISS_MS[kind]));
      // Toast yang keluar dari antrean ikut dibersihkan timer-nya.
      for (const [id, t] of timers.current) {
        if (!r.items.some((x) => x.id === id)) {
          clearTimeout(t);
          timers.current.delete(id);
        }
      }
    },
    [dismiss],
  );

  React.useEffect(() => {
    const map = timers.current;
    return () => {
      for (const t of map.values()) clearTimeout(t);
      map.clear();
    };
  }, []);

  const api = React.useMemo<Api>(
    () => ({ success: (t) => push("success", t), error: (t) => push("error", t), info: (t) => push("info", t) }),
    [push],
  );

  return (
    <Ctx.Provider value={api}>
      {children}
      <div className="pointer-events-none fixed bottom-4 right-4 z-[60] flex w-[calc(100vw-2rem)] max-w-sm flex-col gap-2" role="status" aria-live="polite">
        <AnimatePresence initial={false}>
          {items.map((t) => (
            <motion.div
              key={t.id}
              layout
              initial={{ opacity: 0, x: 40, scale: 0.95 }}
              animate={{ opacity: 1, x: 0, scale: 1 }}
              exit={{ opacity: 0, x: 40 }}
              className="glass pointer-events-auto flex items-start gap-3 rounded-xl bg-bg/90 px-4 py-3 text-sm shadow-lg"
            >
              <span className="mt-0.5">{ICON[t.kind]}</span>
              <span className="min-w-0 flex-1 break-words">{t.text}</span>
              <button onClick={() => dismiss(t.id)} aria-label="Tutup notifikasi" className="-mr-1 rounded p-0.5 text-muted hover:text-fg">
                <X className="h-3.5 w-3.5" aria-hidden />
              </button>
            </motion.div>
          ))}
        </AnimatePresence>
      </div>
    </Ctx.Provider>
  );
}
__KV_EOF__

emit 'apps/web/components/user-context.tsx' <<'__KV_EOF__'
"use client";
import * as React from "react";
import type { Me } from "@/lib/types";

const Ctx = React.createContext<Me | null>(null);
export const UserProvider = Ctx.Provider;
export function useUser(): Me {
  const u = React.useContext(Ctx);
  if (!u) throw new Error("UserProvider belum dipasang");
  return u;
}
__KV_EOF__

emit 'apps/web/lib/audit.ts' <<'__KV_EOF__'
import { Prisma, prisma } from "@kenverse/db";
import type { User } from "@kenverse/db";

const SECRET_KEY = /pass|token|secret|code|key|totp/i;

function redact(m: Record<string, unknown> | undefined): Prisma.InputJsonValue | undefined {
  if (!m) return undefined;
  const out: Record<string, Prisma.InputJsonValue | null> = {};
  for (const [k, v] of Object.entries(m)) {
    if (SECRET_KEY.test(k)) continue; // rahasia tidak pernah masuk audit
    out[k] = typeof v === "string" ? v.slice(0, 300) : (v as Prisma.InputJsonValue | null) ?? null;
  }
  return out;
}

interface AuditCtx {
  user: User | null;
  ip: string;
  req: Request;
}

export async function audit(
  c: AuditCtx,
  action: string,
  targetType?: string,
  targetId?: string,
  metadata?: Record<string, unknown>,
  actorLabel?: string,
): Promise<void> {
  try {
    await prisma.auditLog.create({
      data: {
        actorId: c.user?.id ?? null,
        actorLabel: actorLabel ?? c.user?.username ?? "anon",
        action,
        targetType,
        targetId,
        metadata: redact(metadata),
        ip: c.ip,
        userAgent: c.req.headers.get("user-agent")?.slice(0, 255),
      },
    });
  } catch (e) {
    console.error("[audit] gagal menulis:", e instanceof Error ? e.message : "error");
  }
}
__KV_EOF__

emit 'apps/web/lib/client.ts' <<'__KV_EOF__'
"use client";
import { useCallback, useEffect, useState } from "react";

export class ApiError extends Error {
  constructor(
    message: string,
    public status: number,
    public code?: string,
  ) {
    super(message);
  }
}

// Token CSRF: dipakai dari memori (sumbernya /api/auth/me, body "csrf").
// Cookie kv_csrf hanya cadangan, karena bisa tertinggal dari sesi lama.
let memCsrf: string | null = null;

function csrfFromCookie(): string {
  const m = document.cookie.match(/(?:^|; )kv_csrf=([^;]+)/);
  return m ? decodeURIComponent(m[1]) : "";
}

async function refreshCsrf(): Promise<string> {
  try {
    const r = await fetch("/api/auth/me", { credentials: "same-origin", cache: "no-store" });
    const d = await r.json().catch(() => null);
    if (d && typeof d.csrf === "string" && d.csrf) memCsrf = d.csrf;
  } catch {
    /* jaringan putus: pakai nilai yang ada */
  }
  return memCsrf ?? csrfFromCookie();
}

interface Opts {
  method?: string;
  body?: unknown;
  /** badan mentah (mis. potongan unggahan) */
  raw?: BodyInit;
}

async function send<T>(path: string, opts: Opts, retry: boolean): Promise<T> {
  const method = opts.method ?? "GET";
  const headers: Record<string, string> = {};
  if (method !== "GET") {
    headers["x-csrf-token"] = memCsrf ?? (csrfFromCookie() || (await refreshCsrf()));
  }
  let body: BodyInit | undefined;
  if (opts.body !== undefined) {
    headers["content-type"] = "application/json";
    body = JSON.stringify(opts.body);
  } else if (opts.raw !== undefined) {
    body = opts.raw;
  }
  const res = await fetch(path, { method, headers, body, credentials: "same-origin" });
  const data = await res.json().catch(() => null);
  if (!res.ok) {
    // Token basi (mis. sesi diganti di tab lain): segarkan sekali lalu coba lagi.
    if (retry && method !== "GET" && res.status === 403 && data?.error?.code === "bad_csrf") {
      await refreshCsrf();
      return send<T>(path, opts, false);
    }
    if (res.status === 401 && !location.pathname.startsWith("/login")) location.href = "/login";
    throw new ApiError(data?.error?.message ?? "Permintaan gagal", res.status, data?.error?.code);
  }
  return data as T;
}

export async function api<T = any>(path: string, opts: Opts = {}): Promise<T> {
  return send<T>(path, opts, true);
}

export function useApi<T>(path: string | null, intervalMs = 0) {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const load = useCallback(async () => {
    if (!path) return;
    try {
      setData(await api<T>(path));
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Gagal memuat");
    } finally {
      setLoading(false);
    }
  }, [path]);
  useEffect(() => {
    setLoading(true);
    void load();
    if (intervalMs > 0) {
      const t = setInterval(() => void load(), intervalMs);
      return () => clearInterval(t);
    }
  }, [load, intervalMs]);
  return { data, error, loading, reload: load, setData };
}
__KV_EOF__

emit 'apps/web/lib/crypto.ts' <<'__KV_EOF__'
import { createCipheriv, createDecipheriv, createHash, createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { env } from "./env";

export const sha256Hex = (s: string): string => createHash("sha256").update(s).digest("hex");
export const randomToken = (bytes = 32): string => randomBytes(bytes).toString("base64url");
export const randomHex = (bytes: number): string => randomBytes(bytes).toString("hex");
export const hmacHex = (key: string, data: string): string => createHmac("sha256", key).update(data).digest("hex");

export function safeEqual(a: string, b: string): boolean {
  const ba = Buffer.from(a);
  const bb = Buffer.from(b);
  return ba.length === bb.length && timingSafeEqual(ba, bb);
}

const key = (): Buffer => Buffer.from(env().ENCRYPTION_KEY, "hex");

/** AES-256-GCM; format "iv.tag.ciphertext" (base64url). */
export function encryptSecret(plain: string): string {
  const iv = randomBytes(12);
  const c = createCipheriv("aes-256-gcm", key(), iv);
  const ct = Buffer.concat([c.update(plain, "utf8"), c.final()]);
  return [iv, c.getAuthTag(), ct].map((b) => b.toString("base64url")).join(".");
}

export function decryptSecret(blob: string): string {
  const [iv, tag, ct] = blob.split(".").map((p) => Buffer.from(p, "base64url"));
  if (!iv || !tag || !ct) throw new Error("format rahasia tidak valid");
  const d = createDecipheriv("aes-256-gcm", key(), iv);
  d.setAuthTag(tag);
  return Buffer.concat([d.update(ct), d.final()]).toString("utf8");
}
__KV_EOF__

emit 'apps/web/lib/env.ts' <<'__KV_EOF__'
import { z } from "zod";

const schema = z.object({
  APP_URL: z.string().url(),
  AUTH_SECRET: z.string().min(32),
  ENCRYPTION_KEY: z.string().regex(/^[0-9a-fA-F]{64}$/, "ENCRYPTION_KEY harus 64 karakter hex"),
  WS_JWT_SECRET: z.string().min(32),
  REDIS_URL: z.string().min(1),
  ALLOW_REGISTRATION: z.string().optional(),
  TRUST_PROXY_HOPS: z.coerce.number().int().min(0).max(5).default(1),
  DAEMON_BIN_DIR: z.string().default("/app/daemon-bin"),
});

export interface AppEnv extends z.infer<typeof schema> {
  allowRegistration: boolean;
  secure: boolean;
  origin: string;
}

let cached: AppEnv | null = null;

/** Dibaca lazy supaya `next build` tidak butuh env runtime. */
export function env(): AppEnv {
  if (!cached) {
    const r = schema.safeParse(process.env);
    if (!r.success) {
      throw new Error("Konfigurasi env tidak valid: " + r.error.issues.map((i) => i.path.join(".")).join(", "));
    }
    cached = {
      ...r.data,
      allowRegistration: r.data.ALLOW_REGISTRATION === "true",
      secure: r.data.APP_URL.startsWith("https://"),
      origin: new URL(r.data.APP_URL).origin,
    };
  }
  return cached;
}
__KV_EOF__

emit 'apps/web/lib/http.ts' <<'__KV_EOF__'
import { NextResponse } from "next/server";
import type { Session, User } from "@kenverse/db";
import { z } from "zod";
import { env } from "./env";
import { safeEqual } from "./crypto";
import { redis } from "./redis";
import { csrfTokenFor, loadSession, tokenFromCookieHeader } from "./session";

export class HttpError extends Error {
  constructor(
    public status: number,
    message: string,
    public code = "error",
  ) {
    super(message);
  }
}
export const notFound = (what = "Data"): HttpError => new HttpError(404, `${what} tidak ditemukan`, "not_found");

export function getIp(req: Request): string {
  const hops = env().TRUST_PROXY_HOPS;
  if (hops > 0) {
    const cf = req.headers.get("cf-connecting-ip");
    if (cf) return cf;
    const xff = req.headers.get("x-forwarded-for");
    if (xff) {
      const parts = xff.split(",").map((s) => s.trim());
      return parts[Math.max(0, parts.length - hops)] || "unknown";
    }
    const real = req.headers.get("x-real-ip");
    if (real) return real;
  }
  return "unknown";
}

export async function rateLimit(key: string, max: number, windowSec: number): Promise<void> {
  const r = redis();
  const k = `rl:${key}`;
  const n = await r.incr(k);
  if (n === 1) await r.expire(k, windowSec);
  if (n > max) {
    const ttl = await r.ttl(k);
    throw new HttpError(429, `Terlalu banyak permintaan. Coba lagi dalam ${Math.max(ttl, 1)} detik.`, "rate_limited");
  }
}

export interface Ctx<B> {
  req: Request;
  params: Record<string, string>;
  body: B;
  user: User | null;
  session: Session | null;
  ip: string;
}

interface Opts<S extends z.ZodTypeAny> {
  auth?: "none" | "user" | "admin";
  body?: S;
  /** batas per-IP untuk rute ini */
  limit?: { key: string; max: number; windowSec: number };
  /** rute dengan badan biner/non-JSON (mis. unggah file) */
  raw?: boolean;
  /** rute API v1: autentikasi lewat Bearer API key di handler (bukan cookie), jadi cek Origin/CSRF dilewati */
  apiAuth?: boolean;
}

const MUTATING = new Set(["POST", "PUT", "PATCH", "DELETE"]);
const MAX_JSON = 2 * 1024 * 1024;

export function route<S extends z.ZodTypeAny = z.ZodUndefined>(
  opts: Opts<S>,
  handler: (c: Ctx<z.infer<S>>) => Promise<unknown>,
) {
  return async (req: Request, ctx: { params: Record<string, string> }): Promise<Response> => {
    try {
      const ip = getIp(req);
      const mutating = MUTATING.has(req.method);
      const auth = opts.auth ?? "user";

      if (mutating) {
        // CSRF lapis 1: Origin harus sama dengan APP_URL (tanpa CORS: hanya same-origin).
        // Rute apiAuth memakai Bearer token, bukan cookie, sehingga tidak ada risiko CSRF.
        if (!opts.apiAuth && req.headers.get("origin") !== env().origin) {
          throw new HttpError(403, "Origin permintaan tidak valid", "bad_origin");
        }
        if (!opts.raw && opts.body && !(req.headers.get("content-type") ?? "").includes("application/json")) {
          throw new HttpError(415, "Content-Type harus application/json", "bad_content_type");
        }
      }
      if (opts.limit) await rateLimit(`${opts.limit.key}:${ip}`, opts.limit.max, opts.limit.windowSec);

      let user: User | null = null;
      let session: (Session & { user: User }) | null = null;
      if (auth !== "none") {
        session = await loadSession(tokenFromCookieHeader(req.headers.get("cookie")));
        if (!session) throw new HttpError(401, "Sesi berakhir. Silakan login kembali.", "unauthenticated");
        user = session.user;
        if (auth === "admin" && user.role !== "ADMIN") throw new HttpError(403, "Hanya admin yang boleh melakukan ini", "forbidden");
        if (mutating) {
          // CSRF lapis 2: token per sesi di header
          const given = req.headers.get("x-csrf-token") ?? "";
          if (!safeEqual(given, csrfTokenFor(session.csrfSecret))) {
            throw new HttpError(403, "Token CSRF tidak valid. Muat ulang halaman.", "bad_csrf");
          }
          await rateLimit(`mut:${user.id}`, 180, 60);
        }
      }

      let body: unknown = undefined;
      if (opts.body) {
        const text = await req.text();
        if (text.length > MAX_JSON) throw new HttpError(413, "Badan permintaan terlalu besar", "too_large");
        let json: unknown;
        try {
          json = text ? JSON.parse(text) : {};
        } catch {
          throw new HttpError(400, "JSON tidak valid", "bad_json");
        }
        const parsed = opts.body.safeParse(json);
        if (!parsed.success) {
          const i = parsed.error.issues[0];
          throw new HttpError(400, `${i.path.join(".") || "input"}: ${i.message}`, "validation");
        }
        body = parsed.data;
      }

      const out = await handler({ req, params: ctx?.params ?? {}, body: body as z.infer<S>, user, session, ip });
      const res = out instanceof Response ? out : NextResponse.json(out ?? { ok: true });
      res.headers.set("Cache-Control", "no-store");
      return res;
    } catch (e) {
      if (e instanceof HttpError) {
        return NextResponse.json({ error: { code: e.code, message: e.message } }, { status: e.status, headers: { "Cache-Control": "no-store" } });
      }
      console.error("[api]", req.method, new URL(req.url).pathname, e instanceof Error ? e.message : "error");
      return NextResponse.json({ error: { code: "internal", message: "Terjadi kesalahan pada server" } }, { status: 500 });
    }
  };
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export function uuid(v: string | undefined, what = "Data"): string {
  if (!v || !UUID_RE.test(v)) throw notFound(what);
  return v;
}

/** Terjemahkan error Prisma umum menjadi HttpError yang ramah. */
export function mapDbError(e: unknown): Error {
  const code = (e as { code?: string } | null)?.code;
  if (code === "P2002") return new HttpError(409, "Data dengan nilai tersebut sudah ada", "conflict");
  if (code === "P2025") return notFound();
  if (code === "P2003") return new HttpError(409, "Data masih dipakai oleh data lain", "in_use");
  return e instanceof Error ? e : new Error("db error");
}
__KV_EOF__

emit 'apps/web/lib/installScript.ts' <<'__KV_EOF__'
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
__KV_EOF__

emit 'apps/web/lib/nodes.ts' <<'__KV_EOF__'
import { randomBytes } from "node:crypto";
import { env } from "./env";
import { decryptSecret, encryptSecret, randomToken, sha256Hex } from "./crypto";
import { redis } from "./redis";

export function newNodeToken() {
  const tokenId = randomBytes(16).toString("hex");
  const secret = randomToken(32);
  return { tokenId, token: `${tokenId}.${secret}`, hash: sha256Hex(secret) };
}

const ENROLL_TTL = 900; // detik

/**
 * Kode pemasangan sekali pakai (15 menit). Token node disimpan terenkripsi di Redis
 * dan dihapus saat dipakai, sehingga perintah di riwayat shell tidak memuat token asli.
 */
export async function createEnrollCommand(nodeId: string, token: string): Promise<{ command: string; expiresInSec: number }> {
  const code = randomToken(24);
  await redis().set(`enroll:${sha256Hex(code)}`, encryptSecret(JSON.stringify({ nodeId, token })), "EX", ENROLL_TTL);
  return { command: `curl -fsSL ${env().origin}/api/install/node/${code} | sudo bash`, expiresInSec: ENROLL_TTL };
}

export async function consumeEnroll(code: string): Promise<{ nodeId: string; token: string } | null> {
  if (!/^[A-Za-z0-9_-]{20,64}$/.test(code)) return null;
  const blob = await redis().getdel(`enroll:${sha256Hex(code)}`);
  if (!blob) return null;
  try {
    return JSON.parse(decryptSecret(blob)) as { nodeId: string; token: string };
  } catch {
    return null;
  }
}
__KV_EOF__

emit 'apps/web/lib/password.ts' <<'__KV_EOF__'
import { randomBytes } from "node:crypto";
import { argon2id, argon2Verify } from "hash-wasm";

// Parameter argon2id (OWASP): m=19 MiB, t=2, p=1. Sama dengan scripts/create-admin.mjs.
export async function hashPassword(password: string): Promise<string> {
  return argon2id({
    password,
    salt: randomBytes(16),
    parallelism: 1,
    iterations: 2,
    memorySize: 19456,
    hashLength: 32,
    outputType: "encoded",
  });
}

export async function verifyPassword(password: string, hash: string): Promise<boolean> {
  try {
    return await argon2Verify({ password, hash });
  } catch {
    return false;
  }
}

let dummy: Promise<string> | null = null;
/** Hash palsu untuk menyamakan waktu respons saat user tidak ada. */
export function dummyHash(): Promise<string> {
  dummy ??= hashPassword("kenverse-dummy-password");
  return dummy;
}
__KV_EOF__

emit 'apps/web/lib/redis.ts' <<'__KV_EOF__'
import { Redis } from "ioredis";
import { env } from "./env";

const g = globalThis as unknown as { __kvRedis?: Redis };

export function redis(): Redis {
  if (!g.__kvRedis) {
    g.__kvRedis = new Redis(env().REDIS_URL, { maxRetriesPerRequest: 2 });
    g.__kvRedis.on("error", (e: Error) => console.error("[redis]", e.message));
  }
  return g.__kvRedis;
}
__KV_EOF__

emit 'apps/web/lib/rpc.ts' <<'__KV_EOF__'
import { randomUUID } from "node:crypto";
import { Redis } from "ioredis";
import { mapNodeError } from "./errors";
import { env } from "./env";
import { HttpError } from "./http";
import { redis } from "./redis";

interface Pending {
  resolve: (v: unknown) => void;
  reject: (e: Error) => void;
  timer: ReturnType<typeof setTimeout>;
}

const g = globalThis as unknown as { __kvRpc?: { pending: Map<string, Pending>; ready: Promise<void> } };

function state() {
  if (!g.__kvRpc) {
    const pending = new Map<string, Pending>();
    const sub = new Redis(env().REDIS_URL);
    sub.on("error", (e: Error) => console.error("[rpc-sub]", e.message));
    sub.on("pmessage", (_p: string, channel: string, msg: string) => {
      const id = channel.slice("rpc:reply:".length);
      const p = pending.get(id);
      if (!p) return;
      pending.delete(id);
      clearTimeout(p.timer);
      try {
        const r = JSON.parse(msg) as { ok: boolean; data: { message?: string; code?: string } };
        if (r.ok) p.resolve(r.data);
        else {
          const m = mapNodeError(r.data?.code);
          p.reject(new HttpError(m.status, m.message, m.code));
        }
      } catch {
        p.reject(new HttpError(502, "Balasan node tidak valid", "node_error"));
      }
    });
    g.__kvRpc = { pending, ready: sub.psubscribe("rpc:reply:*").then(() => undefined) };
  }
  return g.__kvRpc;
}

export async function isNodeOnline(nodeId: string): Promise<boolean> {
  return (await redis().exists(`node:${nodeId}:presence`)) === 1;
}

/** Kirim permintaan ke daemon lewat gateway (Redis). */
export async function rpc<T = any>(nodeId: string, type: string, data: unknown, timeoutMs = 15000): Promise<T> {
  if (!(await isNodeOnline(nodeId))) throw new HttpError(503, "Node sedang offline", "node_offline");
  const st = state();
  await st.ready;
  const requestId = randomUUID();
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => {
      st.pending.delete(requestId);
      reject(new HttpError(504, "Node tidak merespons (timeout)", "node_timeout"));
    }, timeoutMs);
    st.pending.set(requestId, { resolve: resolve as (v: unknown) => void, reject, timer });
    redis()
      .publish(`rpc:node:${nodeId}`, JSON.stringify({ requestId, type, data }))
      .then((n) => {
        if (n === 0) {
          clearTimeout(timer);
          st.pending.delete(requestId);
          reject(new HttpError(503, "Gateway tidak aktif", "gateway_down"));
        }
      })
      .catch((e: Error) => {
        clearTimeout(timer);
        st.pending.delete(requestId);
        reject(e);
      });
  });
}
__KV_EOF__

emit 'apps/web/lib/schemas.ts' <<'__KV_EOF__'
import { z } from "zod";

export const ruleSchema = z.object({
  type: z.enum(["string", "number", "boolean", "enum"]).default("string"),
  required: z.boolean().default(false),
  min: z.number().optional(),
  max: z.number().optional(),
  regex: z.string().max(300).optional(),
  options: z.array(z.string().max(100)).max(50).optional(),
});
export type Rules = z.infer<typeof ruleSchema>;

/** Validasi nilai variabel egg; mengembalikan pesan error atau null bila valid. */
export function checkValue(rulesJson: unknown, value: string): string | null {
  const r = ruleSchema.safeParse(rulesJson);
  const rules: Rules = r.success ? r.data : { type: "string", required: false };
  if (value.length > 4096 || value.includes("\0")) return "nilai terlalu panjang atau tidak valid";
  if (value === "") return rules.required ? "wajib diisi" : null;
  switch (rules.type) {
    case "number": {
      const n = Number(value);
      if (!Number.isFinite(n)) return "harus berupa angka";
      if (rules.min !== undefined && n < rules.min) return `minimal ${rules.min}`;
      if (rules.max !== undefined && n > rules.max) return `maksimal ${rules.max}`;
      break;
    }
    case "boolean":
      if (!["true", "false", "TRUE", "FALSE"].includes(value)) return "harus true atau false";
      break;
    case "enum":
      if (!rules.options?.includes(value)) return `harus salah satu dari: ${(rules.options ?? []).join(", ")}`;
      break;
    default:
      if (rules.min !== undefined && value.length < rules.min) return `minimal ${rules.min} karakter`;
      if (rules.max !== undefined && value.length > rules.max) return `maksimal ${rules.max} karakter`;
  }
  if (rules.regex) {
    try {
      if (!new RegExp(rules.regex).test(value)) return "format tidak sesuai";
    } catch {
      return "aturan regex rusak";
    }
  }
  return null;
}

export const emailSchema = z.string().trim().toLowerCase().email("email tidak valid").max(254);
export const usernameSchema = z
  .string()
  .trim()
  .regex(/^[A-Za-z0-9_.-]{3,32}$/, "3-32 karakter: huruf, angka, _ . -");
export const passwordSchema = z.string().min(12, "minimal 12 karakter").max(128, "maksimal 128 karakter");
export const uuidSchema = z.string().uuid();
export const nameSchema = z.string().trim().min(1, "wajib diisi").max(80);
export const descSchema = z.string().trim().max(300).optional().nullable();

export const envKeySchema = z.string().regex(/^[A-Z_][A-Z0-9_]{0,63}$/, "huruf besar, angka, underscore");

export const eggBodySchema = z.object({
  nestId: z.string().uuid().nullable().optional(),
  author: z.string().trim().max(120).nullable().optional(),
  name: nameSchema,
  description: descSchema,
  dockerImage: z.string().trim().regex(/^[a-zA-Z0-9][a-zA-Z0-9._/:@-]{0,254}$/, "nama image tidak valid"),
  startup: z.string().trim().min(1).max(4096),
  stopType: z.enum(["COMMAND", "SIGNAL"]),
  stopValue: z.string().trim().min(1).max(100),
  startupDoneRegex: z.string().max(300).optional().nullable(),
  installImage: z.string().trim().regex(/^[a-zA-Z0-9][a-zA-Z0-9._/:@-]{0,254}$/).optional().nullable().or(z.literal("")),
  installScript: z.string().max(65536).optional().nullable(),
  fileDenylist: z.array(z.string().trim().min(1).max(200)).max(50).default([]),
  variables: z
    .array(
      z.object({
        name: nameSchema,
        description: descSchema,
        envKey: envKeySchema,
        defaultValue: z.string().max(4096).default(""),
        rules: ruleSchema,
        userViewable: z.boolean().default(true),
        userEditable: z.boolean().default(false),
      }),
    )
    .max(50)
    .default([]),
});

const nodeShape = {
  name: nameSchema,
  description: descSchema,
  locationId: z.string().uuid(),
  memoryMb: z.number().int().min(128).max(16777216),
  memoryOverallocate: z.number().int().min(0).max(500),
  diskMb: z.number().int().min(512).max(268435456),
  diskOverallocate: z.number().int().min(0).max(500),
  uploadLimitMb: z.number().int().min(1).max(95),
};
export const nodeBody = z.object({
  ...nodeShape,
  memoryOverallocate: nodeShape.memoryOverallocate.default(0),
  diskOverallocate: nodeShape.diskOverallocate.default(0),
  uploadLimitMb: nodeShape.uploadLimitMb.default(95),
});
export const nodePatch = z.object(nodeShape).partial();
__KV_EOF__

emit 'apps/web/lib/servers.ts' <<'__KV_EOF__'
import { Prisma, prisma } from "@kenverse/db";
import type { User } from "@kenverse/db";
import { HttpError, notFound, uuid } from "./http";
import { redis } from "./redis";
import { isNodeOnline } from "./rpc";

export const serverInclude = {
  egg: { include: { variables: true } },
  node: { include: { location: true } },
  variables: true,
  allocations: true,
  primaryAllocation: true,
} satisfies Prisma.ServerInclude;

export type FullServer = Prisma.ServerGetPayload<{ include: typeof serverInclude }>;

export async function getServerFor(user: User, id: string): Promise<FullServer> {
  const s = await prisma.server.findUnique({ where: { id: uuid(id, "Server") }, include: serverInclude });
  if (!s || (user.role !== "ADMIN" && s.ownerId !== user.id)) throw notFound("Server");
  return s;
}

/** Nilai env akhir: default egg ditimpa nilai server. */
export function buildEnv(s: FullServer): Record<string, string> {
  const env: Record<string, string> = {};
  for (const v of s.egg.variables) env[v.envKey] = v.defaultValue;
  for (const sv of s.variables) {
    const ev = s.egg.variables.find((x) => x.id === sv.eggVariableId);
    if (ev) env[ev.envKey] = sv.value;
  }
  return env;
}

/** Konfigurasi yang dikirim ke daemon (server.create / server.sync). */
export function buildDaemonConfig(s: FullServer) {
  const prim = s.primaryAllocation ?? s.allocations[0];
  if (!prim) throw new HttpError(400, "Server belum punya alokasi port", "no_allocation");
  return {
    serverId: s.id,
    shortId: s.shortId,
    name: s.name,
    image: s.imageOverride ?? s.egg.dockerImage,
    startup: s.startupOverride ?? s.egg.startup,
    stopType: s.egg.stopType,
    stopValue: s.egg.stopValue,
    doneRegex: s.egg.startupDoneRegex ?? "",
    env: buildEnv(s),
    memoryMb: s.memoryMb,
    swapMb: s.swapMb,
    cpuPercent: s.cpuPercent,
    diskMb: s.diskMb,
    pidsLimit: s.pidsLimit,
    allocations: s.allocations.map((a) => ({ ip: a.ip, port: a.port })),
    primary: { ip: prim.ip, port: prim.port },
    installImage: s.egg.installImage ?? "",
    installScript: s.egg.installScript ?? "",
    denylist: s.egg.fileDenylist,
    uploadLimitMb: s.node.uploadLimitMb,
  };
}

export interface LiveStats {
  cpu: number;
  memBytes: number;
  memLimit: number;
  netRx: number;
  netTx: number;
  diskBytes: number;
  ts: number;
}

export async function getStats(ids: string[]): Promise<Record<string, LiveStats | null>> {
  const out: Record<string, LiveStats | null> = {};
  if (ids.length === 0) return out;
  const vals = await redis().mget(ids.map((i) => `srv:${i}:stats`));
  ids.forEach((id, i) => {
    try {
      out[id] = vals[i] ? (JSON.parse(vals[i] as string) as LiveStats) : null;
    } catch {
      out[id] = null;
    }
  });
  return out;
}

export async function toDTO(s: FullServer, user: User, opts: { stats?: LiveStats | null; online?: boolean } = {}) {
  const prim = s.primaryAllocation ?? s.allocations[0];
  const admin = user.role === "ADMIN";
  const nodeOnline = opts.online ?? (await isNodeOnline(s.nodeId));
  const vars = s.egg.variables
    .filter((v) => admin || v.userViewable)
    .map((v) => ({
      id: v.id,
      name: v.name,
      description: v.description,
      envKey: v.envKey,
      rules: v.rules,
      editable: admin || v.userEditable,
      value: s.variables.find((x) => x.eggVariableId === v.id)?.value ?? v.defaultValue,
    }));
  return {
    id: s.id,
    shortId: s.shortId,
    name: s.name,
    description: s.description,
    status: s.status,
    suspended: s.suspended,
    ownerId: s.ownerId,
    limits: { memoryMb: s.memoryMb, swapMb: s.swapMb, cpuPercent: s.cpuPercent, diskMb: s.diskMb },
    node: { id: s.nodeId, name: s.node.name, location: s.node.location.short, online: nodeOnline },
    egg: { id: s.eggId, name: s.egg.name },
    address: prim ? { host: prim.alias ?? prim.ip, port: prim.port } : null,
    variables: vars,
    stats: opts.stats ?? null,
    createdAt: s.createdAt,
  };
}
__KV_EOF__

emit 'apps/web/lib/session.ts' <<'__KV_EOF__'
import { cookies } from "next/headers";
import type { NextResponse } from "next/server";
import { prisma } from "@kenverse/db";
import { env } from "./env";
import { hmacHex, randomToken, sha256Hex } from "./crypto";

export const SESSION_COOKIE = "kv_session";
export const CSRF_COOKIE = "kv_csrf";
const TTL_MS = 7 * 24 * 3600 * 1000;

export const csrfTokenFor = (secret: string): string => hmacHex(env().AUTH_SECRET, "csrf:" + secret);

export function tokenFromCookieHeader(header: string | null): string | undefined {
  if (!header) return undefined;
  for (const part of header.split(";")) {
    const i = part.indexOf("=");
    if (i > 0 && part.slice(0, i).trim() === SESSION_COOKIE) return part.slice(i + 1).trim();
  }
  return undefined;
}

export async function createSession(userId: string, ip: string, ua: string | null) {
  const token = randomToken(32);
  const csrfSecret = randomToken(24);
  const expiresAt = new Date(Date.now() + TTL_MS);
  await prisma.session.create({
    data: { userId, tokenHash: sha256Hex(token), csrfSecret, ip, userAgent: ua?.slice(0, 255) ?? null, expiresAt },
  });
  return { token, csrf: csrfTokenFor(csrfSecret), expiresAt };
}

export function setAuthCookies(res: NextResponse, token: string, csrf: string, expires: Date): void {
  const secure = env().secure;
  res.cookies.set(SESSION_COOKIE, token, { httpOnly: true, secure, sameSite: "lax", path: "/", expires });
  res.cookies.set(CSRF_COOKIE, csrf, { httpOnly: false, secure, sameSite: "lax", path: "/", expires });
}

export function clearAuthCookies(res: NextResponse): void {
  res.cookies.set(SESSION_COOKIE, "", { path: "/", maxAge: 0 });
  res.cookies.set(CSRF_COOKIE, "", { path: "/", maxAge: 0 });
}

export async function loadSession(token: string | undefined) {
  if (!token || token.length > 100) return null;
  const s = await prisma.session.findUnique({ where: { tokenHash: sha256Hex(token) }, include: { user: true } });
  if (!s || s.expiresAt < new Date()) return null;
  if (Date.now() - s.lastUsedAt.getTime() > 60_000) {
    prisma.session.update({ where: { id: s.id }, data: { lastUsedAt: new Date() } }).catch(() => undefined);
  }
  return s;
}

/** Untuk Server Component. */
export async function currentSession() {
  return loadSession(cookies().get(SESSION_COOKIE)?.value);
}
__KV_EOF__

emit 'apps/web/lib/totp.ts' <<'__KV_EOF__'
// TOTP (RFC 6238) tanpa dependensi. Modul ini sengaja murni agar mudah diuji.
import { createHmac, randomBytes, timingSafeEqual } from "node:crypto";

const ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";

export function base32Encode(buf: Buffer): string {
  let bits = 0;
  let value = 0;
  let out = "";
  for (const b of buf) {
    value = (value << 8) | b;
    bits += 8;
    while (bits >= 5) {
      out += ALPHA[(value >>> (bits - 5)) & 31];
      bits -= 5;
    }
    value &= (1 << bits) - 1;
  }
  if (bits > 0) out += ALPHA[(value << (5 - bits)) & 31];
  return out;
}

export function base32Decode(s: string): Buffer {
  const clean = s.replace(/=+$/, "").replace(/\s/g, "").toUpperCase();
  let bits = 0;
  let value = 0;
  const out: number[] = [];
  for (const c of clean) {
    const i = ALPHA.indexOf(c);
    if (i < 0) throw new Error("base32 tidak valid");
    value = (value << 5) | i;
    bits += 5;
    if (bits >= 8) {
      out.push((value >>> (bits - 8)) & 255);
      bits -= 8;
      value &= (1 << bits) - 1;
    }
  }
  return Buffer.from(out);
}

export function generateSecret(): string {
  return base32Encode(randomBytes(20));
}

export function hotp(secret: Buffer, counter: number, digits = 6): string {
  const buf = Buffer.alloc(8);
  buf.writeBigUInt64BE(BigInt(counter));
  const h = createHmac("sha1", secret).update(buf).digest();
  const o = h[h.length - 1] & 0xf;
  const code = (((h[o] & 0x7f) << 24) | (h[o + 1] << 16) | (h[o + 2] << 8) | h[o + 3]) % 10 ** digits;
  return String(code).padStart(digits, "0");
}

/**
 * Verifikasi kode (jendela ±1 langkah). Mengembalikan langkah yang cocok, atau null.
 * lastStep mencegah pemakaian ulang kode yang sama (replay).
 */
export function verifyTotp(secretB32: string, code: string, nowMs = Date.now(), lastStep: number | null = null): number | null {
  if (!/^\d{6}$/.test(code)) return null;
  const secret = base32Decode(secretB32);
  const step = Math.floor(nowMs / 30000);
  const given = Buffer.from(code);
  for (const w of [-1, 0, 1]) {
    const s = step + w;
    if (lastStep !== null && s <= lastStep) continue;
    const want = Buffer.from(hotp(secret, s));
    if (want.length === given.length && timingSafeEqual(want, given)) return s;
  }
  return null;
}

export function otpauthUri(account: string, issuer: string, secret: string): string {
  const label = encodeURIComponent(`${issuer}:${account}`);
  return `otpauth://totp/${label}?secret=${secret}&issuer=${encodeURIComponent(issuer)}&algorithm=SHA1&digits=6&period=30`;
}
__KV_EOF__

emit 'apps/web/lib/types.ts' <<'__KV_EOF__'
export type Status = "INSTALLING" | "INSTALL_FAILED" | "OFFLINE" | "STARTING" | "RUNNING" | "STOPPING" | "ERROR";

export interface LiveStats {
  cpu: number;
  memBytes: number;
  memLimit: number;
  netRx: number;
  netTx: number;
  diskBytes: number;
  ts: number;
}

export interface ServerDTO {
  id: string;
  shortId: string;
  name: string;
  description: string | null;
  status: Status;
  suspended: boolean;
  ownerId: string;
  limits: { memoryMb: number; swapMb: number; cpuPercent: number; diskMb: number };
  node: { id: string; name: string; location: string; online: boolean };
  egg: { id: string; name: string };
  address: { host: string; port: number } | null;
  variables: { id: string; name: string; description: string | null; envKey: string; rules: any; editable: boolean; value: string }[];
  stats: LiveStats | null;
  createdAt: string;
}

export interface Me {
  id: string;
  email: string;
  username: string;
  role: "ADMIN" | "USER";
  totpEnabled: boolean;
}
__KV_EOF__

emit 'apps/web/lib/utils.ts' <<'__KV_EOF__'
import { clsx, type ClassValue } from "clsx";
import { twMerge } from "tailwind-merge";

export function cn(...inputs: ClassValue[]): string {
  return twMerge(clsx(inputs));
}

// Satu formatter untuk semua ukuran memori/disk di UI, supaya pemakaian dan batas
// memakai satuan yang sama (mis. "988 KB" dan "1 MB" tidak lagi dicampur).
export function formatBytes(n: number): string {
  if (!Number.isFinite(n) || n <= 0) return "0 B";
  const u = ["B", "KB", "MB", "GB", "TB"];
  const i = Math.min(Math.floor(Math.log(n) / Math.log(1024)), u.length - 1);
  const v = n / 1024 ** i;
  const digits = i === 0 || v >= 100 ? 0 : 1;
  return `${v.toFixed(digits)} ${u[i]}`;
}

// Nilai dalam MB (batas dari konfigurasi server/node).
export function formatMb(mb: number): string {
  return formatBytes(mb * 1048576);
}

/** Batas 0 berarti tanpa batas, seperti Pterodactyl. */
export function formatLimitMb(mb: number): string {
  return mb === 0 ? "Tanpa batas" : formatMb(mb);
}
__KV_EOF__

emit 'apps/web/middleware.ts' <<'__KV_EOF__'
import { NextResponse } from "next/server";
import type { NextRequest } from "next/server";

// Penjaga ringan: hanya memeriksa keberadaan cookie. Validasi sesi sebenarnya di server.
export function middleware(req: NextRequest) {
  if (!req.cookies.get("kv_session")) {
    const url = req.nextUrl.clone();
    url.pathname = "/login";
    url.search = "";
    return NextResponse.redirect(url);
  }
  return NextResponse.next();
}

export const config = {
  matcher: ["/dashboard/:path*", "/servers/:path*", "/admin/:path*", "/account/:path*"],
};
__KV_EOF__

emit 'apps/web/next-env.d.ts' <<'__KV_EOF__'
/// <reference types="next" />
/// <reference types="next/image-types/global" />
__KV_EOF__

emit 'apps/web/next.config.mjs' <<'__KV_EOF__'
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));

const csp = [
  "default-src 'self'",
  "script-src 'self' 'unsafe-inline' 'unsafe-eval' https://cdn.jsdelivr.net",
  "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com https://cdn.jsdelivr.net",
  "font-src 'self' data: https://fonts.gstatic.com https://cdn.jsdelivr.net",
  "img-src 'self' data: blob:",
  "connect-src 'self' wss: ws: https://cdn.jsdelivr.net",
  "worker-src 'self' blob:",
  "frame-ancestors 'none'",
  "base-uri 'self'",
  "form-action 'self'",
].join("; ");

/** @type {import('next').NextConfig} */
const nextConfig = {
  output: "standalone",
  poweredByHeader: false,
  reactStrictMode: true,
  transpilePackages: ["@kenverse/db"],
  // Build tetap jalan di host kecil; tipe diperiksa terpisah lewat `npm run typecheck`
  typescript: { ignoreBuildErrors: true },
  eslint: { ignoreDuringBuilds: true },
  experimental: {
    outputFileTracingRoot: path.join(here, "../../"),
    serverComponentsExternalPackages: ["@prisma/client", "ioredis"],
  },
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          { key: "Content-Security-Policy", value: csp },
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "X-Frame-Options", value: "DENY" },
          { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
          { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=()" },
          { key: "Strict-Transport-Security", value: "max-age=31536000; includeSubDomains" },
        ],
      },
    ];
  },
};

export default nextConfig;
__KV_EOF__

emit 'apps/web/package.json' <<'__KV_EOF__'
{
  "name": "@kenverse/web",
  "version": "0.3.21",
  "private": true,
  "scripts": {
    "dev": "next dev",
    "build": "next build",
    "start": "next start",
    "typecheck": "tsc --noEmit"
  },
  "dependencies": {
    "@kenverse/db": "*",
    "@monaco-editor/react": "^4.6.0",
    "@prisma/client": "^5.22.0",
    "class-variance-authority": "^0.7.0",
    "clsx": "^2.1.1",
    "framer-motion": "^11.11.17",
    "hash-wasm": "^4.11.0",
    "ioredis": "^5.4.1",
    "jose": "^5.9.6",
    "lucide-react": "^0.460.0",
    "next": "^14.2.18",
    "qrcode": "^1.5.4",
    "react": "^18.3.1",
    "react-dom": "^18.3.1",
    "recharts": "^2.13.3",
    "tailwind-merge": "^2.5.4",
    "zod": "^3.23.8"
  },
  "devDependencies": {
    "@types/node": "^20.17.0",
    "@types/qrcode": "^1.5.5",
    "@types/react": "^18.3.12",
    "@types/react-dom": "^18.3.1",
    "autoprefixer": "^10.4.20",
    "postcss": "^8.4.49",
    "tailwindcss": "^3.4.15",
    "typescript": "^5.6.3"
  }
}
__KV_EOF__

emit 'apps/web/postcss.config.js' <<'__KV_EOF__'
module.exports = { plugins: { tailwindcss: {}, autoprefixer: {} } };
__KV_EOF__

emit 'apps/web/public/kenverse-cli.sh' <<'__KV_EOF__'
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
__KV_EOF__

emit 'apps/web/scripts/create-admin.mjs' <<'__KV_EOF__'
// Membuat akun admin pertama. Exit: 0 = dibuat, 10 = sudah ada, 2 = input tidak valid.
// Password HANYA dibaca dari env KENVERSE_ADMIN_PASSWORD (tidak pernah dari argumen).
import { randomBytes } from "node:crypto";
import { PrismaClient } from "@prisma/client";
import { argon2id } from "hash-wasm";

const email = (process.env.KENVERSE_ADMIN_EMAIL ?? "").trim().toLowerCase();
const username = (process.env.KENVERSE_ADMIN_USER ?? "").trim().toLowerCase();
const password = process.env.KENVERSE_ADMIN_PASSWORD ?? "";
delete process.env.KENVERSE_ADMIN_PASSWORD;

const bad = (m) => {
  console.error("[create-admin] " + m);
  process.exit(2);
};
if (!/^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$/.test(email)) bad("email tidak valid");
if (!/^[A-Za-z0-9_.-]{3,32}$/.test(username)) bad("username tidak valid");
if (password.length < 12) bad("password minimal 12 karakter");
if (password.toLowerCase() === username || password.toLowerCase() === email) bad("password tidak boleh sama dengan username/email");

const prisma = new PrismaClient();
try {
  const existing = await prisma.user.findFirst({ where: { OR: [{ role: "ADMIN" }, { email }, { username }] } });
  if (existing) {
    console.log("[create-admin] admin/akun sudah ada, tidak dibuat ulang.");
    process.exitCode = 10;
  } else {
    // parameter sama dengan apps/web/lib/password.ts
    const passwordHash = await argon2id({ password, salt: randomBytes(16), parallelism: 1, iterations: 2, memorySize: 19456, hashLength: 32, outputType: "encoded" });
    await prisma.user.create({ data: { email, username, passwordHash, role: "ADMIN" } });
    await prisma.auditLog.create({ data: { actorLabel: "installer", action: "user.create", targetType: "user", metadata: { username, role: "ADMIN" } } });
    console.log(`[create-admin] admin dibuat: ${username}`);
  }
} finally {
  await prisma.$disconnect();
}
__KV_EOF__

emit 'apps/web/scripts/seed.mjs' <<'__KV_EOF__'
// Mengisi lokasi default dan egg bawaan. Idempoten: yang sudah ada tidak diubah.
import { PrismaClient } from "@prisma/client";

const prisma = new PrismaClient();

const eggs = [
  {
    name: "Node.js (Bot WhatsApp)",
    description: "Bot WhatsApp / aplikasi Node.js. Unggah file lewat tab File atau isi GIT_REPO.",
    dockerImage: "node:20-bookworm-slim",
    startup: "if [ \"$AUTO_UPDATE\" = \"1\" ] && [ -d .git ]; then if command -v git >/dev/null 2>&1; then git pull; else echo 'AUTO_UPDATE dilewati: image ini tidak punya git'; fi; fi; if [ -n \"$NODE_PACKAGES\" ]; then npm install $NODE_PACKAGES; fi; if [ -n \"$UNNODE_PACKAGES\" ]; then npm uninstall $UNNODE_PACKAGES; fi; if [ -f package.json ]; then npm install --no-audit --no-fund; fi; if [ -n \"$CUSTOM_ENVIRONMENT_VARIABLES\" ]; then IFS=';'; set -f; for line in $CUSTOM_ENVIRONMENT_VARIABLES; do line=$(printf '%s' \"$line\" | sed 's/^ *//;s/ *$//'); if [ -n \"$line\" ]; then export \"$line\"; fi; done; set +f; unset IFS; fi; exec ${CMD_RUN:-npm start}",
    stopType: "SIGNAL",
    stopValue: "SIGTERM",
    startupDoneRegex: null,
    installImage: "alpine:3.20",
    installScript: [
      "set -e",
      "cd /mnt/server",
      "if [ -n \"$GIT_REPO\" ] && [ ! -d .git ]; then",
      "  apk add --no-cache git >/dev/null",
      "  if [ -n \"$GIT_BRANCH\" ]; then git clone --depth 1 --branch \"$GIT_BRANCH\" -- \"$GIT_REPO\" /tmp/repo; else git clone --depth 1 -- \"$GIT_REPO\" /tmp/repo; fi",
      "  cp -a /tmp/repo/. /mnt/server/",
      "fi",
      "if [ ! -f package.json ] && [ -z \"$GIT_REPO\" ]; then",
      "  echo '{\"name\":\"kenverse-bot\",\"version\":\"1.0.0\",\"private\":true,\"main\":\"index.js\",\"scripts\":{\"start\":\"node index.js\"}}' > package.json",
      "  if [ ! -f index.js ]; then echo \"console.log('Halo dari kenverse! Unggah bot kamu lewat tab File.'); setInterval(() => {}, 1 << 30);\" > index.js; fi",
      "fi",
      "echo 'Instalasi selesai.'",
    ].join("\n"),
    fileDenylist: [],
    variables: [
      { name: "Perintah start", description: "Sama seperti CMD_RUN di Pterodactyl. Default npm start (menjalankan script start di package.json).", envKey: "CMD_RUN", defaultValue: "npm start", rules: { type: "string", required: true, regex: "^[A-Za-z0-9 _./:=@-]{1,200}$" }, userViewable: true, userEditable: true },
      { name: "Auto update (git pull)", description: "1 = git pull setiap start. Butuh folder .git dan git; image ini tidak punya git, jadi hanya menampilkan pesan.", envKey: "AUTO_UPDATE", defaultValue: "0", rules: { type: "enum", required: true, options: ["0", "1"] }, userViewable: true, userEditable: true },
      { name: "Paket npm tambahan", description: "Dipasang (npm install) setiap start. Contoh: axios discord.js", envKey: "NODE_PACKAGES", defaultValue: "", rules: { type: "string", required: false, regex: "^[A-Za-z0-9@._/ :=^~+-]{1,500}$" }, userViewable: true, userEditable: true },
      { name: "Paket npm dihapus", description: "Dihapus (npm uninstall) setiap start. Contoh: axios", envKey: "UNNODE_PACKAGES", defaultValue: "", rules: { type: "string", required: false, regex: "^[A-Za-z0-9@._/ :=^~+-]{1,500}$" }, userViewable: true, userEditable: true },
      { name: "Variabel environment", description: "Format KEY=nilai dipisah titik koma, contoh: BOT_TOKEN=abc;OWNER_ID=123", envKey: "CUSTOM_ENVIRONMENT_VARIABLES", defaultValue: "", rules: { type: "string", required: false, regex: "^[\\x20-\\x7E]{1,4000}$" }, userViewable: true, userEditable: true },
      { name: "Repo Git (opsional)", description: "URL https untuk di-clone saat instalasi", envKey: "GIT_REPO", defaultValue: "", rules: { type: "string", required: false, regex: "^https://[A-Za-z0-9._/@:-]{3,200}$" }, userViewable: true, userEditable: false },
      { name: "Branch Git (opsional)", description: null, envKey: "GIT_BRANCH", defaultValue: "", rules: { type: "string", required: false, regex: "^[A-Za-z0-9._/-]{1,64}$" }, userViewable: true, userEditable: false },
    ],
  },
  {
    name: "Minecraft Java (Vanilla)",
    description: "Server Minecraft Java resmi dari Mojang. Versi bisa diatur lewat MC_VERSION.",
    dockerImage: "eclipse-temurin:21-jre",
    startup: "java -Xms128M -Xmx$((SERVER_MEMORY * 85 / 100))M -jar {{JARFILE}} --nogui --port {{SERVER_PORT}}",
    stopType: "COMMAND",
    stopValue: "stop",
    startupDoneRegex: "\\]: Done \\(",
    installImage: "alpine:3.20",
    installScript: [
      "set -e",
      "apk add --no-cache curl jq >/dev/null",
      "cd /mnt/server",
      "if [ \"$EULA\" != \"TRUE\" ]; then echo 'EULA harus TRUE untuk melanjutkan.'; exit 1; fi",
      "M=$(curl -fsSL https://piston-meta.mojang.com/mc/game/version_manifest_v2.json)",
      "V=\"$MC_VERSION\"",
      "if [ \"$V\" = \"latest\" ]; then V=$(echo \"$M\" | jq -r '.latest.release'); fi",
      "U=$(echo \"$M\" | jq -r --arg v \"$V\" '.versions[] | select(.id==$v) | .url')",
      "if [ -z \"$U\" ]; then echo \"Versi $V tidak ditemukan\"; exit 1; fi",
      "J=$(curl -fsSL \"$U\" | jq -r '.downloads.server.url')",
      "echo \"Mengunduh server Minecraft $V ...\"",
      "curl -fsSL -o \"$JARFILE\" \"$J\"",
      "echo 'eula=true' > eula.txt",
      "echo 'Instalasi selesai.'",
    ].join("\n"),
    fileDenylist: [],
    variables: [
      { name: "Versi Minecraft", description: "latest atau nomor versi, mis. 1.21.4", envKey: "MC_VERSION", defaultValue: "latest", rules: { type: "string", required: true, regex: "^(latest|[0-9]+\\.[0-9]+(\\.[0-9]+)?)$" }, userViewable: true, userEditable: false },
      { name: "File server", description: null, envKey: "JARFILE", defaultValue: "server.jar", rules: { type: "string", required: true, regex: "^[a-zA-Z0-9_.-]{1,64}$" }, userViewable: true, userEditable: false },
      { name: "Setujui EULA Minecraft", description: "TRUE berarti kamu menyetujui EULA Mojang", envKey: "EULA", defaultValue: "TRUE", rules: { type: "enum", required: true, options: ["TRUE", "FALSE"] }, userViewable: true, userEditable: false },
    ],
  },
];

try {
  if ((await prisma.location.count()) === 0) {
    await prisma.location.create({ data: { short: "id-1", description: "Indonesia (default)" } });
    console.log("[seed] lokasi default id-1 dibuat");
  }
  const nestFor = async (name) => {
    const nest = await prisma.nest.upsert({
      where: { name },
      update: {},
      create: { name, description: name === "Minecraft" ? "Server Minecraft" : "Bot dan aplikasi Node.js", author: "kenverse" },
    });
    return nest.id;
  };
  for (const { variables, ...egg } of eggs) {
    const nestId = await nestFor(egg.name.includes("Minecraft") ? "Minecraft" : "Bot WhatsApp");
    if (await prisma.egg.findUnique({ where: { name: egg.name } })) {
      await prisma.egg.updateMany({ where: { name: egg.name, nestId: null }, data: { nestId } });
      console.log(`[seed] egg "${egg.name}" sudah ada, dilewati`);
      continue;
    }
    await prisma.egg.create({ data: { ...egg, nestId, author: "kenverse", variables: { create: variables } } });
    console.log(`[seed] egg "${egg.name}" dibuat`);
  }
} finally {
  await prisma.$disconnect();
}
__KV_EOF__

emit 'apps/web/tailwind.config.ts' <<'__KV_EOF__'
import type { Config } from "tailwindcss";

// Warna selain hitam-putih dipetakan ke aksen neon / putih agar UI tetap monokrom + neon.
const solid = (hex: string) =>
  Object.fromEntries([50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 950].map((k) => [k, hex]));

const config: Config = {
  darkMode: "class",
  content: ["./app/**/*.{ts,tsx}", "./components/**/*.{ts,tsx}", "./lib/**/*.{ts,tsx}"],
  theme: {
    extend: {
      colors: {
        bg: "rgb(var(--bg) / <alpha-value>)",
        fg: "rgb(var(--fg) / <alpha-value>)",
        muted: "rgb(var(--muted) / <alpha-value>)",
        neon: { cyan: "#00f0ff", violet: "#ffffff", pink: "#9ef7ff" },
        emerald: solid("#00f0ff"),
        cyan: solid("#00f0ff"),
        sky: solid("#9ef7ff"),
        blue: solid("#9ef7ff"),
        violet: solid("#ffffff"),
        purple: solid("#ffffff"),
        pink: solid("#9ef7ff"),
        amber: solid("#e5e5e5"),
        yellow: solid("#e5e5e5"),
        red: solid("#ff2e63"),
      },
      fontFamily: {
        sans: ["Inter", "ui-sans-serif", "system-ui", "sans-serif"],
        display: ['"Space Grotesk"', "Inter", "ui-sans-serif", "system-ui", "sans-serif"],
        mono: ['"JetBrains Mono"', "ui-monospace", "SFMono-Regular", "Menlo", "monospace"],
      },
      boxShadow: {
        glow: "0 0 24px -4px rgb(0 240 255 / 0.45)",
        "glow-violet": "0 0 24px -4px rgb(255 255 255 / 0.35)",
        "glow-pink": "0 0 24px -4px rgb(158 247 255 / 0.45)",
      },
      keyframes: {
        shimmer: { "100%": { transform: "translateX(100%)" } },
        float: { "0%,100%": { transform: "translateY(0)" }, "50%": { transform: "translateY(-6px)" } },
      },
      animation: { shimmer: "shimmer 1.6s infinite", float: "float 5s ease-in-out infinite" },
    },
  },
  plugins: [],
};

export default config;
__KV_EOF__

emit 'apps/web/tsconfig.json' <<'__KV_EOF__'
{
  "compilerOptions": {
    "target": "ES2022",
    "lib": ["dom", "dom.iterable", "esnext"],
    "allowJs": false,
    "skipLibCheck": true,
    "strict": true,
    "noEmit": true,
    "esModuleInterop": true,
    "module": "esnext",
    "moduleResolution": "bundler",
    "resolveJsonModule": true,
    "isolatedModules": true,
    "jsx": "preserve",
    "incremental": true,
    "plugins": [{ "name": "next" }],
    "paths": { "@/*": ["./*"] }
  },
  "include": ["next-env.d.ts", "**/*.ts", "**/*.tsx", ".next/types/**/*.ts"],
  "exclude": ["node_modules", "scripts", "tests"]
}
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/console.go' <<'__KV_EOF__'
package main

import (
	"bytes"
	"errors"
	"net"
	"strings"
	"sync"
	"time"
)

const (
	ringMax = 500
	maxLine = 4096
)

// Console menampung keluaran container (ring buffer) dan menulis ke stdin-nya.
type Console struct {
	mu      sync.Mutex
	ring    []string
	partial []byte
	stdin   net.Conn
	onLine  func(string)
}

// NewConsole membuat console; onLine dipanggil untuk setiap baris utuh.
func NewConsole(onLine func(string)) *Console { return &Console{onLine: onLine} }

// Feed memasukkan potongan keluaran mentah.
func (c *Console) Feed(b []byte) {
	var lines []string
	c.mu.Lock()
	c.partial = append(c.partial, b...)
	for {
		i := bytes.IndexByte(c.partial, '\n')
		if i < 0 {
			break
		}
		line := strings.TrimRight(string(c.partial[:i]), "\r")
		c.partial = c.partial[i+1:]
		if len(line) > maxLine {
			line = line[:maxLine]
		}
		lines = append(lines, line)
	}
	if len(c.partial) > maxLine*4 {
		lines = append(lines, string(c.partial[:maxLine]))
		c.partial = nil
	}
	if len(c.partial) == 0 {
		c.partial = nil
	}
	for _, l := range lines {
		c.ring = append(c.ring, l)
	}
	if len(c.ring) > ringMax {
		c.ring = append([]string(nil), c.ring[len(c.ring)-ringMax:]...)
	}
	c.mu.Unlock()
	if c.onLine != nil {
		for _, l := range lines {
			c.onLine(l)
		}
	}
}

// History mengembalikan salinan baris terakhir.
func (c *Console) History() []string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return append([]string(nil), c.ring...)
}

// SetStdin mengganti koneksi stdin (nil saat container berhenti).
func (c *Console) SetStdin(conn net.Conn) {
	c.mu.Lock()
	c.stdin = conn
	c.mu.Unlock()
}

// WriteLine mengirim satu baris perintah ke stdin container.
func (c *Console) WriteLine(s string) error {
	c.mu.Lock()
	conn := c.stdin
	c.mu.Unlock()
	if conn == nil {
		return errors.New("server tidak sedang berjalan")
	}
	_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	_, err := conn.Write([]byte(s + "\n"))
	return err
}

// Info menulis pesan sistem berwarna ke console.
func (c *Console) Info(msg string) {
	c.Feed([]byte("\x1b[1;36m[kenverse]\x1b[0m " + msg + "\r\n"))
}
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/main.go' <<'__KV_EOF__'
// kenverse-daemon: agen node yang terhubung KELUAR ke panel kenverse.
package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"syscall"

	"kenverse/daemon/internal/config"
	"kenverse/daemon/internal/docker"
)

var version = "0.3.21"

func main() {
	cfgPath := flag.String("config", "/etc/kenverse/daemon.json", "lokasi file konfigurasi")
	showVersion := flag.Bool("version", false, "tampilkan versi lalu keluar")
	flag.Parse()
	if *showVersion {
		fmt.Println("kenverse-daemon", version)
		return
	}
	log.SetFlags(log.LstdFlags)
	log.SetPrefix("[kenverse-daemon] ")

	if st, err := os.Stat(*cfgPath); err == nil && st.Mode().Perm()&0o077 != 0 {
		log.Printf("peringatan: %s dapat dibaca user lain (jalankan: chmod 600)", *cfgPath)
	}
	cfg, err := config.Load(*cfgPath)
	if err != nil {
		log.Fatalf("gagal memuat konfigurasi: %v", err)
	}
	dk := docker.New(cfg.DockerSock)
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	mgr := NewManager(cfg, dk)
	panel := NewPanel(cfg, mgr)
	mgr.SetSender(panel)
	if err := mgr.Init(ctx); err != nil {
		log.Printf("peringatan: inisialisasi docker: %v (akan dicoba lagi saat terhubung ke panel)", err)
	}
	log.Printf("kenverse-daemon %s berjalan; panel: %s", version, cfg.PanelURL)
	panel.Run(ctx)
	log.Printf("berhenti")
}
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/manager.go' <<'__KV_EOF__'
package main

import (
	"context"
	"encoding/json"
	"log"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"kenverse/daemon/internal/config"
	"kenverse/daemon/internal/docker"
	"kenverse/daemon/internal/files"
)

// Sender mengirim event ke panel.
type Sender interface {
	Send(typ string, data any, droppable bool)
}

// Manager menyimpan semua server di node ini.
type Manager struct {
	cfg    *config.Config
	dk     *docker.Client
	ctx    context.Context
	mu     sync.RWMutex
	srv    map[string]*Server
	sender Sender
	ready  atomic.Bool
}

// NewManager membuat manager kosong.
func NewManager(cfg *config.Config, dk *docker.Client) *Manager {
	return &Manager{cfg: cfg, dk: dk, ctx: context.Background(), srv: map[string]*Server{}}
}

// SetSender mengatur pengirim event (panel).
func (m *Manager) SetSender(s Sender) { m.sender = s }

func (m *Manager) send(typ string, data any, droppable bool) {
	if m.sender != nil {
		m.sender.Send(typ, data, droppable)
	}
}

func (m *Manager) cfgDir() string { return filepath.Join(m.cfg.DataDir, "config") }

func (m *Manager) get(id string) *Server {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.srv[id]
}

func (m *Manager) snapshot() []*Server {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := make([]*Server, 0, len(m.srv))
	for _, s := range m.srv {
		out = append(out, s)
	}
	return out
}

func (m *Manager) newServer(cfg ServerCfg) *Server {
	s := &Server{m: m, id: cfg.ID, cfg: cfg, status: "OFFLINE"}
	s.dir = filepath.Join(m.cfg.DataDir, "servers", cfg.ShortID)
	s.con = NewConsole(s.onLine)
	if cfg.DoneRegex != "" {
		if re, err := regexp.Compile(cfg.DoneRegex); err == nil {
			s.doneRe = re
		}
	}
	return s
}

// Init memuat server dari disk dan menyelaraskan dengan Docker. Aman dipanggil ulang.
func (m *Manager) Init(ctx context.Context) error {
	m.ctx = ctx
	if err := os.MkdirAll(m.cfgDir(), 0o700); err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Join(m.cfg.DataDir, "servers"), 0o755); err != nil {
		return err
	}
	entries, _ := os.ReadDir(m.cfgDir())
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		b, err := os.ReadFile(filepath.Join(m.cfgDir(), e.Name()))
		if err != nil {
			continue
		}
		var p persisted
		if json.Unmarshal(b, &p) != nil || validateCfg(&p.Cfg) != nil {
			log.Printf("melewati konfigurasi rusak: %s", e.Name())
			continue
		}
		m.mu.Lock()
		if _, ok := m.srv[p.Cfg.ID]; !ok {
			s := m.newServer(p.Cfg)
			s.desired = p.Desired
			s.installed = p.Installed
			m.srv[p.Cfg.ID] = s
		}
		m.mu.Unlock()
	}
	go m.diskLoop()
	return m.reconcile(ctx)
}

// EnsureReady mencoba rekonsiliasi lagi bila Docker belum siap saat Init.
func (m *Manager) EnsureReady(ctx context.Context) {
	if !m.ready.Load() {
		if err := m.reconcile(ctx); err != nil {
			log.Printf("docker belum siap: %v", err)
		}
	}
}

func (m *Manager) reconcile(ctx context.Context) error {
	rctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	items, err := m.dk.ListManaged(rctx)
	if err != nil {
		return err
	}
	running := map[string]string{}
	for _, it := range items {
		if it.Labels["kenverse.role"] == "run" && it.State == "running" {
			running[it.Labels["kenverse.server"]] = it.ID
		}
	}
	for _, s := range m.snapshot() {
		s.mu.Lock()
		installed, desired := s.installed, s.desired
		s.mu.Unlock()
		if cid, ok := running[s.id]; ok {
			go s.adopt(ctx, cid)
		} else if !installed {
			go s.install()
		} else if desired {
			_ = s.Power("start")
		}
	}
	m.ready.Store(true)
	return nil
}

func (m *Manager) diskLoop() {
	t := time.NewTicker(60 * time.Second)
	defer t.Stop()
	for {
		for _, s := range m.snapshot() {
			s.diskBytes.Store(files.DirSize(s.dir))
		}
		select {
		case <-m.ctx.Done():
			return
		case <-t.C:
		}
	}
}

// Statuses daftar status semua server (dikirim saat terhubung).
func (m *Manager) Statuses() []map[string]any {
	var out []map[string]any
	for _, s := range m.snapshot() {
		out = append(out, map[string]any{"serverId": s.id, "status": s.getStatus()})
	}
	return out
}

func (m *Manager) create(cfg ServerCfg) (any, error) {
	if err := validateCfg(&cfg); err != nil {
		return nil, err
	}
	m.mu.Lock()
	for _, o := range m.srv {
		if o.id == cfg.ID || o.config().ShortID == cfg.ShortID {
			m.mu.Unlock()
			return nil, errString("server sudah ada di node ini")
		}
	}
	s := m.newServer(cfg)
	m.srv[cfg.ID] = s
	m.mu.Unlock()
	s.persist()
	go s.install()
	return map[string]any{"ok": true}, nil
}

func (m *Manager) sync(cfg ServerCfg) (any, error) {
	if err := validateCfg(&cfg); err != nil {
		return nil, err
	}
	s := m.get(cfg.ID)
	if s == nil {
		return nil, errString("server tidak ditemukan di node")
	}
	s.mu.Lock()
	cfg.ShortID = s.cfg.ShortID // shortId tidak boleh berubah
	s.cfg = cfg
	s.doneRe = nil
	if cfg.DoneRegex != "" {
		if re, err := regexp.Compile(cfg.DoneRegex); err == nil {
			s.doneRe = re
		}
	}
	s.mu.Unlock()
	s.persist()
	return map[string]any{"ok": true}, nil
}

func (m *Manager) remove(id string) (any, error) {
	s := m.get(id)
	if s == nil {
		return map[string]any{"ok": true}, nil
	}
	go func() {
		s.opMu.Lock()
		defer s.opMu.Unlock()
		s.killLocked()
		ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
		defer cancel()
		_ = m.dk.Remove(ctx, s.containerName())
		_ = m.dk.Remove(ctx, s.containerName()+"-install")
		_ = m.dk.NetworkRemove(ctx, s.netName())
		_ = os.RemoveAll(s.dir)
		_ = os.Remove(filepath.Join(m.cfgDir(), s.id+".json"))
		m.mu.Lock()
		delete(m.srv, s.id)
		m.mu.Unlock()
		log.Printf("server %s dihapus", s.config().ShortID)
	}()
	return map[string]any{"ok": true}, nil
}

type errString string

func (e errString) Error() string { return string(e) }
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/panel.go' <<'__KV_EOF__'
package main

import (
	"context"
	"encoding/json"
	"log"
	"math/rand"
	"net/http"
	"runtime"
	"sync"
	"time"

	"kenverse/daemon/internal/config"
	"kenverse/daemon/internal/ws"
)

type frame struct {
	ID   string          `json:"id,omitempty"`
	Type string          `json:"type"`
	Data json.RawMessage `json:"data,omitempty"`
}

// Panel mengelola koneksi WebSocket KELUAR ke panel (reconnect otomatis).
type Panel struct {
	cfg *config.Config
	mgr *Manager
	mu  sync.Mutex
	out chan []byte
	sem chan struct{}
}

// NewPanel membuat pengelola koneksi.
func NewPanel(cfg *config.Config, mgr *Manager) *Panel {
	return &Panel{cfg: cfg, mgr: mgr, sem: make(chan struct{}, 32)}
}

// Send mengantre event ke panel. droppable=true boleh dibuang bila antrean penuh.
func (p *Panel) Send(typ string, data any, droppable bool) {
	b, err := json.Marshal(map[string]any{"type": typ, "data": data})
	if err != nil {
		return
	}
	p.enqueue(b, droppable)
}

func (p *Panel) reply(id, typ string, data any) {
	b, err := json.Marshal(map[string]any{"id": id, "type": typ, "data": data})
	if err != nil {
		return
	}
	p.enqueue(b, false)
}

func (p *Panel) enqueue(b []byte, droppable bool) {
	p.mu.Lock()
	out := p.out
	p.mu.Unlock()
	if out == nil {
		return
	}
	if droppable {
		select {
		case out <- b:
		default:
		}
		return
	}
	select {
	case out <- b:
	case <-time.After(5 * time.Second):
	}
}

// Run terus mencoba terhubung (backoff 1s -> 30s + jitter) sampai ctx selesai.
func (p *Panel) Run(ctx context.Context) {
	backoff := time.Second
	for ctx.Err() == nil {
		started := time.Now()
		err := p.session(ctx)
		if ctx.Err() != nil {
			return
		}
		if err != nil {
			log.Printf("koneksi ke panel gagal/terputus: %v", err)
		}
		if time.Since(started) > 60*time.Second {
			backoff = time.Second
		}
		wait := backoff + time.Duration(rand.Int63n(int64(backoff/2)+1))
		select {
		case <-time.After(wait):
		case <-ctx.Done():
			return
		}
		backoff *= 2
		if backoff > 30*time.Second {
			backoff = 30 * time.Second
		}
	}
}

func (p *Panel) session(ctx context.Context) error {
	hdr := http.Header{}
	hdr.Set("Authorization", "Bearer "+p.cfg.Token)
	hdr.Set("User-Agent", "kenverse-daemon/"+version)
	conn, err := ws.Dial(p.cfg.WSURL(), hdr, 15*time.Second, p.cfg.InsecureSkipVerify)
	if err != nil {
		return err
	}
	conn.SetIdleTimeout(75 * time.Second)
	out := make(chan []byte, 1024)
	done := make(chan struct{})
	p.mu.Lock()
	p.out = out
	p.mu.Unlock()
	defer func() {
		p.mu.Lock()
		p.out = nil
		p.mu.Unlock()
		close(done)
		conn.Close()
	}()
	log.Printf("terhubung ke panel")

	go func() {
		t := time.NewTicker(25 * time.Second)
		defer t.Stop()
		for {
			select {
			case b := <-out:
				if err := conn.WriteText(b); err != nil {
					conn.Close()
					return
				}
			case <-t.C:
				if err := conn.Ping(); err != nil {
					conn.Close()
					return
				}
			case <-done:
				return
			case <-ctx.Done():
				conn.Close()
				return
			}
		}
	}()

	p.sendHello(ctx)
	for {
		op, data, err := conn.ReadMessage()
		if err != nil {
			return err
		}
		if op != ws.OpText {
			continue
		}
		var f frame
		if json.Unmarshal(data, &f) != nil {
			continue
		}
		p.dispatch(f)
	}
}

func (p *Panel) sendHello(ctx context.Context) {
	p.mgr.EnsureReady(ctx)
	dv := ""
	vctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	if v, err := p.mgr.dk.Version(vctx); err == nil {
		dv = v.Version
	}
	p.Send("hello", map[string]any{"version": version, "os": runtime.GOOS, "arch": runtime.GOARCH, "dockerVersion": dv}, false)
	for _, st := range p.mgr.Statuses() {
		p.Send("server.status", st, false)
	}
}

func (p *Panel) dispatch(f frame) {
	if f.ID == "" {
		p.mgr.HandleEvent(f.Type, f.Data)
		return
	}
	p.sem <- struct{}{}
	go func() {
		defer func() { <-p.sem }()
		defer func() {
			if r := recover(); r != nil {
				log.Printf("panic saat memproses %s: %v", f.Type, r)
				p.reply(f.ID, "err", map[string]string{"message": "kesalahan internal daemon", "code": "internal"})
			}
		}()
		res, err := p.mgr.Handle(f.Type, f.Data)
		if err != nil {
			p.reply(f.ID, "err", map[string]string{"message": err.Error(), "code": errCode(err)})
			return
		}
		p.reply(f.ID, "res", res)
	}()
}
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/rpc.go' <<'__KV_EOF__'
package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"os"
	"unicode/utf8"

	"kenverse/daemon/internal/files"
)

// protocolVersion dinaikkan setiap ada perubahan tipe/format pesan.
// Panel (lib/protocol.ts) harus memakai nilai yang sama; bila tidak, panel meminta node diperbarui.
const protocolVersion = 3

const (
	maxEditBytes  = 2 << 20
	maxWriteBytes = 10 << 20
)

// rpcErr: error dengan kode mesin. Panel memetakan kode ini ke pesan Indonesia.
type rpcErr struct {
	Code string
	Msg  string
}

func (e rpcErr) Error() string { return e.Msg }

// errCode mengambil kode error untuk balasan ke panel.
func errCode(err error) string {
	var re rpcErr
	if errors.As(err, &re) {
		return re.Code
	}
	var es errString
	if errors.As(err, &es) {
		return "invalid"
	}
	return "internal"
}

// fsErr menerjemahkan error file ke kode + pesan aman (tanpa membocorkan path host).
func fsErr(err error) error {
	switch {
	case errors.Is(err, files.ErrEscape):
		return rpcErr{"escape", "path keluar dari direktori server"}
	case errors.Is(err, files.ErrDenied):
		return rpcErr{"denied", "path ini dilindungi dan tidak boleh diubah"}
	case errors.Is(err, files.ErrDiskFull):
		return rpcErr{"disk_full", "kuota disk server terlampaui"}
	case errors.Is(err, files.ErrTooLarge):
		return rpcErr{"too_large", "ukuran atau jumlah file melebihi batas"}
	case errors.Is(err, files.ErrIsDir):
		return rpcErr{"is_dir", "path adalah direktori"}
	case errors.Is(err, files.ErrExists):
		return rpcErr{"exists", "sudah ada"}
	case errors.Is(err, files.ErrArchive):
		return rpcErr{"archive_invalid", "arsip rusak atau tidak bisa dibaca"}
	case errors.Is(err, files.ErrUnsupported):
		return rpcErr{"unsupported_format", "format belum didukung"}
	case errors.Is(err, files.ErrBomb):
		return rpcErr{"archive_bomb", "arsip ditolak karena rasio kompresinya mencurigakan"}
	case errors.Is(err, files.ErrCanceled):
		return rpcErr{"canceled", "operasi dibatalkan"}
	case errors.Is(err, os.ErrNotExist):
		return rpcErr{"not_found", "tidak ditemukan"}
	case errors.Is(err, os.ErrPermission):
		return rpcErr{"permission", "izin ditolak"}
	default:
		return rpcErr{"internal", "operasi file gagal"}
	}
}

type serverReq struct {
	ServerID string `json:"serverId"`
}

// HandleEvent memproses pesan tanpa id (tidak perlu balasan).
func (m *Manager) HandleEvent(typ string, raw json.RawMessage) {
	var r serverReq
	if json.Unmarshal(raw, &r) != nil {
		return
	}
	s := m.get(r.ServerID)
	if s == nil {
		return
	}
	switch typ {
	case "console.subscribe":
		s.subscribed.Store(true)
		m.send("console.history", map[string]any{"serverId": s.id, "lines": s.con.History()}, false)
	case "console.unsubscribe":
		s.subscribed.Store(false)
	}
}

// Handle memproses permintaan RPC dari panel.
func (m *Manager) Handle(typ string, raw json.RawMessage) (any, error) {
	switch typ {
	case "node.info":
		return map[string]any{
			"version":  version,
			"protocol": protocolVersion,
			"features": []string{"fs.extract", "fs.job", "fs.jobCancel", "fs.archive.zip"},
		}, nil
	case "console.subscribe", "console.unsubscribe":
		m.HandleEvent(typ, raw)
		return map[string]any{"ok": true}, nil
	case "server.create", "server.sync":
		var cfg ServerCfg
		if err := json.Unmarshal(raw, &cfg); err != nil {
			return nil, errString("data tidak valid")
		}
		if typ == "server.create" {
			return m.create(cfg)
		}
		return m.sync(cfg)
	case "server.delete":
		var r serverReq
		if json.Unmarshal(raw, &r) != nil || !reUUID.MatchString(r.ServerID) {
			return nil, errString("data tidak valid")
		}
		return m.remove(r.ServerID)
	}

	var req struct {
		ServerID string   `json:"serverId"`
		Action   string   `json:"action"`
		Text     string   `json:"text"`
		Path     string   `json:"path"`
		To       string   `json:"to"`
		Paths    []string `json:"paths"`
		Content  string   `json:"content"`
		Data     string   `json:"data"`
		Offset   int64    `json:"offset"`
		Last     bool     `json:"last"`
		JobID    string   `json:"jobId"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		return nil, errString("data tidak valid")
	}
	s := m.get(req.ServerID)
	if s == nil {
		return nil, rpcErr{"not_found", "server tidak ditemukan di node"}
	}
	switch typ {
	case "server.power":
		if err := s.Power(req.Action); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true}, nil
	case "server.command":
		if err := s.Command(req.Text); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true}, nil
	}

	// ---- file manager ----
	fs := s.fs()
	switch typ {
	case "fs.list":
		entries, err := fs.List(req.Path)
		if err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"entries": entries}, nil
	case "fs.read":
		b, bin, err := fs.Read(req.Path, maxEditBytes)
		if err != nil {
			return nil, fsErr(err)
		}
		if bin || !utf8.Valid(b) {
			out := map[string]any{"binary": true, "content": ""}
			if raw, rerr := fs.ReadRaw(req.Path, maxEditBytes); rerr == nil {
				out["data"] = base64.StdEncoding.EncodeToString(raw)
			}
			return out, nil
		}
		return map[string]any{"binary": false, "content": string(b), "size": len(b)}, nil
	case "fs.write":
		if len(req.Content) > maxWriteBytes {
			return nil, fsErr(files.ErrTooLarge)
		}
		if err := fs.Write(req.Path, []byte(req.Content)); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.mkdir":
		if err := fs.Mkdir(req.Path); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.delete":
		if err := fs.Delete(req.Path); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.rename":
		if err := fs.Rename(req.Path, req.To); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.archive":
		if err := fs.Compress(req.Paths, req.To); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.extract":
		j, err := startExtract(s.id, fs, req.Path, req.To)
		if err != nil {
			return nil, err
		}
		return map[string]any{"ok": true, "jobId": j, "state": "running"}, nil
	case "fs.job":
		return jobStatus(req.JobID, s.id)
	case "fs.jobCancel":
		if err := cancelJob(req.JobID, s.id); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true}, nil
	case "fs.upload":
		b, err := base64.StdEncoding.DecodeString(req.Data)
		if err != nil || len(b) > 4<<20 {
			return nil, errString("potongan unggahan tidak valid")
		}
		limit := s.config().UploadLimitMb * 1024 * 1024
		if err := fs.WriteChunk(req.Path, req.Offset, b, req.Last, limit); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	}
	return nil, rpcErr{"unknown_request", "jenis permintaan tidak dikenal: " + typ}
}
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/server.go' <<'__KV_EOF__'
package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"kenverse/daemon/internal/docker"
	"kenverse/daemon/internal/files"
)

// Alloc satu pasangan IP:port yang dialokasikan ke server.
type Alloc struct {
	IP   string `json:"ip"`
	Port int    `json:"port"`
}

// ServerCfg konfigurasi server yang dikirim panel.
type ServerCfg struct {
	ID            string            `json:"serverId"`
	ShortID       string            `json:"shortId"`
	Name          string            `json:"name"`
	Image         string            `json:"image"`
	Startup       string            `json:"startup"`
	StopType      string            `json:"stopType"`
	StopValue     string            `json:"stopValue"`
	DoneRegex     string            `json:"doneRegex"`
	Env           map[string]string `json:"env"`
	MemoryMb      int64             `json:"memoryMb"`
	SwapMb        int64             `json:"swapMb"`
	CPUPercent    int64             `json:"cpuPercent"`
	DiskMb        int64             `json:"diskMb"`
	PidsLimit     int64             `json:"pidsLimit"`
	Allocations   []Alloc           `json:"allocations"`
	Primary       Alloc             `json:"primary"`
	InstallImage  string            `json:"installImage"`
	InstallScript string            `json:"installScript"`
	Denylist      []string          `json:"denylist"`
	UploadLimitMb int64             `json:"uploadLimitMb"`
}

type persisted struct {
	Cfg       ServerCfg `json:"cfg"`
	Desired   bool      `json:"desired"`
	Installed bool      `json:"installed"`
}

var (
	reUUID   = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
	reShort  = regexp.MustCompile(`^[0-9a-f]{8}$`)
	reEnvKey = regexp.MustCompile(`^[A-Z_][A-Z0-9_]{0,63}$`)
	reImage  = regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9._/:@-]{0,254}$`)
	reTpl    = regexp.MustCompile(`\{\{[A-Z0-9_]+\}\}`)
	reSignal = regexp.MustCompile(`^SIG[A-Z0-9]{2,10}$`)
	reANSI   = regexp.MustCompile(`\x1b\[[0-9;?]*[a-zA-Z]`)
)

func validateCfg(c *ServerCfg) error {
	if !reUUID.MatchString(c.ID) {
		return errors.New("serverId tidak valid")
	}
	if !reShort.MatchString(c.ShortID) {
		return errors.New("shortId tidak valid")
	}
	if !reImage.MatchString(c.Image) {
		return errors.New("nama image tidak valid")
	}
	if c.InstallImage != "" && !reImage.MatchString(c.InstallImage) {
		return errors.New("image instalasi tidak valid")
	}
	// 0 = tanpa batas (seperti Pterodactyl). Swap -1 = swap tanpa batas, 0 = tanpa swap.
	if c.MemoryMb != 0 && (c.MemoryMb < 16 || c.MemoryMb > 4194304) {
		return errors.New("batas memori tidak valid")
	}
	if c.SwapMb < -1 || c.SwapMb > 4194304 {
		return errors.New("batas swap tidak valid")
	}
	if c.CPUPercent != 0 && (c.CPUPercent < 5 || c.CPUPercent > 6400) {
		return errors.New("batas CPU tidak valid")
	}
	if c.DiskMb < 0 {
		return errors.New("batas disk tidak valid")
	}
	if c.PidsLimit <= 0 {
		c.PidsLimit = 512
	}
	if len(c.Startup) == 0 || len(c.Startup) > 4096 {
		return errors.New("startup command tidak valid")
	}
	if c.StopType != "COMMAND" && c.StopType != "SIGNAL" {
		return errors.New("stopType tidak valid")
	}
	if len(c.InstallScript) > 65536 {
		return errors.New("skrip instalasi terlalu besar")
	}
	for k, v := range c.Env {
		if !reEnvKey.MatchString(k) {
			return fmt.Errorf("nama variabel env tidak valid: %q", k)
		}
		if len(v) > 4096 || strings.ContainsRune(v, 0) {
			return fmt.Errorf("nilai env %s tidak valid", k)
		}
	}
	if len(c.Allocations) == 0 {
		return errors.New("server butuh minimal satu alokasi port")
	}
	for _, a := range c.Allocations {
		if net.ParseIP(a.IP) == nil || a.Port < 1 || a.Port > 65535 {
			return errors.New("alokasi IP/port tidak valid")
		}
	}
	if net.ParseIP(c.Primary.IP) == nil || c.Primary.Port < 1 || c.Primary.Port > 65535 {
		return errors.New("alokasi utama tidak valid")
	}
	if c.DoneRegex != "" {
		if _, err := regexp.Compile(c.DoneRegex); err != nil {
			return errors.New("doneRegex tidak valid")
		}
	}
	if c.UploadLimitMb <= 0 {
		c.UploadLimitMb = 100
	}
	return nil
}

// Server mengelola satu server game/bot.
type Server struct {
	m   *Manager
	id  string
	dir string
	con *Console

	opMu sync.Mutex // serialisasi operasi power/instal

	mu          sync.Mutex
	cfg         ServerCfg
	doneRe      *regexp.Regexp
	status      string
	desired     bool
	installed   bool
	exited      chan struct{}
	cancelStats context.CancelFunc

	subscribed atomic.Bool
	diskBytes  atomic.Int64
}

func (s *Server) config() ServerCfg {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.cfg
}

func (s *Server) getStatus() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.status
}

func (s *Server) setStatus(st string) {
	s.mu.Lock()
	changed := s.status != st
	s.status = st
	s.mu.Unlock()
	if changed {
		s.m.send("server.status", map[string]any{"serverId": s.id, "status": st}, false)
	}
}

// setStatusIf mengubah status hanya bila status saat ini == from.
func (s *Server) setStatusIf(from, to string) {
	s.mu.Lock()
	ok := s.status == from
	if ok {
		s.status = to
	}
	s.mu.Unlock()
	if ok {
		s.m.send("server.status", map[string]any{"serverId": s.id, "status": to}, false)
	}
}

func (s *Server) setDesired(v bool) {
	s.mu.Lock()
	s.desired = v
	s.mu.Unlock()
	s.persist()
}

func (s *Server) persist() {
	s.mu.Lock()
	p := persisted{Cfg: s.cfg, Desired: s.desired, Installed: s.installed}
	s.mu.Unlock()
	b, err := json.MarshalIndent(p, "", "  ")
	if err != nil {
		return
	}
	path := filepath.Join(s.m.cfgDir(), s.id+".json")
	tmp := path + ".tmp"
	if os.WriteFile(tmp, b, 0o600) == nil {
		_ = os.Rename(tmp, path)
	}
}

func (s *Server) containerName() string { return "kv-" + s.cfg.ShortID }
func (s *Server) netName() string       { return "kv-" + s.cfg.ShortID }

func (s *Server) onLine(line string) {
	if s.subscribed.Load() {
		s.m.send("console.line", map[string]any{"serverId": s.id, "line": line}, true)
	}
	s.mu.Lock()
	re := s.doneRe
	st := s.status
	s.mu.Unlock()
	if re != nil && st == "STARTING" && re.MatchString(reANSI.ReplaceAllString(line, "")) {
		s.setStatusIf("STARTING", "RUNNING")
	}
}

func (s *Server) fs() *files.FS {
	cfg := s.config()
	return &files.FS{
		Root:            s.dir,
		Denylist:        cfg.Denylist,
		UID:             s.m.cfg.ContainerUID,
		GID:             s.m.cfg.ContainerGID,
		DiskUsed:        func() int64 { return s.diskBytes.Load() },
		DiskLimit:       cfg.DiskMb * 1024 * 1024,
		ExtractMaxFiles: s.m.cfg.ExtractMaxFiles,
		ExtractMaxBytes: s.m.cfg.ExtractMaxBytes,
	}
}

// ---------- konfigurasi container ----------

func convertStartup(s string) string {
	return reTpl.ReplaceAllStringFunc(s, func(m string) string {
		return `"$` + m[2:len(m)-2] + `"`
	})
}

func buildEnv(cfg ServerCfg) []string {
	m := map[string]string{}
	for k, v := range cfg.Env {
		m[k] = v
	}
	m["HOME"] = "/home/container"
	m["SERVER_MEMORY"] = strconv.FormatInt(cfg.MemoryMb, 10)
	m["SERVER_IP"] = "0.0.0.0"
	m["SERVER_PORT"] = strconv.Itoa(cfg.Primary.Port)
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make([]string, 0, len(keys))
	for _, k := range keys {
		out = append(out, k+"="+m[k])
	}
	return out
}

// cpuQuota mengubah persen CPU menjadi CpuQuota Docker (periode 100000 us). 0 = tanpa batas.
func cpuQuota(percent int64) int64 {
	if percent <= 0 {
		return 0
	}
	return percent * 1000
}

// swapLimit menghitung MemorySwap Docker. Docker: 0 = tanpa swap, -1 = swap tanpa batas.
// Bila RAM tanpa batas (0), swap terbatas tidak bisa dipasang di Docker, jadi hanya -1 yang diterapkan.
func swapLimit(memMb, swapMb int64) int64 {
	if swapMb < 0 {
		return -1
	}
	if memMb == 0 {
		return 0
	}
	return memMb*1024*1024 + swapMb*1024*1024
}

func (s *Server) hostConfig(cfg ServerCfg, bind string, run bool) map[string]any {
	mem := cfg.MemoryMb * 1024 * 1024
	memSwap := swapLimit(cfg.MemoryMb, cfg.SwapMb)
	hc := map[string]any{
		"Binds":         []string{s.dir + ":" + bind + ":rw"},
		"Memory":        mem,
		"MemorySwap":    memSwap,
		// CpuQuota seperti Pterodactyl: 100 = 1 core, 0 = tanpa batas. Tidak dibatasi jumlah core host.
		"CpuPeriod":    int64(100000),
		"CpuQuota":     cpuQuota(cfg.CPUPercent),
		"PidsLimit":     cfg.PidsLimit,
		"CapDrop":       []string{"ALL"},
		"SecurityOpt":   []string{"no-new-privileges:true"},
		"NetworkMode":   s.netName(),
		"RestartPolicy": map[string]any{"Name": "no"},
		"LogConfig":     map[string]any{"Type": "json-file", "Config": map[string]string{"max-size": "5m", "max-file": "1"}},
	}
	if run {
		hc["ReadonlyRootfs"] = true
		hc["Tmpfs"] = map[string]string{"/tmp": "rw,nosuid,size=128m"}
		bindings := map[string]any{}
		for _, a := range cfg.Allocations {
			for _, proto := range []string{"tcp", "udp"} {
				key := fmt.Sprintf("%d/%s", a.Port, proto)
				bindings[key] = []map[string]string{{"HostIp": a.IP, "HostPort": strconv.Itoa(a.Port)}}
			}
		}
		hc["PortBindings"] = bindings
	} else {
		// instalasi butuh beberapa capability (chown dsb.) tapi tidak port publik
		hc["CapAdd"] = []string{"CHOWN", "DAC_OVERRIDE", "FOWNER", "SETUID", "SETGID", "SETFCAP"}
	}
	return hc
}

func (s *Server) runSpec(cfg ServerCfg) map[string]any {
	exposed := map[string]any{}
	for _, a := range cfg.Allocations {
		exposed[fmt.Sprintf("%d/tcp", a.Port)] = struct{}{}
		exposed[fmt.Sprintf("%d/udp", a.Port)] = struct{}{}
	}
	return map[string]any{
		"Image":        cfg.Image,
		"Hostname":     cfg.ShortID,
		"User":         fmt.Sprintf("%d:%d", s.m.cfg.ContainerUID, s.m.cfg.ContainerGID),
		"Cmd":          []string{"/bin/sh", "-c", convertStartup(cfg.Startup)},
		"Env":          buildEnv(cfg),
		"WorkingDir":   "/home/container",
		"Tty":          true,
		"OpenStdin":    true,
		"StdinOnce":    false,
		"Labels":       map[string]string{"kenverse.managed": "1", "kenverse.server": s.id, "kenverse.role": "run"},
		"ExposedPorts": exposed,
		"HostConfig":   s.hostConfig(cfg, "/home/container", true),
	}
}

func (s *Server) ensureImage(ctx context.Context, image string) error {
	ok, err := s.m.dk.ImageExists(ctx, image)
	if err != nil {
		return err
	}
	if ok {
		return nil
	}
	s.con.Info("Menarik image " + image + " ...")
	if err := s.m.dk.PullImage(ctx, image, func(st string) { s.con.Info(st) }); err != nil {
		return fmt.Errorf("gagal menarik image: %w", err)
	}
	return nil
}

// ---------- siklus hidup ----------

func (s *Server) runContainer(ctx context.Context) error {
	cfg := s.config()
	dk := s.m.dk
	_ = dk.Remove(ctx, s.containerName())
	if err := os.MkdirAll(s.dir, 0o755); err != nil {
		return err
	}
	if err := s.ensureImage(ctx, cfg.Image); err != nil {
		return err
	}
	if err := dk.NetworkEnsure(ctx, s.netName(), map[string]string{"kenverse.managed": "1"}); err != nil {
		return err
	}
	cid, err := dk.Create(ctx, s.containerName(), s.runSpec(cfg))
	if err != nil {
		return err
	}
	conn, br, err := dk.Attach(ctx, cid, true)
	if err != nil {
		_ = dk.Remove(ctx, cid)
		return err
	}
	if err := dk.Start(ctx, cid); err != nil {
		conn.Close()
		_ = dk.Remove(ctx, cid)
		return err
	}
	s.watch(cid, conn, br)
	return nil
}

// watch memulai pembaca keluaran dan pemantau statistik untuk container yang berjalan.
func (s *Server) watch(cid string, conn net.Conn, br *bufio.Reader) {
	ch := make(chan struct{})
	sctx, cancel := context.WithCancel(s.m.ctx)
	s.mu.Lock()
	s.exited = ch
	s.cancelStats = cancel
	s.mu.Unlock()
	s.con.SetStdin(conn)
	go func() {
		buf := make([]byte, 8192)
		for {
			n, err := br.Read(buf)
			if n > 0 {
				s.con.Feed(buf[:n])
			}
			if err != nil {
				break
			}
		}
		conn.Close()
		s.con.SetStdin(nil)
		s.onExit(cid)
	}()
	go s.statsLoop(sctx, cid)
}

// adopt menyambung kembali ke container yang sudah berjalan (setelah daemon restart).
func (s *Server) adopt(ctx context.Context, cid string) {
	if raw, err := s.m.dk.Logs(ctx, cid, 200); err == nil {
		s.con.Feed(raw)
		s.con.Feed([]byte("\r\n"))
	}
	conn, br, err := s.m.dk.Attach(ctx, cid, true)
	if err != nil {
		s.con.Info("gagal menyambung ke container: " + err.Error())
		s.setStatus("ERROR")
		return
	}
	s.setStatus("RUNNING")
	s.mu.Lock()
	s.desired = true
	s.mu.Unlock()
	s.watch(cid, conn, br)
}

func (s *Server) onExit(cid string) {
	if s.m.ctx.Err() != nil {
		return
	}
	ctx, cancel := context.WithTimeout(s.m.ctx, 10*time.Second)
	defer cancel()
	msg := "Container berhenti"
	if info, err := s.m.dk.Inspect(ctx, cid); err == nil {
		if info.State.Running {
			// koneksi attach putus tetapi container masih hidup: sambung ulang
			time.Sleep(2 * time.Second)
			go s.adopt(s.m.ctx, cid)
			return
		}
		msg = fmt.Sprintf("Container berhenti (exit code %d)", info.State.ExitCode)
		if info.State.OOMKilled {
			msg += " — kehabisan memori (OOM)"
		}
	}
	s.con.Info(msg)
	s.mu.Lock()
	if s.cancelStats != nil {
		s.cancelStats()
		s.cancelStats = nil
	}
	ch := s.exited
	s.exited = nil
	s.mu.Unlock()
	if ch != nil {
		close(ch)
	}
	s.setDesired(false)
	s.setStatus("OFFLINE")
}

func (s *Server) startLocked() {
	switch s.getStatus() {
	case "RUNNING", "STARTING", "STOPPING":
		return
	}
	s.setStatus("STARTING")
	s.setDesired(true)
	ctx, cancel := context.WithTimeout(s.m.ctx, 10*time.Minute)
	defer cancel()
	if err := s.runContainer(ctx); err != nil {
		s.con.Info("Gagal menjalankan server: " + err.Error())
		s.setDesired(false)
		s.setStatus("OFFLINE")
		return
	}
	if s.config().DoneRegex == "" {
		s.setStatusIf("STARTING", "RUNNING")
	}
}

func (s *Server) stopLocked() {
	s.mu.Lock()
	ch := s.exited
	s.mu.Unlock()
	if ch == nil {
		if s.getStatus() != "OFFLINE" && s.getStatus() != "INSTALL_FAILED" {
			s.setStatus("OFFLINE")
		}
		return
	}
	s.setStatus("STOPPING")
	s.setDesired(false)
	cfg := s.config()
	ctx, cancel := context.WithTimeout(s.m.ctx, 15*time.Second)
	defer cancel()
	if cfg.StopType == "COMMAND" {
		if err := s.con.WriteLine(cfg.StopValue); err != nil {
			_ = s.m.dk.Kill(ctx, s.containerName(), "SIGTERM")
		}
	} else {
		sig := cfg.StopValue
		if !reSignal.MatchString(sig) {
			sig = "SIGTERM"
		}
		_ = s.m.dk.Kill(ctx, s.containerName(), sig)
	}
	select {
	case <-ch:
		return
	case <-time.After(30 * time.Second):
	}
	s.con.Info("Server tidak berhenti dalam 30 detik, dipaksa mati (SIGKILL)")
	s.killLocked()
}

func (s *Server) killLocked() {
	s.mu.Lock()
	ch := s.exited
	s.mu.Unlock()
	if ch == nil {
		return
	}
	ctx, cancel := context.WithTimeout(s.m.ctx, 10*time.Second)
	defer cancel()
	_ = s.m.dk.Kill(ctx, s.containerName(), "SIGKILL")
	select {
	case <-ch:
	case <-time.After(10 * time.Second):
	}
}

// Power menjalankan aksi start/stop/restart/kill di latar belakang.
func (s *Server) Power(action string) error {
	switch action {
	case "start", "stop", "restart", "kill":
	default:
		return errors.New("aksi tidak dikenal")
	}
	if !s.opMu.TryLock() {
		return errors.New("server sedang memproses perintah lain")
	}
	if st := s.getStatus(); st == "INSTALLING" {
		s.opMu.Unlock()
		return errors.New("server masih dalam proses instalasi")
	}
	go func() {
		defer s.opMu.Unlock()
		switch action {
		case "start":
			s.startLocked()
		case "stop":
			s.stopLocked()
		case "restart":
			s.stopLocked()
			s.startLocked()
		case "kill":
			s.killLocked()
		}
	}()
	return nil
}

// Command mengirim perintah ke console server.
func (s *Server) Command(text string) error {
	if len(text) == 0 || len(text) > 4096 || strings.ContainsAny(text, "\r\n\x00") {
		return errors.New("perintah tidak valid")
	}
	st := s.getStatus()
	if st != "RUNNING" && st != "STARTING" {
		return errors.New("server tidak sedang berjalan")
	}
	return s.con.WriteLine(text)
}

// ---------- instalasi ----------

func (s *Server) install() {
	s.opMu.Lock()
	defer s.opMu.Unlock()
	cfg := s.config()
	s.setStatus("INSTALLING")
	ok := s.doInstall(cfg)
	if ok {
		s.mu.Lock()
		s.installed = true
		s.mu.Unlock()
		s.persist()
		s.setStatus("OFFLINE")
	} else {
		s.setStatus("INSTALL_FAILED")
	}
	s.m.send("install.done", map[string]any{"serverId": s.id, "ok": ok}, false)
}

func (s *Server) doInstall(cfg ServerCfg) bool {
	ctx, cancel := context.WithTimeout(s.m.ctx, 20*time.Minute)
	defer cancel()
	uid, gid := s.m.cfg.ContainerUID, s.m.cfg.ContainerGID
	if err := os.MkdirAll(s.dir, 0o755); err != nil {
		s.con.Info("gagal membuat direktori: " + err.Error())
		return false
	}
	_ = os.Chown(s.dir, uid, gid)
	if cfg.InstallScript == "" || cfg.InstallImage == "" {
		return true
	}
	dk := s.m.dk
	name := s.containerName() + "-install"
	_ = dk.Remove(ctx, name)
	s.con.Info("Memulai instalasi ...")
	if err := s.ensureImage(ctx, cfg.InstallImage); err != nil {
		s.con.Info(err.Error())
		return false
	}
	if err := dk.NetworkEnsure(ctx, s.netName(), map[string]string{"kenverse.managed": "1"}); err != nil {
		s.con.Info("gagal membuat network: " + err.Error())
		return false
	}
	spec := map[string]any{
		"Image":      cfg.InstallImage,
		"Cmd":        []string{"/bin/sh", "-c", cfg.InstallScript},
		"Env":        buildEnv(cfg),
		"WorkingDir": "/mnt/server",
		"Tty":        true,
		"Labels":     map[string]string{"kenverse.managed": "1", "kenverse.server": s.id, "kenverse.role": "install"},
		"HostConfig": s.hostConfig(cfg, "/mnt/server", false),
	}
	cid, err := dk.Create(ctx, name, spec)
	if err != nil {
		s.con.Info("gagal membuat container instalasi: " + err.Error())
		return false
	}
	defer func() { _ = dk.Remove(context.Background(), cid) }()
	conn, br, err := dk.Attach(ctx, cid, false)
	if err != nil {
		s.con.Info("gagal attach: " + err.Error())
		return false
	}
	if err := dk.Start(ctx, cid); err != nil {
		conn.Close()
		s.con.Info("gagal memulai instalasi: " + err.Error())
		return false
	}
	readDone := make(chan struct{})
	go func() {
		defer close(readDone)
		buf := make([]byte, 8192)
		for {
			n, err := br.Read(buf)
			if n > 0 {
				s.con.Feed(buf[:n])
			}
			if err != nil {
				return
			}
		}
	}()
	code, err := dk.Wait(ctx, cid)
	select {
	case <-readDone:
	case <-time.After(5 * time.Second):
	}
	conn.Close()
	files.ChownTree(s.dir, uid, gid)
	if err != nil {
		s.con.Info("instalasi gagal: " + err.Error())
		return false
	}
	if code != 0 {
		s.con.Info(fmt.Sprintf("instalasi gagal (exit code %d)", code))
		return false
	}
	s.con.Info("Instalasi selesai.")
	return true
}

// ---------- statistik ----------

func (s *Server) statsLoop(ctx context.Context, cid string) {
	var lastSent time.Time
	_ = s.m.dk.StreamStats(ctx, cid, func(st *docker.Stats) {
		cpu := 0.0
		delta := float64(st.CPUStats.CPUUsage.TotalUsage) - float64(st.PreCPUStats.CPUUsage.TotalUsage)
		sysDelta := float64(st.CPUStats.SystemUsage) - float64(st.PreCPUStats.SystemUsage)
		online := float64(st.CPUStats.OnlineCPUs)
		if online == 0 {
			online = 1
		}
		if sysDelta > 0 && delta >= 0 {
			cpu = delta / sysDelta * online * 100
		}
		mem := st.MemoryStats.Usage
		sub := st.MemoryStats.Stats.InactiveFile
		if sub == 0 {
			sub = st.MemoryStats.Stats.Cache
		}
		if mem > sub {
			mem -= sub
		}
		var rx, tx uint64
		for _, n := range st.Networks {
			rx += n.RxBytes
			tx += n.TxBytes
		}
		interval := 15 * time.Second
		if s.subscribed.Load() {
			interval = 2 * time.Second
		}
		if time.Since(lastSent) >= interval {
			lastSent = time.Now()
			s.m.send("stats", map[string]any{
				"serverId": s.id, "cpu": cpu, "memBytes": mem, "memLimit": st.MemoryStats.Limit,
				"netRx": rx, "netTx": tx, "diskBytes": s.diskBytes.Load(),
			}, true)
		}
	})
}
__KV_EOF__

emit 'daemon/go.mod' <<'__KV_EOF__'
module kenverse/daemon

go 1.22
__KV_EOF__

emit 'daemon/internal/config/config.go' <<'__KV_EOF__'
// Paket config: memuat konfigurasi daemon dari file JSON.
package config

import (
	"encoding/json"
	"errors"
	"os"
	"strings"
)

// Config adalah isi /etc/kenverse/daemon.json. Token TIDAK boleh dicetak ke log.
type Config struct {
	PanelURL           string `json:"panelUrl"`
	Token              string `json:"token"`
	DataDir            string `json:"dataDir"`
	DockerSock         string `json:"dockerSock"`
	InsecureSkipVerify bool   `json:"insecureSkipVerify"`
	ContainerUID       int    `json:"containerUid"`
	ContainerGID       int    `json:"containerGid"`
	// Batas ekstraksi arsip per node (0 = default: 50000 file, 4 GiB).
	ExtractMaxFiles int   `json:"extractMaxFiles"`
	ExtractMaxBytes int64 `json:"extractMaxBytes"`
}

// Load membaca dan memvalidasi konfigurasi.
func Load(path string) (*Config, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var c Config
	if err := json.Unmarshal(b, &c); err != nil {
		return nil, err
	}
	if c.DataDir == "" {
		c.DataDir = "/var/lib/kenverse"
	}
	if c.DockerSock == "" {
		c.DockerSock = "/var/run/docker.sock"
	}
	if c.ContainerUID == 0 {
		c.ContainerUID = 1000
	}
	if c.ContainerGID == 0 {
		c.ContainerGID = 1000
	}
	if c.ExtractMaxFiles < 0 || c.ExtractMaxBytes < 0 {
		return nil, errors.New("extractMaxFiles dan extractMaxBytes tidak boleh negatif")
	}
	c.PanelURL = strings.TrimRight(strings.TrimSpace(c.PanelURL), "/")
	if !strings.HasPrefix(c.PanelURL, "https://") && !strings.HasPrefix(c.PanelURL, "http://") {
		return nil, errors.New("panelUrl harus diawali https:// (atau http:// untuk uji lokal)")
	}
	if !strings.Contains(c.Token, ".") || len(c.Token) < 20 {
		return nil, errors.New("token node tidak valid")
	}
	return &c, nil
}

// WSURL mengubah panelUrl menjadi alamat WebSocket node.
func (c *Config) WSURL() string {
	u := strings.Replace(c.PanelURL, "https://", "wss://", 1)
	u = strings.Replace(u, "http://", "ws://", 1)
	return u + "/ws/node"
}
__KV_EOF__

emit 'daemon/internal/docker/docker.go' <<'__KV_EOF__'
// Paket docker: klien Docker Engine API lewat unix socket (hanya stdlib).
package docker

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Client berbicara ke Docker Engine.
type Client struct {
	sock string
	hc   *http.Client
}

// APIError adalah error dari Docker Engine.
type APIError struct {
	Status  int
	Message string
}

func (e *APIError) Error() string { return fmt.Sprintf("docker %d: %s", e.Status, e.Message) }

// IsNotFound true bila error 404 dari Docker.
func IsNotFound(err error) bool {
	var ae *APIError
	return errors.As(err, &ae) && ae.Status == http.StatusNotFound
}

// New membuat klien untuk socket tertentu.
func New(sock string) *Client {
	tr := &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			var d net.Dialer
			return d.DialContext(ctx, "unix", sock)
		},
		MaxIdleConns:    4,
		IdleConnTimeout: 30 * time.Second,
	}
	return &Client{sock: sock, hc: &http.Client{Transport: tr}}
}

func (c *Client) request(ctx context.Context, method, path string, body any) (*http.Response, error) {
	var rd io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		rd = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, "http://docker"+path, rd)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	return c.hc.Do(req)
}

func (c *Client) call(ctx context.Context, method, path string, body any, out any) error {
	resp, err := c.request(ctx, method, path, body)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if resp.StatusCode >= 400 {
		var e struct {
			Message string `json:"message"`
		}
		_ = json.Unmarshal(data, &e)
		msg := e.Message
		if msg == "" {
			msg = strings.TrimSpace(string(data))
		}
		return &APIError{Status: resp.StatusCode, Message: msg}
	}
	if out != nil && len(data) > 0 {
		return json.Unmarshal(data, out)
	}
	return nil
}

// VersionInfo hasil GET /version.
type VersionInfo struct {
	Version    string `json:"Version"`
	APIVersion string `json:"ApiVersion"`
	OS         string `json:"Os"`
	Arch       string `json:"Arch"`
}

// Version mengambil versi Docker.
func (c *Client) Version(ctx context.Context) (*VersionInfo, error) {
	var v VersionInfo
	if err := c.call(ctx, "GET", "/version", nil, &v); err != nil {
		return nil, err
	}
	return &v, nil
}

// ImageExists memeriksa image lokal.
func (c *Client) ImageExists(ctx context.Context, image string) (bool, error) {
	err := c.call(ctx, "GET", "/images/"+image+"/json", nil, nil)
	if err == nil {
		return true, nil
	}
	if IsNotFound(err) {
		return false, nil
	}
	return false, err
}

// PullImage menarik image; progress dilaporkan lewat callback (boleh nil).
func (c *Client) PullImage(ctx context.Context, image string, progress func(string)) error {
	resp, err := c.request(ctx, "POST", "/images/create?fromImage="+url.QueryEscape(image), nil)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return &APIError{Status: resp.StatusCode, Message: strings.TrimSpace(string(b))}
	}
	dec := json.NewDecoder(resp.Body)
	last := ""
	for {
		var m struct {
			Status string `json:"status"`
			Error  string `json:"error"`
		}
		if err := dec.Decode(&m); err != nil {
			if err == io.EOF {
				return nil
			}
			return err
		}
		if m.Error != "" {
			return errors.New(m.Error)
		}
		if progress != nil && m.Status != "" && m.Status != last && !strings.HasPrefix(m.Status, "Downloading") && !strings.HasPrefix(m.Status, "Extracting") {
			last = m.Status
			progress(m.Status)
		}
	}
}

// NetworkEnsure membuat network bridge bila belum ada.
func (c *Client) NetworkEnsure(ctx context.Context, name string, labels map[string]string) error {
	err := c.call(ctx, "GET", "/networks/"+name, nil, nil)
	if err == nil {
		return nil
	}
	if !IsNotFound(err) {
		return err
	}
	body := map[string]any{"Name": name, "Driver": "bridge", "Labels": labels}
	return c.call(ctx, "POST", "/networks/create", body, nil)
}

// NetworkRemove menghapus network (abaikan bila tidak ada).
func (c *Client) NetworkRemove(ctx context.Context, name string) error {
	err := c.call(ctx, "DELETE", "/networks/"+name, nil, nil)
	if err != nil && !IsNotFound(err) {
		return err
	}
	return nil
}

// Create membuat container dan mengembalikan ID.
func (c *Client) Create(ctx context.Context, name string, spec any) (string, error) {
	var out struct {
		ID string `json:"Id"`
	}
	if err := c.call(ctx, "POST", "/containers/create?name="+url.QueryEscape(name), spec, &out); err != nil {
		return "", err
	}
	return out.ID, nil
}

// Start menjalankan container.
func (c *Client) Start(ctx context.Context, id string) error {
	return c.call(ctx, "POST", "/containers/"+id+"/start", nil, nil)
}

// Kill mengirim sinyal ke container.
func (c *Client) Kill(ctx context.Context, id, signal string) error {
	return c.call(ctx, "POST", "/containers/"+id+"/kill?signal="+url.QueryEscape(signal), nil, nil)
}

// Remove menghapus container (paksa) beserta volume anonimnya.
func (c *Client) Remove(ctx context.Context, id string) error {
	err := c.call(ctx, "DELETE", "/containers/"+id+"?force=1&v=1", nil, nil)
	if err != nil && !IsNotFound(err) {
		return err
	}
	return nil
}

// InspectInfo ringkasan state container.
type InspectInfo struct {
	ID    string `json:"Id"`
	State struct {
		Running   bool   `json:"Running"`
		Status    string `json:"Status"`
		ExitCode  int    `json:"ExitCode"`
		OOMKilled bool   `json:"OOMKilled"`
	} `json:"State"`
}

// Inspect membaca state container.
func (c *Client) Inspect(ctx context.Context, id string) (*InspectInfo, error) {
	var v InspectInfo
	if err := c.call(ctx, "GET", "/containers/"+id+"/json", nil, &v); err != nil {
		return nil, err
	}
	return &v, nil
}

// ListItem satu entri daftar container.
type ListItem struct {
	ID     string            `json:"Id"`
	Names  []string          `json:"Names"`
	State  string            `json:"State"`
	Labels map[string]string `json:"Labels"`
}

// ListManaged mendaftar container berlabel kenverse.managed=1.
func (c *Client) ListManaged(ctx context.Context) ([]ListItem, error) {
	f := url.QueryEscape(`{"label":["kenverse.managed=1"]}`)
	var out []ListItem
	if err := c.call(ctx, "GET", "/containers/json?all=1&filters="+f, nil, &out); err != nil {
		return nil, err
	}
	return out, nil
}

// Wait menunggu container berhenti dan mengembalikan exit code.
func (c *Client) Wait(ctx context.Context, id string) (int, error) {
	var out struct {
		StatusCode int `json:"StatusCode"`
	}
	if err := c.call(ctx, "POST", "/containers/"+id+"/wait?condition=not-running", nil, &out); err != nil {
		return -1, err
	}
	return out.StatusCode, nil
}

// Logs mengambil N baris terakhir (container TTY -> output mentah).
func (c *Client) Logs(ctx context.Context, id string, tail int) ([]byte, error) {
	resp, err := c.request(ctx, "GET", fmt.Sprintf("/containers/%s/logs?stdout=1&stderr=1&tail=%d", id, tail), nil)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		return nil, &APIError{Status: resp.StatusCode, Message: "logs gagal"}
	}
	return io.ReadAll(io.LimitReader(resp.Body, 1<<20))
}

// Attach membuka stream dua arah ke container (TTY: aliran mentah tanpa header mux).
func (c *Client) Attach(ctx context.Context, id string, stdin bool) (net.Conn, *bufio.Reader, error) {
	var d net.Dialer
	conn, err := d.DialContext(ctx, "unix", c.sock)
	if err != nil {
		return nil, nil, err
	}
	in := 0
	if stdin {
		in = 1
	}
	req := fmt.Sprintf("POST /containers/%s/attach?stream=1&stdin=%d&stdout=1&stderr=1 HTTP/1.1\r\nHost: docker\r\nUpgrade: tcp\r\nConnection: Upgrade\r\nContent-Length: 0\r\n\r\n", id, in)
	if _, err := conn.Write([]byte(req)); err != nil {
		conn.Close()
		return nil, nil, err
	}
	br := bufio.NewReader(conn)
	resp, err := http.ReadResponse(br, &http.Request{Method: "POST"})
	if err != nil {
		conn.Close()
		return nil, nil, err
	}
	if resp.StatusCode != http.StatusSwitchingProtocols && resp.StatusCode != http.StatusOK {
		conn.Close()
		return nil, nil, &APIError{Status: resp.StatusCode, Message: "attach ditolak"}
	}
	return conn, br, nil
}

// Stats potongan JSON statistik container yang dipakai.
type Stats struct {
	CPUStats    CPUStats `json:"cpu_stats"`
	PreCPUStats CPUStats `json:"precpu_stats"`
	MemoryStats struct {
		Usage uint64 `json:"usage"`
		Limit uint64 `json:"limit"`
		Stats struct {
			Cache        uint64 `json:"cache"`
			InactiveFile uint64 `json:"inactive_file"`
		} `json:"stats"`
	} `json:"memory_stats"`
	Networks map[string]struct {
		RxBytes uint64 `json:"rx_bytes"`
		TxBytes uint64 `json:"tx_bytes"`
	} `json:"networks"`
}

// CPUStats bagian cpu_stats.
type CPUStats struct {
	CPUUsage struct {
		TotalUsage uint64 `json:"total_usage"`
	} `json:"cpu_usage"`
	SystemUsage uint64 `json:"system_cpu_usage"`
	OnlineCPUs  uint32 `json:"online_cpus"`
}

// StreamStats membaca stream statistik sampai ctx dibatalkan atau container berhenti.
func (c *Client) StreamStats(ctx context.Context, id string, fn func(*Stats)) error {
	resp, err := c.request(ctx, "GET", "/containers/"+id+"/stats?stream=true", nil)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		return &APIError{Status: resp.StatusCode, Message: "stats gagal"}
	}
	dec := json.NewDecoder(resp.Body)
	for {
		var s Stats
		if err := dec.Decode(&s); err != nil {
			if err == io.EOF {
				return nil
			}
			return err
		}
		fn(&s)
	}
}
__KV_EOF__

emit 'daemon/internal/files/archive.go' <<'__KV_EOF__'
// Paket files: arsip tar.gz dan pembacaan mentah (pratinjau gambar).
package files

import (
	"archive/tar"
	"compress/gzip"
	"errors"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"syscall"
)

// ReadRaw membaca isi file apa adanya (untuk pratinjau biner). max = batas byte.
func (f *FS) ReadRaw(rel string, max int64) ([]byte, error) {
	real, err := f.Resolve(rel)
	if err != nil {
		return nil, err
	}
	st, err := os.Stat(real)
	if err != nil {
		return nil, err
	}
	if st.IsDir() {
		return nil, ErrIsDir
	}
	if st.Size() > max {
		return nil, ErrTooLarge
	}
	return os.ReadFile(real)
}

// Archive membuat arsip tar.gz dari beberapa item (file/folder) ke dest di dalam Root.
// Symlink diarsipkan sebagai tautan (target tidak diikuti), sehingga tidak bisa dipakai membaca luar root.
func (f *FS) Archive(rels []string, dest string) error {
	if len(rels) == 0 || len(rels) > 500 {
		return errors.New("pilih 1 sampai 500 item untuk diarsipkan")
	}
	if f.Denied(dest) {
		return ErrDenied
	}
	destReal, err := f.Resolve(dest)
	if err != nil {
		return err
	}
	if _, err := os.Lstat(destReal); err == nil {
		return ErrExists
	}

	type item struct{ real, parent string }
	items := make([]item, 0, len(rels))
	var total int64
	for _, rel := range rels {
		if f.Denied(rel) {
			return ErrDenied
		}
		p, err := Clean(rel)
		if err != nil || p == "/" {
			return ErrDenied
		}
		// Induk diselesaikan (harus tetap di root); item terakhir TIDAK diikuti bila symlink,
		// jadi symlink diarsipkan sebagai tautan dengan namanya sendiri.
		parentReal, err := f.Resolve(path.Dir(p))
		if err != nil {
			return err
		}
		real := filepath.Join(parentReal, path.Base(p))
		if _, err := os.Lstat(real); err != nil {
			return err
		}
		total += DirSize(real)
		items = append(items, item{real: real, parent: parentReal})
	}
	if err := f.checkQuota(total); err != nil {
		return err
	}

	tmp := destReal + ".kvpart"
	fh, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC|syscall.O_NOFOLLOW, 0o644)
	if err != nil {
		return err
	}
	done := false
	defer func() {
		_ = fh.Close()
		if !done {
			_ = os.Remove(tmp)
		}
	}()

	gz := gzip.NewWriter(fh)
	tw := tar.NewWriter(gz)
	for _, it := range items {
		werr := filepath.WalkDir(it.real, func(p string, _ fs.DirEntry, werr error) error {
			if werr != nil {
				return werr
			}
			if p == destReal || p == tmp {
				return nil
			}
			info, err := os.Lstat(p)
			if err != nil {
				return err
			}
			var link string
			if info.Mode()&os.ModeSymlink != 0 {
				link, err = os.Readlink(p)
				if err != nil {
					return err
				}
			}
			hdr, err := tar.FileInfoHeader(info, link)
			if err != nil {
				return err
			}
			rel, err := filepath.Rel(it.parent, p)
			if err != nil {
				return err
			}
			hdr.Name = filepath.ToSlash(rel)
			if info.IsDir() {
				hdr.Name += "/"
			}
			if err := tw.WriteHeader(hdr); err != nil {
				return err
			}
			if info.Mode().IsRegular() {
				src, err := os.Open(p)
				if err != nil {
					return err
				}
				_, err = io.Copy(tw, src)
				_ = src.Close()
				return err
			}
			return nil
		})
		if werr != nil {
			return werr
		}
	}
	if err := tw.Close(); err != nil {
		return err
	}
	if err := gz.Close(); err != nil {
		return err
	}
	if err := fh.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmp, destReal); err != nil {
		return err
	}
	done = true
	f.chown(destReal)
	return nil
}
__KV_EOF__

emit 'daemon/internal/files/files.go' <<'__KV_EOF__'
// Paket files: operasi file aman yang dikunci ke satu direktori server.
package files

import (
	"errors"
	"io"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
)

// Error yang dapat dikenali pemanggil.
var (
	ErrEscape   = errors.New("path keluar dari direktori server")
	ErrDenied   = errors.New("path ini dilindungi dan tidak boleh diubah")
	ErrDiskFull = errors.New("kuota disk server terlampaui")
	ErrTooLarge = errors.New("ukuran melebihi batas")
	ErrIsDir    = errors.New("path adalah direktori")
	ErrExists   = errors.New("sudah ada")
)

// FS mengelola satu direktori server.
type FS struct {
	Root     string
	Denylist []string
	UID, GID int
	// DiskUsed mengembalikan pemakaian disk saat ini (byte). Boleh nil.
	DiskUsed func() int64
	// DiskLimit batas lunak (byte); 0 = tanpa batas.
	DiskLimit int64
	// Batas ekstraksi (dari daemon.json); 0 = pakai default.
	ExtractMaxFiles int
	ExtractMaxBytes int64
}

// Entry satu baris daftar direktori.
type Entry struct {
	Name    string `json:"name"`
	IsDir   bool   `json:"isDir"`
	Size    int64  `json:"size"`
	MTime   int64  `json:"mtime"`
	Mode    string `json:"mode"`
	Symlink bool   `json:"symlink"`
}

func within(root, p string) bool {
	return p == root || strings.HasPrefix(p, root+string(os.PathSeparator))
}

// Clean menormalkan path relatif pengguna menjadi bentuk "/a/b" (tanpa "..").
func Clean(rel string) (string, error) {
	if strings.ContainsRune(rel, 0) {
		return "", ErrEscape
	}
	rel = strings.ReplaceAll(rel, "\\", "/")
	return path.Clean("/" + rel), nil
}

// Resolve mengubah path relatif menjadi path absolut nyata (symlink sudah diselesaikan)
// dan menolak bila hasilnya berada di luar Root. Bagian yang belum ada ditambahkan apa adanya.
func (f *FS) Resolve(rel string) (string, error) {
	p, err := Clean(rel)
	if err != nil {
		return "", err
	}
	rootReal, err := filepath.EvalSymlinks(f.Root)
	if err != nil {
		return "", err
	}
	abs := filepath.Join(rootReal, filepath.FromSlash(p))
	cur := abs
	var rest []string
	for {
		if _, err := os.Lstat(cur); err == nil {
			break
		}
		parent := filepath.Dir(cur)
		if parent == cur {
			break
		}
		rest = append([]string{filepath.Base(cur)}, rest...)
		cur = parent
	}
	real, err := filepath.EvalSymlinks(cur)
	if err != nil {
		return "", err
	}
	if !within(rootReal, real) {
		return "", ErrEscape
	}
	for _, r := range rest {
		real = filepath.Join(real, r)
	}
	return real, nil
}

// Denied memeriksa apakah path (relatif) cocok dengan pola denylist.
func (f *FS) Denied(rel string) bool {
	p, err := Clean(rel)
	if err != nil {
		return true
	}
	parts := strings.Split(strings.TrimPrefix(p, "/"), "/")
	for i := 1; i <= len(parts); i++ {
		sub := strings.Join(parts[:i], "/")
		for _, pat := range f.Denylist {
			if ok, _ := path.Match(strings.TrimPrefix(pat, "/"), sub); ok {
				return true
			}
			if ok, _ := path.Match(strings.TrimPrefix(pat, "/"), parts[i-1]); ok && !strings.Contains(pat, "/") {
				return true
			}
		}
	}
	return false
}

func (f *FS) chown(p string) {
	if f.UID != 0 || f.GID != 0 {
		_ = os.Lchown(p, f.UID, f.GID)
	}
}

func (f *FS) checkQuota(add int64) error {
	if f.DiskLimit > 0 && f.DiskUsed != nil && f.DiskUsed()+add > f.DiskLimit {
		return ErrDiskFull
	}
	return nil
}

// List mendaftar isi direktori (direktori lebih dulu, urut nama).
func (f *FS) List(rel string) ([]Entry, error) {
	real, err := f.Resolve(rel)
	if err != nil {
		return nil, err
	}
	st, err := os.Stat(real)
	if err != nil {
		return nil, err
	}
	if !st.IsDir() {
		return nil, errors.New("bukan direktori")
	}
	des, err := os.ReadDir(real)
	if err != nil {
		return nil, err
	}
	out := make([]Entry, 0, len(des))
	for _, de := range des {
		info, err := de.Info()
		if err != nil {
			continue
		}
		e := Entry{Name: de.Name(), IsDir: info.IsDir(), Size: info.Size(), MTime: info.ModTime().Unix(), Mode: info.Mode().Perm().String()}
		if info.Mode()&os.ModeSymlink != 0 {
			e.Symlink = true
			// symlink yang menunjuk keluar root ditandai tetapi tidak diikuti
			if tgt, err := filepath.EvalSymlinks(filepath.Join(real, de.Name())); err == nil {
				if ti, err := os.Stat(tgt); err == nil {
					e.IsDir = ti.IsDir()
				}
			}
		}
		out = append(out, e)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].IsDir != out[j].IsDir {
			return out[i].IsDir
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out, nil
}

// Read membaca file (maksimal max byte). binary=true bila tampak biner.
func (f *FS) Read(rel string, max int64) (data []byte, binary bool, err error) {
	real, err := f.Resolve(rel)
	if err != nil {
		return nil, false, err
	}
	st, err := os.Stat(real)
	if err != nil {
		return nil, false, err
	}
	if st.IsDir() {
		return nil, false, ErrIsDir
	}
	if st.Size() > max {
		return nil, false, ErrTooLarge
	}
	fh, err := os.Open(real)
	if err != nil {
		return nil, false, err
	}
	defer fh.Close()
	b, err := io.ReadAll(io.LimitReader(fh, max+1))
	if err != nil {
		return nil, false, err
	}
	head := b
	if len(head) > 8000 {
		head = head[:8000]
	}
	for _, c := range head {
		if c == 0 {
			return nil, true, nil
		}
	}
	return b, false, nil
}

// Write menulis/menimpa file. Komponen terakhir tidak boleh symlink (O_NOFOLLOW).
func (f *FS) Write(rel string, data []byte) error {
	if f.Denied(rel) {
		return ErrDenied
	}
	real, err := f.Resolve(rel)
	if err != nil {
		return err
	}
	if st, err := os.Lstat(real); err == nil {
		if st.IsDir() {
			return ErrIsDir
		}
		if err := f.checkQuota(int64(len(data)) - st.Size()); err != nil {
			return err
		}
	} else if err := f.checkQuota(int64(len(data))); err != nil {
		return err
	}
	fh, err := os.OpenFile(real, os.O_WRONLY|os.O_CREATE|os.O_TRUNC|syscall.O_NOFOLLOW, 0o644)
	if err != nil {
		return err
	}
	defer fh.Close()
	if _, err := fh.Write(data); err != nil {
		return err
	}
	f.chown(real)
	return nil
}

// Mkdir membuat direktori (beserta induk).
func (f *FS) Mkdir(rel string) error {
	if f.Denied(rel) {
		return ErrDenied
	}
	real, err := f.Resolve(rel)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(real, 0o755); err != nil {
		return err
	}
	f.chown(real)
	return nil
}

// Delete menghapus file/direktori. Symlink dihapus tanpa diikuti. Root tidak boleh dihapus.
func (f *FS) Delete(rel string) error {
	p, err := Clean(rel)
	if err != nil {
		return err
	}
	if p == "/" {
		return ErrDenied
	}
	if f.Denied(rel) {
		return ErrDenied
	}
	real, err := f.Resolve(path.Dir(p))
	if err != nil {
		return err
	}
	target := filepath.Join(real, path.Base(p))
	st, err := os.Lstat(target)
	if err != nil {
		return err
	}
	if st.Mode()&os.ModeSymlink != 0 {
		return os.Remove(target)
	}
	return os.RemoveAll(target)
}

// Rename memindahkan file/direktori di dalam Root; tidak menimpa yang sudah ada.
func (f *FS) Rename(from, to string) error {
	if f.Denied(from) || f.Denied(to) {
		return ErrDenied
	}
	pf, err := Clean(from)
	if err != nil {
		return err
	}
	if pf == "/" {
		return ErrDenied
	}
	a, err := f.Resolve(path.Dir(pf))
	if err != nil {
		return err
	}
	src := filepath.Join(a, path.Base(pf))
	dst, err := f.Resolve(to)
	if err != nil {
		return err
	}
	if _, err := os.Lstat(dst); err == nil {
		return ErrExists
	}
	return os.Rename(src, dst)
}

// WriteChunk menerima potongan unggahan. Data ditulis ke berkas sementara lalu
// dipindah saat last=true. limit = batas total byte unggahan (0 = tanpa batas).
func (f *FS) WriteChunk(rel string, offset int64, data []byte, last bool, limit int64) error {
	if f.Denied(rel) {
		return ErrDenied
	}
	if limit > 0 && offset+int64(len(data)) > limit {
		return ErrTooLarge
	}
	real, err := f.Resolve(rel)
	if err != nil {
		return err
	}
	if st, err := os.Lstat(real); err == nil && st.IsDir() {
		return ErrIsDir
	}
	if err := f.checkQuota(int64(len(data))); err != nil {
		return err
	}
	part := filepath.Join(filepath.Dir(real), "."+filepath.Base(real)+".kvpart")
	flags := os.O_WRONLY | os.O_CREATE | syscall.O_NOFOLLOW
	if offset == 0 {
		flags |= os.O_TRUNC
	}
	fh, err := os.OpenFile(part, flags, 0o644)
	if err != nil {
		return err
	}
	st, err := fh.Stat()
	if err != nil {
		fh.Close()
		return err
	}
	if st.Size() != offset {
		fh.Close()
		return errors.New("offset unggahan tidak sesuai")
	}
	if _, err := fh.WriteAt(data, offset); err != nil {
		fh.Close()
		return err
	}
	if err := fh.Close(); err != nil {
		return err
	}
	f.chown(part)
	if last {
		return os.Rename(part, real)
	}
	return nil
}

// DirSize menghitung total byte file di bawah dir (symlink tidak diikuti).
func DirSize(dir string) int64 {
	var total int64
	_ = filepath.Walk(dir, func(_ string, info os.FileInfo, err error) error {
		if err != nil {
			return nil
		}
		if info.Mode().IsRegular() {
			total += info.Size()
		}
		return nil
	})
	return total
}

// ChownTree mengubah kepemilikan seluruh isi dir (tanpa mengikuti symlink).
func ChownTree(dir string, uid, gid int) {
	_ = filepath.Walk(dir, func(p string, _ os.FileInfo, err error) error {
		if err == nil {
			_ = os.Lchown(p, uid, gid)
		}
		return nil
	})
}
__KV_EOF__

emit 'daemon/internal/files/archive_test.go' <<'__KV_EOF__'
package files

import (
	"archive/tar"
	"compress/gzip"
	"io"
	"os"
	"path/filepath"
	"testing"
)

// Arsip berisi folder, file, dan symlink (disimpan sebagai tautan, tidak diikuti).
func TestArchiveIsiDanSymlink(t *testing.T) {
	f, base := newFS(t)
	root := f.Root
	if err := os.MkdirAll(filepath.Join(root, "a"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "a", "b.txt"), []byte("halo"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "c.txt"), []byte("c"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(base, "luar.txt"), filepath.Join(root, "link")); err != nil {
		t.Fatal(err)
	}
	if err := f.Archive([]string{"a", "c.txt", "link"}, "pack.tar.gz"); err != nil {
		t.Fatalf("archive gagal: %v", err)
	}
	fh, err := os.Open(filepath.Join(root, "pack.tar.gz"))
	if err != nil {
		t.Fatal(err)
	}
	defer fh.Close()
	gz, err := gzip.NewReader(fh)
	if err != nil {
		t.Fatal(err)
	}
	tr := tar.NewReader(gz)
	seen := map[string]byte{}
	var isiB string
	for {
		h, err := tr.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			t.Fatal(err)
		}
		seen[h.Name] = h.Typeflag
		if h.Name == "a/b.txt" {
			b, _ := io.ReadAll(tr)
			isiB = string(b)
		}
		if h.Name == "link" && h.Linkname != filepath.Join(base, "luar.txt") {
			t.Fatalf("symlink tidak disimpan sebagai tautan: %q", h.Linkname)
		}
	}
	for _, want := range []string{"a/", "a/b.txt", "c.txt", "link"} {
		if _, ok := seen[want]; !ok {
			t.Fatalf("entri %q tidak ada di arsip: %v", want, seen)
		}
	}
	if seen["link"] != tar.TypeSymlink {
		t.Fatalf("link bukan symlink di arsip")
	}
	if isiB != "halo" {
		t.Fatalf("isi a/b.txt salah: %q", isiB)
	}
}

func TestArchiveTolakTraversalDanTimpa(t *testing.T) {
	f, _ := newFS(t)
	if err := os.WriteFile(filepath.Join(f.Root, "x.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := f.Archive([]string{"../../etc"}, "p.tar.gz"); err == nil {
		t.Fatal("path traversal seharusnya ditolak")
	}
	if err := f.Archive(nil, "p.tar.gz"); err == nil {
		t.Fatal("daftar kosong seharusnya ditolak")
	}
	if err := f.Archive([]string{"x.txt"}, "p.tar.gz"); err != nil {
		t.Fatalf("archive awal gagal: %v", err)
	}
	if err := f.Archive([]string{"x.txt"}, "p.tar.gz"); err == nil {
		t.Fatal("tujuan yang sudah ada seharusnya ditolak (tidak menimpa)")
	}
	if _, err := os.Stat(filepath.Join(f.Root, "p.tar.gz.kvpart")); err == nil {
		t.Fatal("file sementara .kvpart tertinggal")
	}
}
__KV_EOF__

emit 'daemon/internal/files/files_test.go' <<'__KV_EOF__'
package files

import (
	"os"
	"path/filepath"
	"testing"
)

func newFS(t *testing.T) (*FS, string) {
	t.Helper()
	base := t.TempDir()
	root := filepath.Join(base, "srv")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	return &FS{Root: root, Denylist: []string{"*.secret", "locked"}}, base
}

func TestTraversalDitolak(t *testing.T) {
	f, base := newFS(t)
	if err := os.WriteFile(filepath.Join(base, "luar.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	// ".." dinormalkan ke root, tidak pernah keluar
	got, err := f.Resolve("../../luar.txt")
	if err != nil {
		t.Fatal(err)
	}
	if !within(f.Root, got) {
		t.Fatalf("path keluar root: %s", got)
	}
	if _, _, err := f.Read("../luar.txt", 100); err == nil {
		t.Fatal("seharusnya gagal membaca file di luar root")
	}
}

func TestSymlinkKeluarDitolak(t *testing.T) {
	f, base := newFS(t)
	if err := os.WriteFile(filepath.Join(base, "rahasia.txt"), []byte("rahasia"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(base, filepath.Join(f.Root, "tautan")); err != nil {
		t.Fatal(err)
	}
	if _, _, err := f.Read("/tautan/rahasia.txt", 100); err != ErrEscape {
		t.Fatalf("Read via symlink: err=%v, want ErrEscape", err)
	}
	if err := f.Write("/tautan/baru.txt", []byte("x")); err != ErrEscape {
		t.Fatalf("Write via symlink: err=%v, want ErrEscape", err)
	}
	if _, err := f.List("/tautan"); err != ErrEscape {
		t.Fatalf("List via symlink: err=%v, want ErrEscape", err)
	}
}

func TestTulisBacaHapus(t *testing.T) {
	f, _ := newFS(t)
	if err := f.Write("/a/../b.txt", []byte("halo")); err != nil {
		t.Fatal(err)
	}
	b, bin, err := f.Read("/b.txt", 100)
	if err != nil || bin || string(b) != "halo" {
		t.Fatalf("baca: %v %v %q", err, bin, b)
	}
	if err := f.Delete("/"); err != ErrDenied {
		t.Fatalf("hapus root harus ditolak: %v", err)
	}
	if err := f.Delete("/b.txt"); err != nil {
		t.Fatal(err)
	}
}

func TestDenylistDanKuota(t *testing.T) {
	f, _ := newFS(t)
	if err := f.Write("/kunci.secret", []byte("x")); err != ErrDenied {
		t.Fatalf("denylist: %v", err)
	}
	f.DiskLimit = 10
	f.DiskUsed = func() int64 { return 8 }
	if err := f.Write("/besar.txt", []byte("1234567890")); err != ErrDiskFull {
		t.Fatalf("kuota: %v", err)
	}
}

func TestUnggahChunk(t *testing.T) {
	f, _ := newFS(t)
	if err := f.WriteChunk("/u.bin", 0, []byte("abc"), false, 100); err != nil {
		t.Fatal(err)
	}
	if err := f.WriteChunk("/u.bin", 3, []byte("def"), true, 100); err != nil {
		t.Fatal(err)
	}
	b, _, err := f.Read("/u.bin", 100)
	if err != nil || string(b) != "abcdef" {
		t.Fatalf("hasil unggah: %v %q", err, b)
	}
	if err := f.WriteChunk("/x.bin", 0, make([]byte, 200), true, 100); err != ErrTooLarge {
		t.Fatalf("batas unggah: %v", err)
	}
}
__KV_EOF__

emit 'daemon/internal/ws/ws.go' <<'__KV_EOF__'
// Paket ws: klien WebSocket minimal (RFC 6455) tanpa dependensi eksternal.
package ws

import (
	"bufio"
	"crypto/rand"
	"crypto/sha1"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

const guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

// Opcode frame.
const (
	OpText   = 1
	OpBinary = 2
	OpClose  = 8
	OpPing   = 9
	OpPong   = 10
)

// Conn adalah satu koneksi WebSocket.
type Conn struct {
	c      net.Conn
	br     *bufio.Reader
	wmu    sync.Mutex
	client bool
	maxMsg int64
	idle   time.Duration
}

// AcceptKey menghitung nilai Sec-WebSocket-Accept.
func AcceptKey(key string) string {
	h := sha1.Sum([]byte(key + guid))
	return base64.StdEncoding.EncodeToString(h[:])
}

// NewConn membungkus koneksi yang handshake-nya sudah selesai.
func NewConn(nc net.Conn, br *bufio.Reader, client bool) *Conn {
	return &Conn{c: nc, br: br, client: client, maxMsg: 16 << 20}
}

// SetIdleTimeout membatasi lama menunggu data (setiap frame, termasuk pong, mereset).
func (c *Conn) SetIdleTimeout(d time.Duration) { c.idle = d }

// HandshakeError dikembalikan bila server menolak upgrade (mis. 401).
type HandshakeError struct{ Status int }

func (e *HandshakeError) Error() string {
	return fmt.Sprintf("ws: handshake ditolak (HTTP %d)", e.Status)
}

// Dial membuka koneksi keluar. Header tambahan tidak boleh mengandung CR/LF.
func Dial(rawURL string, header http.Header, timeout time.Duration, insecure bool) (*Conn, error) {
	u, err := url.Parse(rawURL)
	if err != nil {
		return nil, err
	}
	secure := u.Scheme == "wss"
	if !secure && u.Scheme != "ws" {
		return nil, errors.New("ws: skema harus ws/wss")
	}
	host := u.Host
	if u.Port() == "" {
		if secure {
			host = net.JoinHostPort(u.Hostname(), "443")
		} else {
			host = net.JoinHostPort(u.Hostname(), "80")
		}
	}
	d := net.Dialer{Timeout: timeout}
	var nc net.Conn
	if secure {
		nc, err = tls.DialWithDialer(&d, "tcp", host, &tls.Config{ServerName: u.Hostname(), InsecureSkipVerify: insecure})
	} else {
		nc, err = d.Dial("tcp", host)
	}
	if err != nil {
		return nil, err
	}

	var kb [16]byte
	if _, err := rand.Read(kb[:]); err != nil {
		nc.Close()
		return nil, err
	}
	key := base64.StdEncoding.EncodeToString(kb[:])
	var sb strings.Builder
	fmt.Fprintf(&sb, "GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n", u.RequestURI(), u.Host, key)
	for k, vs := range header {
		for _, v := range vs {
			if strings.ContainsAny(k+v, "\r\n") {
				nc.Close()
				return nil, errors.New("ws: header tidak valid")
			}
			fmt.Fprintf(&sb, "%s: %s\r\n", k, v)
		}
	}
	sb.WriteString("\r\n")

	_ = nc.SetDeadline(time.Now().Add(timeout))
	if _, err := nc.Write([]byte(sb.String())); err != nil {
		nc.Close()
		return nil, err
	}
	br := bufio.NewReader(nc)
	resp, err := http.ReadResponse(br, &http.Request{Method: "GET"})
	if err != nil {
		nc.Close()
		return nil, err
	}
	if resp.StatusCode != http.StatusSwitchingProtocols {
		nc.Close()
		return nil, &HandshakeError{Status: resp.StatusCode}
	}
	if resp.Header.Get("Sec-WebSocket-Accept") != AcceptKey(key) {
		nc.Close()
		return nil, errors.New("ws: Sec-WebSocket-Accept tidak cocok")
	}
	_ = nc.SetDeadline(time.Time{})
	return NewConn(nc, br, true), nil
}

func (c *Conn) readFrame() (fin bool, opcode int, payload []byte, err error) {
	if c.idle > 0 {
		_ = c.c.SetReadDeadline(time.Now().Add(c.idle))
	}
	var h [2]byte
	if _, err = io.ReadFull(c.br, h[:]); err != nil {
		return
	}
	fin = h[0]&0x80 != 0
	if h[0]&0x70 != 0 {
		err = errors.New("ws: bit RSV tidak didukung")
		return
	}
	opcode = int(h[0] & 0x0f)
	masked := h[1]&0x80 != 0
	n := int64(h[1] & 0x7f)
	if n == 126 {
		var b [2]byte
		if _, err = io.ReadFull(c.br, b[:]); err != nil {
			return
		}
		n = int64(binary.BigEndian.Uint16(b[:]))
	} else if n == 127 {
		var b [8]byte
		if _, err = io.ReadFull(c.br, b[:]); err != nil {
			return
		}
		u := binary.BigEndian.Uint64(b[:])
		if u > 1<<40 {
			err = errors.New("ws: frame terlalu besar")
			return
		}
		n = int64(u)
	}
	if n > c.maxMsg {
		err = errors.New("ws: frame melebihi batas")
		return
	}
	if opcode >= 8 && (n > 125 || !fin) {
		err = errors.New("ws: frame kontrol tidak valid")
		return
	}
	var mask [4]byte
	if masked {
		if _, err = io.ReadFull(c.br, mask[:]); err != nil {
			return
		}
	}
	payload = make([]byte, n)
	if _, err = io.ReadFull(c.br, payload); err != nil {
		return
	}
	if masked {
		for i := range payload {
			payload[i] ^= mask[i%4]
		}
	}
	return
}

// ReadMessage membaca satu pesan utuh (teks/biner). Ping dijawab otomatis.
func (c *Conn) ReadMessage() (int, []byte, error) {
	var msg []byte
	msgOp := 0
	for {
		fin, opcode, payload, err := c.readFrame()
		if err != nil {
			return 0, nil, err
		}
		switch opcode {
		case OpPing:
			_ = c.writeFrame(true, OpPong, payload)
			continue
		case OpPong:
			continue
		case OpClose:
			_ = c.writeFrame(true, OpClose, payload)
			return 0, nil, io.EOF
		case OpText, OpBinary:
			msgOp = opcode
			msg = append(msg[:0], payload...)
		case 0:
			if msgOp == 0 {
				return 0, nil, errors.New("ws: continuation tanpa awal")
			}
			msg = append(msg, payload...)
		default:
			return 0, nil, errors.New("ws: opcode tidak dikenal")
		}
		if int64(len(msg)) > c.maxMsg {
			return 0, nil, errors.New("ws: pesan melebihi batas")
		}
		if fin {
			return msgOp, msg, nil
		}
	}
}

func (c *Conn) writeFrame(fin bool, opcode int, payload []byte) error {
	c.wmu.Lock()
	defer c.wmu.Unlock()
	b0 := byte(opcode)
	if fin {
		b0 |= 0x80
	}
	n := len(payload)
	var maskBit byte
	if c.client {
		maskBit = 0x80
	}
	buf := make([]byte, 0, n+14)
	buf = append(buf, b0)
	switch {
	case n < 126:
		buf = append(buf, maskBit|byte(n))
	case n <= 0xffff:
		buf = append(buf, maskBit|126, byte(n>>8), byte(n))
	default:
		buf = append(buf, maskBit|127)
		var b [8]byte
		binary.BigEndian.PutUint64(b[:], uint64(n))
		buf = append(buf, b[:]...)
	}
	if c.client {
		var mask [4]byte
		if _, err := rand.Read(mask[:]); err != nil {
			return err
		}
		buf = append(buf, mask[:]...)
		for i := 0; i < n; i++ {
			buf = append(buf, payload[i]^mask[i%4])
		}
	} else {
		buf = append(buf, payload...)
	}
	_ = c.c.SetWriteDeadline(time.Now().Add(20 * time.Second))
	_, err := c.c.Write(buf)
	return err
}

// WriteText mengirim satu pesan teks.
func (c *Conn) WriteText(b []byte) error { return c.writeFrame(true, OpText, b) }

// Ping mengirim frame ping.
func (c *Conn) Ping() error { return c.writeFrame(true, OpPing, nil) }

// Close menutup koneksi (kirim frame close, tanpa menunggu balasan).
func (c *Conn) Close() error {
	_ = c.writeFrame(true, OpClose, []byte{0x03, 0xe8})
	return c.c.Close()
}
__KV_EOF__

emit 'daemon/internal/ws/ws_test.go' <<'__KV_EOF__'
package ws

import (
	"bufio"
	"net"
	"testing"
	"time"
)

func TestAcceptKey(t *testing.T) {
	// Contoh resmi RFC 6455 bagian 1.3
	got := AcceptKey("dGhlIHNhbXBsZSBub25jZQ==")
	want := "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="
	if got != want {
		t.Fatalf("AcceptKey = %s, want %s", got, want)
	}
}

func TestRoundTrip(t *testing.T) {
	a, b := net.Pipe()
	defer a.Close()
	defer b.Close()
	cli := NewConn(a, bufio.NewReader(a), true)
	srv := NewConn(b, bufio.NewReader(b), false)
	srv.SetIdleTimeout(2 * time.Second)

	for _, size := range []int{0, 5, 125, 126, 70000} {
		msg := make([]byte, size)
		for i := range msg {
			msg[i] = byte('a' + i%26)
		}
		errc := make(chan error, 1)
		go func() { errc <- cli.WriteText(msg) }()
		op, data, err := srv.ReadMessage()
		if err != nil {
			t.Fatalf("size %d: %v", size, err)
		}
		if err := <-errc; err != nil {
			t.Fatal(err)
		}
		if op != OpText || string(data) != string(msg) {
			t.Fatalf("size %d: data tidak cocok", size)
		}
	}
}
__KV_EOF__

emit 'deploy/caddy/Caddyfile' <<'__KV_EOF__'
{
	email {$ACME_EMAIL}
}

{$DOMAIN} {
	encode zstd gzip

	header {
		Strict-Transport-Security "max-age=31536000; includeSubDomains"
		X-Content-Type-Options "nosniff"
		Referrer-Policy "strict-origin-when-cross-origin"
		-Server
	}

	# WebSocket daemon & browser -> gateway
	@ws path /ws/*
	reverse_proxy @ws gateway:4000

	# Sisanya -> Next.js
	reverse_proxy web:3000
}
__KV_EOF__

emit 'deploy/docker/Dockerfile' <<'__KV_EOF__'
# kenverse — satu Dockerfile, banyak target: daemon (artefak), migrate, web, gateway.
# Hemat disk: gateway dibundel jadi satu file; migrate hanya membawa prisma + hash-wasm.
FROM node:20-bookworm-slim AS base
RUN apt-get update && apt-get install -y --no-install-recommends openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app

# ───────── daemon Go (dibangun di Docker; host tidak perlu Go) ─────────
# Bila build/tes daemon gagal, panel tetap terbangun; penanda FAILED dibaca `kenverse doctor`.
FROM golang:1.22-alpine AS daemon
WORKDIR /src
COPY daemon/ ./
RUN mkdir -p /out && ( set -e; \
      export CGO_ENABLED=0; \
      go vet ./... ; \
      go test ./... ; \
      for a in amd64 arm64; do \
        GOOS=linux GOARCH=$a go build -trimpath -ldflags "-s -w" -o /out/kenverse-daemon-linux-$a ./cmd/kenverse-daemon ; \
      done ) > /out/build.log 2>&1 \
    || ( echo FAILED > /out/FAILED; echo '=== BUILD DAEMON GAGAL ==='; cat /out/build.log )

# ───────── migrate + alat (prisma db push, create-admin, seed) ─────────
FROM base AS migrate
COPY deploy/tools/package.json ./package.json
RUN npm install --omit=dev --no-audit --no-fund --loglevel=error && npm cache clean --force
COPY packages/db/prisma ./prisma
COPY apps/web/scripts ./scripts
RUN npx prisma generate --schema prisma/schema.prisma && chown -R node:node /app
USER node
CMD ["npx", "prisma", "db", "push", "--schema", "prisma/schema.prisma", "--skip-generate"]

# ───────── dependensi + build web & gateway ─────────
FROM base AS deps
COPY package.json package-lock.json* ./
COPY apps/web/package.json apps/web/
COPY apps/gateway/package.json apps/gateway/
COPY packages/db/package.json packages/db/
RUN npm install --no-audit --no-fund --loglevel=error

FROM deps AS build
COPY . .
ENV NEXT_TELEMETRY_DISABLED=1 NODE_OPTIONS=--max-old-space-size=2048
RUN npx prisma generate --schema packages/db/prisma/schema.prisma
RUN npm run build -w apps/web
RUN npm run build -w apps/gateway

# ───────── web ─────────
FROM base AS web
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 NODE_OPTIONS=--max-old-space-size=512 PORT=3000 HOSTNAME=0.0.0.0
COPY --from=build --chown=node:node /app/apps/web/.next/standalone ./
COPY --from=build --chown=node:node /app/apps/web/.next/static ./apps/web/.next/static
COPY --from=build --chown=node:node /app/apps/web/public ./apps/web/public
COPY --from=build --chown=node:node /app/node_modules/.prisma ./node_modules/.prisma
COPY --from=build --chown=node:node /app/node_modules/@prisma/client ./node_modules/@prisma/client
COPY --from=daemon --chown=node:node /out /app/daemon-bin
USER node
EXPOSE 3000
CMD ["node", "apps/web/server.js"]

# ───────── gateway (satu file hasil bundel) ─────────
FROM node:20-bookworm-slim AS gateway
ENV NODE_ENV=production
WORKDIR /app
COPY --from=build --chown=node:node /app/apps/gateway/dist/index.mjs ./index.mjs
USER node
EXPOSE 4000
CMD ["node", "index.mjs"]
__KV_EOF__

emit 'deploy/tools/package.json' <<'__KV_EOF__'
{
  "name": "kenverse-tools",
  "private": true,
  "version": "0.3.21",
  "type": "module",
  "dependencies": {
    "@prisma/client": "^5.22.0",
    "hash-wasm": "^4.11.0",
    "prisma": "^5.22.0"
  }
}
__KV_EOF__

emit 'docker-compose.yml' <<'__KV_EOF__'
# kenverse panel stack
# Pilih cara akses lewat COMPOSE_PROFILES di .env: "caddy", "tunnel", atau kosong.
name: kenverse

x-hardening: &hardening
  security_opt: ["no-new-privileges:true"]
  restart: unless-stopped

x-app-env: &app-env
  NODE_ENV: ${NODE_ENV:-production}
  APP_URL: ${APP_URL:?isi APP_URL}
  DATABASE_URL: postgresql://kenverse:${POSTGRES_PASSWORD:?isi POSTGRES_PASSWORD}@postgres:5432/kenverse
  REDIS_URL: redis://:${REDIS_PASSWORD:?isi REDIS_PASSWORD}@redis:6379
  AUTH_SECRET: ${AUTH_SECRET:?isi AUTH_SECRET}
  ENCRYPTION_KEY: ${ENCRYPTION_KEY:?isi ENCRYPTION_KEY}
  WS_JWT_SECRET: ${WS_JWT_SECRET:?isi WS_JWT_SECRET}
  ALLOW_REGISTRATION: ${ALLOW_REGISTRATION:-false}
  TRUST_PROXY_HOPS: ${TRUST_PROXY_HOPS:-1}

services:
  postgres:
    <<: *hardening
    image: postgres:16-alpine
    mem_limit: 512m
    # postgres tidak di-drop semua capability: entrypoint-nya butuh ganti user/chown
    environment:
      POSTGRES_USER: kenverse
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
      POSTGRES_DB: kenverse
    volumes:
      - pgdata:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U kenverse -d kenverse"]
      interval: 5s
      timeout: 3s
      start_period: 20s
      retries: 20
    networks: [internal]

  redis:
    <<: *hardening
    image: redis:7-alpine
    mem_limit: 128m
    command: ["redis-server", "--requirepass", "${REDIS_PASSWORD}", "--appendonly", "yes"]
    environment:
      REDISCLI_AUTH: ${REDIS_PASSWORD}
    volumes:
      - redisdata:/data
    healthcheck:
      # redis-cli ping tanpa auth tetap exit 0 (balasan NOAUTH), jadi cek kata PONG
      test: ["CMD-SHELL", "redis-cli ping | grep -q PONG"]
      interval: 5s
      timeout: 3s
      start_period: 20s
      retries: 20
    networks: [internal]

  # Jalan sekali: terapkan migrasi database lalu keluar
  migrate:
    build:
      context: .
      dockerfile: deploy/docker/Dockerfile
      target: migrate
    image: kenverse-migrate
    environment:
      DATABASE_URL: postgresql://kenverse:${POSTGRES_PASSWORD}@postgres:5432/kenverse
      CHECKPOINT_DISABLE: "1"
      PRISMA_HIDE_UPDATE_MESSAGE: "1"
    depends_on:
      postgres:
        condition: service_healthy
    restart: "no"
    networks: [internal]

  web:
    <<: *hardening
    build:
      context: .
      dockerfile: deploy/docker/Dockerfile
      target: web
    image: kenverse-web
    cap_drop: ["ALL"]
    mem_limit: 768m
    healthcheck:
      test: ["CMD", "node", "-e", "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 30s
    environment:
      <<: *app-env
      PORT: "3000"
      HOSTNAME: 0.0.0.0
    depends_on:
      migrate:
        condition: service_completed_successfully
      redis:
        condition: service_healthy
    ports:
      - "${WEB_BIND:-127.0.0.1}:${WEB_PORT:-3000}:3000"
    read_only: true
    tmpfs:
      - /tmp
      - /app/apps/web/.next/cache
    networks: [internal, edge]

  gateway:
    <<: *hardening
    build:
      context: .
      dockerfile: deploy/docker/Dockerfile
      target: gateway
    image: kenverse-gateway
    cap_drop: ["ALL"]
    mem_limit: 256m
    healthcheck:
      test: ["CMD", "node", "-e", "fetch('http://127.0.0.1:4000/healthz').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 10s
    environment:
      <<: *app-env
      PORT: "4000"
    depends_on:
      migrate:
        condition: service_completed_successfully
      redis:
        condition: service_healthy
    ports:
      - "${WEB_BIND:-127.0.0.1}:${GATEWAY_PORT:-4000}:4000"
    read_only: true
    tmpfs:
      - /tmp
    networks: [internal, edge]

  # ── Opsi 1: Caddy (HTTPS otomatis, butuh port 80/443) ──
  caddy:
    profiles: ["caddy"]
    image: caddy:2-alpine
    restart: unless-stopped
    environment:
      DOMAIN: ${DOMAIN:-}
      ACME_EMAIL: ${ACME_EMAIL:-}
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./deploy/caddy/Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    depends_on: [web, gateway]
    networks: [edge]

  # ── Opsi 2: Cloudflare Tunnel (tanpa port terbuka) ──
  # Public hostname di dashboard Cloudflare, urutan WAJIB:
  #   1) panel.contoh.com  path: ^/ws/   ->  http://gateway:4000
  #   2) panel.contoh.com  (semua lainnya) -> http://web:3000
  cloudflared:
    profiles: ["tunnel"]
    image: cloudflare/cloudflared:2024.12.2
    restart: unless-stopped
    command: ["tunnel", "--no-autoupdate", "run"]
    environment:
      TUNNEL_TOKEN: ${CF_TUNNEL_TOKEN:-}
    security_opt: ["no-new-privileges:true"]
    depends_on: [web, gateway]
    networks: [edge]

networks:
  # internal: tanpa akses keluar, hanya untuk db/redis
  internal:
    internal: true
  edge: {}

volumes:
  pgdata:
  redisdata:
  caddy_data:
  caddy_config:
__KV_EOF__

emit 'docs/PROTOCOL.md' <<'__KV_EOF__'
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
__KV_EOF__

emit 'docs/README.md' <<'__KV_EOF__'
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
__KV_EOF__

emit 'package.json' <<'__KV_EOF__'
{
  "name": "kenverse",
  "private": true,
  "version": "0.3.21",
  "workspaces": ["apps/*", "packages/*"],
  "engines": { "node": ">=20" },
  "scripts": {
    "db:generate": "npm run generate -w @kenverse/db",
    "db:migrate": "npm run migrate:dev -w @kenverse/db",
    "db:deploy": "npm run migrate:deploy -w @kenverse/db"
  }
}
__KV_EOF__

emit 'packages/db/package.json' <<'__KV_EOF__'
{
  "name": "@kenverse/db",
  "version": "0.3.21",
  "private": true,
  "main": "src/index.ts",
  "types": "src/index.ts",
  "scripts": {
    "generate": "prisma generate --schema prisma/schema.prisma",
    "migrate:dev": "prisma migrate dev --schema prisma/schema.prisma",
    "migrate:deploy": "prisma migrate deploy --schema prisma/schema.prisma"
  },
  "dependencies": {
    "@prisma/client": "^5.22.0"
  },
  "devDependencies": {
    "prisma": "^5.22.0"
  }
}
__KV_EOF__

emit 'packages/db/prisma/schema.prisma' <<'__KV_EOF__'
// Skema database kenverse
generator client {
  provider      = "prisma-client-js"
  binaryTargets = ["native", "debian-openssl-3.0.x"]
}

datasource db {
  provider = "postgresql"
  url      = env("DATABASE_URL")
}

// ───────────── Enum ─────────────

enum Role {
  ADMIN
  USER
}

enum ServerStatus {
  INSTALLING
  INSTALL_FAILED
  OFFLINE
  STARTING
  RUNNING
  STOPPING
  ERROR
}

enum StopType {
  COMMAND // kirim teks ke stdin, mis. "stop"
  SIGNAL  // kirim sinyal, mis. SIGTERM / SIGINT
}

// ───────────── Auth ─────────────

model User {
  id              String   @id @default(uuid()) @db.Uuid
  extId           Int      @unique @default(autoincrement()) // ID angka untuk API kompatibel Pterodactyl
  email           String   @unique
  username        String   @unique
  passwordHash    String // argon2id
  role            Role     @default(USER)

  // 2FA TOTP: secret disimpan terenkripsi (AES-256-GCM, kunci dari ENCRYPTION_KEY)
  totpSecretEnc   String?
  totpEnabled     Boolean  @default(false)
  totpLastStep    Int? // langkah TOTP terakhir yang dipakai, cegah replay

  // Proteksi brute force
  failedLogins    Int      @default(0)
  lockedUntil     DateTime?

  createdAt       DateTime @default(now())
  updatedAt       DateTime @updatedAt

  sessions        Session[]
  recoveryCodes   RecoveryCode[]
  servers         Server[]
  auditLogs       AuditLog[]
  apiKeys         ApiKey[]

  @@index([role])
}

model Session {
  id          String   @id @default(uuid()) @db.Uuid
  userId      String   @db.Uuid
  tokenHash   String   @unique // SHA-256 dari token cookie; token asli tidak disimpan
  csrfSecret  String // untuk validasi CSRF per sesi
  ip          String?
  userAgent   String?
  createdAt   DateTime @default(now())
  lastUsedAt  DateTime @default(now())
  expiresAt   DateTime

  user        User     @relation(fields: [userId], references: [id], onDelete: Cascade)

  @@index([userId])
  @@index([expiresAt])
}

model RecoveryCode {
  id        String    @id @default(uuid()) @db.Uuid
  userId    String    @db.Uuid
  codeHash  String // hash argon2 dari kode pemulihan
  usedAt    DateTime?
  createdAt DateTime  @default(now())

  user      User      @relation(fields: [userId], references: [id], onDelete: Cascade)

  @@index([userId])
}

// ───────────── Infrastruktur ─────────────

model Location {
  id          String   @id @default(uuid()) @db.Uuid
  extId           Int      @unique @default(autoincrement()) // ID angka untuk API kompatibel Pterodactyl
  short       String   @unique // mis. "id-jkt"
  description String?
  createdAt   DateTime @default(now())

  nodes       Node[]
}

model Node {
  id                 String    @id @default(uuid()) @db.Uuid
  extId           Int      @unique @default(autoincrement()) // ID angka untuk API kompatibel Pterodactyl
  name               String    @unique
  description        String?
  locationId         String    @db.Uuid

  // Kapasitas dan overallocation (persen), dipakai saat memilih node untuk server baru
  memoryMb           Int
  memoryOverallocate Int       @default(0)
  diskMb             Int
  diskOverallocate   Int       @default(0)
  uploadLimitMb      Int       @default(100)

  // Autentikasi daemon: token = "<tokenId>.<secret>".
  // tokenId publik (untuk lookup), secret hanya disimpan sebagai SHA-256.
  tokenId            String    @unique
  tokenHash          String
  tokenRotatedAt     DateTime  @default(now())

  // Status koneksi: sumber kebenaran ada di Redis (presence), kolom ini hanya cache
  lastSeenAt         DateTime?
  daemonVersion      String?
  maintenance        Boolean   @default(false)

  createdAt          DateTime  @default(now())
  updatedAt          DateTime  @updatedAt

  location           Location  @relation(fields: [locationId], references: [id])
  allocations        Allocation[]
  servers            Server[]

  @@index([locationId])
}

// Alokasi IP:port di host node
model Allocation {
  id        String   @id @default(uuid()) @db.Uuid
  extId           Int      @unique @default(autoincrement()) // ID angka untuk API kompatibel Pterodactyl
  nodeId    String   @db.Uuid
  ip        String // IP bind di host node, mis. 0.0.0.0
  port      Int
  alias     String? // IP/host publik yang ditampilkan ke pelanggan
  note      String?
  serverId  String?  @db.Uuid

  node      Node     @relation(fields: [nodeId], references: [id], onDelete: Cascade)
  server    Server?  @relation("ServerAllocations", fields: [serverId], references: [id], onDelete: SetNull)
  primaryOf Server?  @relation("ServerPrimaryAllocation")

  @@unique([nodeId, ip, port])
  @@index([serverId])
}

// ───────────── Egg (template server) ─────────────

model Egg {
  id               String   @id @default(uuid()) @db.Uuid
  extId           Int      @unique @default(autoincrement()) // ID angka untuk API kompatibel Pterodactyl
  name             String   @unique
  description      String?
  dockerImage      String
  startup          String // mis. "java -Xmx{{SERVER_MEMORY}}M -jar {{JARFILE}}"
  stopType         StopType @default(COMMAND)
  stopValue        String   @default("stop") // perintah atau nama sinyal
  startupDoneRegex String? // regex baris console penanda status RUNNING

  // Instalasi awal (opsional): jalan sekali di container terpisah
  installImage     String?
  installScript    String?

  // Pola path yang tidak boleh disentuh file manager (glob relatif root server)
  fileDenylist     String[] @default([])

  createdAt        DateTime @default(now())
  updatedAt        DateTime @updatedAt

  author           String?
  nestId           String?  @db.Uuid
  nest             Nest?    @relation(fields: [nestId], references: [id], onDelete: SetNull)

  variables        EggVariable[]
  servers          Server[]
}

// Nest: pengelompokan egg (mis. Minecraft, Bot WhatsApp), setara nest Pterodactyl
model Nest {
  id          String   @id @default(uuid()) @db.Uuid
  extId           Int      @unique @default(autoincrement()) // ID angka untuk API kompatibel Pterodactyl
  name        String   @unique
  description String?
  author      String?
  createdAt   DateTime @default(now())

  eggs        Egg[]
}

model EggVariable {
  id           String  @id @default(uuid()) @db.Uuid
  eggId        String  @db.Uuid
  name         String
  description  String?
  envKey       String // nama variabel environment, mis. JARFILE
  defaultValue String  @default("")

  // Aturan validasi (JSON), dicek dengan zod di panel dan daemon:
  // { "type": "string|number|boolean|enum",
  //   "required": true, "min": 1, "max": 64,
  //   "regex": "^[a-zA-Z0-9._-]+$", "options": ["a","b"] }
  rules        Json
  userViewable Boolean @default(true)
  userEditable Boolean @default(false)

  egg          Egg     @relation(fields: [eggId], references: [id], onDelete: Cascade)
  values       ServerVariable[]

  @@unique([eggId, envKey])
}

// ───────────── Server ─────────────

model Server {
  id                  String       @id @default(uuid()) @db.Uuid
  extId           Int      @unique @default(autoincrement()) // ID angka untuk API kompatibel Pterodactyl
  shortId             String       @unique // 8 karakter hex; dipakai untuk nama container, direktori, network
  name                String
  description         String?
  ownerId             String       @db.Uuid
  nodeId              String       @db.Uuid
  eggId               String       @db.Uuid

  status              ServerStatus @default(INSTALLING)
  suspended           Boolean      @default(false)
  installedAt         DateTime?

  // Batas resource (wajib > 0 di MVP; validasi di zod)
  memoryMb            Int
  swapMb              Int          @default(0)
  cpuPercent          Int // 100 = 1 core penuh
  diskMb              Int // soft limit, dipantau daemon
  pidsLimit           Int          @default(512)

  // Override per server (opsional)
  startupOverride     String?
  imageOverride       String?

  primaryAllocationId String?      @unique @db.Uuid

  createdAt           DateTime     @default(now())
  updatedAt           DateTime     @updatedAt

  owner               User         @relation(fields: [ownerId], references: [id])
  node                Node         @relation(fields: [nodeId], references: [id])
  egg                 Egg          @relation(fields: [eggId], references: [id])
  primaryAllocation   Allocation?  @relation("ServerPrimaryAllocation", fields: [primaryAllocationId], references: [id])
  allocations         Allocation[] @relation("ServerAllocations")
  variables           ServerVariable[]

  @@index([ownerId])
  @@index([nodeId])
  @@index([eggId])
}

model ServerVariable {
  serverId       String      @db.Uuid
  eggVariableId  String      @db.Uuid
  value          String

  server         Server      @relation(fields: [serverId], references: [id], onDelete: Cascade)
  eggVariable    EggVariable @relation(fields: [eggVariableId], references: [id], onDelete: Cascade)

  @@id([serverId, eggVariableId])
}

// ───────────── Audit ─────────────

model AuditLog {
  id          BigInt   @id @default(autoincrement())
  actorId     String?  @db.Uuid // null jika aktor sudah dihapus atau sistem
  actorLabel  String // snapshot username/"system"/"node:<nama>"
  action      String // mis. "server.power.start", "auth.login.failed"
  targetType  String? // "server" | "node" | "user" | "egg" | ...
  targetId    String?
  metadata    Json? // detail aksi; JANGAN simpan secret/token di sini
  ip          String?
  userAgent   String?
  createdAt   DateTime @default(now())

  actor       User?    @relation(fields: [actorId], references: [id], onDelete: SetNull)

  @@index([actorId, createdAt])
  @@index([targetType, targetId])
  @@index([action])
  @@index([createdAt])
}

// API key untuk API kompatibel Pterodactyl. PLTA = akses admin (hanya admin); PLTC = akses ke server milik pemilik.
// Izin per resource: "none" | "read" | "write". Token asli tidak disimpan; hanya SHA-256-nya.
enum ApiKeyKind {
  PLTA
  PLTC
}

model ApiKey {
  id          String     @id @default(uuid()) @db.Uuid
  userId      String     @db.Uuid
  kind        ApiKeyKind
  name        String
  prefix      String // awalan token untuk tampilan (bukan rahasia lengkap)
  tokenHash   String     @unique // SHA-256 token
  permissions Json // { "<resource>": "none" | "read" | "write" }
  lastUsedAt  DateTime?
  revokedAt   DateTime?
  createdAt   DateTime   @default(now())

  user        User       @relation(fields: [userId], references: [id], onDelete: Cascade)

  @@index([userId, revokedAt])
}
__KV_EOF__

emit 'packages/db/src/index.ts' <<'__KV_EOF__'
import { PrismaClient } from "@prisma/client";

// Singleton agar hot-reload dev tidak membuka koneksi berlebih
const globalForPrisma = globalThis as unknown as { prisma?: PrismaClient };

export const prisma =
  globalForPrisma.prisma ??
  new PrismaClient({
    log: process.env.NODE_ENV === "development" ? ["warn", "error"] : ["error"],
  });

if (process.env.NODE_ENV !== "production") globalForPrisma.prisma = prisma;

export * from "@prisma/client";
__KV_EOF__

emit 'CHANGELOG.md' <<'__KV_EOF__'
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
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/cpu_test.go' <<'__KV_EOF__'
package main

import "testing"

// CpuQuota: 100 persen = 1 core (quota 100000 dari periode 100000). 987 persen harus diterima walau host hanya 2 core.
func TestCPUQuota(t *testing.T) {
	cases := []struct{ percent, want int64 }{
		{100, 100000},
		{987, 987000},
		{5, 5000},
		{0, 0},
	}
	for _, c := range cases {
		if got := cpuQuota(c.percent); got != c.want {
			t.Errorf("cpuQuota(%d) = %d, want %d", c.percent, got, c.want)
		}
	}
}
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/jobs.go' <<'__KV_EOF__'
package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"sync"
	"time"

	"kenverse/daemon/internal/files"
)

// Job operasi panjang (ekstrak) yang berjalan di latar belakang. Panel mem-polling statusnya,
// sehingga permintaan RPC tidak menunggu sampai ekstraksi selesai (tidak kena timeout RPC).
const (
	jobTimeout    = 30 * time.Minute
	jobKeepFor    = 15 * time.Minute
	maxActiveJobs = 4
)

type job struct {
	id       string
	serverID string
	cancel   context.CancelFunc
	counter  *files.Counter

	mu           sync.Mutex
	state        string // running | done | failed | canceled
	userCanceled bool
	result       files.ExtractResult
	err          error
	finished     time.Time
}

var jobReg = struct {
	sync.Mutex
	m map[string]*job
}{m: map[string]*job{}}

func newJobID() string {
	b := make([]byte, 12)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// gcJobsLocked membuang job yang sudah selesai lebih lama dari jobKeepFor. Pemanggil memegang jobReg.
func gcJobsLocked() {
	for id, j := range jobReg.m {
		j.mu.Lock()
		old := j.state != "running" && time.Since(j.finished) > jobKeepFor
		j.mu.Unlock()
		if old {
			delete(jobReg.m, id)
		}
	}
}

// startExtract menjalankan ekstraksi di goroutine dan mengembalikan id job.
func startExtract(serverID string, fsys *files.FS, src, dest string) (string, error) {
	jobReg.Lock()
	defer jobReg.Unlock()
	gcJobsLocked()
	active := 0
	for _, j := range jobReg.m {
		j.mu.Lock()
		if j.state == "running" {
			active++
		}
		j.mu.Unlock()
	}
	if active >= maxActiveJobs {
		return "", rpcErr{"busy", "terlalu banyak operasi berjalan; tunggu sebentar"}
	}
	ctx, cancel := context.WithTimeout(context.Background(), jobTimeout)
	j := &job{id: newJobID(), serverID: serverID, cancel: cancel, counter: &files.Counter{}, state: "running"}
	jobReg.m[j.id] = j

	go func() {
		defer cancel()
		var res files.ExtractResult
		var err error
		func() {
			defer func() {
				if r := recover(); r != nil {
					log.Printf("panic saat ekstrak: %v", r)
					err = rpcErr{"internal", "operasi file gagal"}
				}
			}()
			res, err = fsys.Extract(ctx, src, dest, j.counter)
		}()

		j.mu.Lock()
		defer j.mu.Unlock()
		j.finished = time.Now()
		j.result = res
		switch {
		case err == nil:
			j.state = "done"
		case j.userCanceled:
			j.state = "canceled"
			j.err = rpcErr{"canceled", "operasi dibatalkan"}
		case errors.Is(ctx.Err(), context.DeadlineExceeded):
			j.state = "failed"
			j.err = rpcErr{"timeout", "ekstraksi melewati batas waktu " + fmt.Sprint(int(jobTimeout.Minutes())) + " menit"}
		default:
			j.state = "failed"
			j.err = fsErr(err)
		}
	}()
	return j.id, nil
}

func findJob(id, serverID string) (*job, error) {
	jobReg.Lock()
	j := jobReg.m[id]
	jobReg.Unlock()
	if j == nil || j.serverID != serverID {
		return nil, rpcErr{"not_found", "operasi tidak ditemukan atau sudah kedaluwarsa"}
	}
	return j, nil
}

// jobStatus mengembalikan progres job. Hasil akhir dan error disertakan setelah job selesai.
func jobStatus(id, serverID string) (map[string]any, error) {
	j, err := findJob(id, serverID)
	if err != nil {
		return nil, err
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	out := map[string]any{
		"jobId":   id,
		"state":   j.state,
		"files":   j.counter.Files.Load(),
		"dirs":    j.counter.Dirs.Load(),
		"skipped": j.counter.Skipped.Load(),
		"bytes":   j.counter.Bytes.Load(),
	}
	if j.state == "done" {
		out["files"] = j.result.Files
		out["dirs"] = j.result.Dirs
		out["skipped"] = j.result.Skipped
		out["bytes"] = j.result.Bytes
	}
	if j.err != nil {
		out["code"] = errCode(j.err)
		out["message"] = j.err.Error()
	}
	return out, nil
}

// cancelJob meminta pembatalan job yang masih berjalan. File yang sudah ditulis tidak dihapus.
func cancelJob(id, serverID string) error {
	j, err := findJob(id, serverID)
	if err != nil {
		return err
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	if j.state == "running" {
		j.userCanceled = true
		j.cancel()
	}
	return nil
}
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/jobs_test.go' <<'__KV_EOF__'
package main

import (
	"archive/zip"
	"bytes"
	"os"
	"path/filepath"
	"testing"
	"time"

	"kenverse/daemon/internal/files"
)

func zipKecil(t *testing.T, p string) {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	w, err := zw.Create("a.txt")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := w.Write([]byte("halo")); err != nil {
		t.Fatal(err)
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
}

// tunggu sampai job tidak lagi "running" (maks 5 detik)
func tungguJob(t *testing.T, id, server string) map[string]any {
	t.Helper()
	for i := 0; i < 500; i++ {
		st, err := jobStatus(id, server)
		if err != nil {
			t.Fatal(err)
		}
		if st["state"] != "running" {
			return st
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("job tidak selesai dalam 5 detik")
	return nil
}

func TestJobEkstrakSelesai(t *testing.T) {
	root := filepath.Join(t.TempDir(), "srv")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	zipKecil(t, filepath.Join(root, "p.zip"))
	fsys := &files.FS{Root: root}
	id, err := startExtract("srv-1", fsys, "p.zip", "/o")
	if err != nil {
		t.Fatal(err)
	}
	st := tungguJob(t, id, "srv-1")
	if st["state"] != "done" || st["files"] != 1 {
		t.Fatalf("status tidak sesuai: %+v", st)
	}
	// job milik server lain tidak boleh terbaca
	if _, err := jobStatus(id, "srv-2"); err == nil {
		t.Fatal("job server lain seharusnya tidak ditemukan")
	}
}

func TestJobDibatalkan(t *testing.T) {
	root := filepath.Join(t.TempDir(), "srv")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	zipKecil(t, filepath.Join(root, "p.zip"))
	fsys := &files.FS{Root: root}
	id, err := startExtract("srv-1", fsys, "p.zip", "/o")
	if err != nil {
		t.Fatal(err)
	}
	// membatalkan job yang sudah selesai tidak mengubah statusnya
	_ = cancelJob(id, "srv-1")
	st := tungguJob(t, id, "srv-1")
	if st["state"] != "done" && st["state"] != "canceled" {
		t.Fatalf("state tidak valid: %+v", st)
	}
}
__KV_EOF__

emit 'daemon/cmd/kenverse-daemon/swap_test.go' <<'__KV_EOF__'
package main

import "testing"

// Pemetaan MemorySwap Docker: 0 = tanpa swap, -1 = swap tanpa batas, RAM 0 = tanpa batas.
func TestSwapLimit(t *testing.T) {
	const mb = 1024 * 1024
	cases := []struct{ mem, swap, want int64 }{
		{1024, 0, 1024 * mb},   // RAM terbatas, tanpa swap
		{1024, 512, 1536 * mb}, // RAM + swap
		{1024, -1, -1},         // swap tanpa batas
		{0, 0, 0},              // RAM tanpa batas, tanpa swap
		{0, -1, -1},            // RAM dan swap tanpa batas
		{0, 512, 0},            // swap terbatas diabaikan bila RAM tanpa batas
	}
	for _, c := range cases {
		if got := swapLimit(c.mem, c.swap); got != c.want {
			t.Errorf("swapLimit(%d, %d) = %d, want %d", c.mem, c.swap, got, c.want)
		}
	}
}
__KV_EOF__

emit 'daemon/internal/files/compress.go' <<'__KV_EOF__'
package files

import (
	"archive/zip"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
	"syscall"
)

// Compress membuat arsip dari beberapa item. Format dipilih dari ekstensi tujuan:
// .zip atau .tar.gz (lainnya ditolak). Symlink disimpan sebagai tautan (tidak diikuti).
func (f *FS) Compress(rels []string, dest string) error {
	lower := strings.ToLower(dest)
	switch {
	case strings.HasSuffix(lower, ".zip"):
		return f.archiveZip(rels, dest)
	case strings.HasSuffix(lower, ".tar.gz"):
		return f.Archive(rels, dest)
	}
	return ErrUnsupported
}

type zipItem struct{ real, parent string }

// archiveZip menulis arsip zip ke tmp lalu mengganti nama, sama seperti Archive.
func (f *FS) archiveZip(rels []string, dest string) error {
	if len(rels) == 0 || len(rels) > 500 {
		return ErrTooLarge
	}
	if f.Denied(dest) {
		return ErrDenied
	}
	destReal, err := f.Resolve(dest)
	if err != nil {
		return err
	}
	if _, err := os.Lstat(destReal); err == nil {
		return ErrExists
	}
	items := make([]zipItem, 0, len(rels))
	var total int64
	for _, rel := range rels {
		if f.Denied(rel) {
			return ErrDenied
		}
		p, err := Clean(rel)
		if err != nil || p == "/" {
			return ErrDenied
		}
		parentReal, err := f.Resolve(path.Dir(p))
		if err != nil {
			return err
		}
		real := filepath.Join(parentReal, path.Base(p))
		if _, err := os.Lstat(real); err != nil {
			return err
		}
		total += DirSize(real)
		items = append(items, zipItem{real: real, parent: parentReal})
	}
	if err := f.checkQuota(total); err != nil {
		return err
	}

	tmp := destReal + ".kvpart"
	fh, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC|syscall.O_NOFOLLOW, 0o644)
	if err != nil {
		return err
	}
	done := false
	defer func() {
		_ = fh.Close()
		if !done {
			_ = os.Remove(tmp)
		}
	}()

	zw := zip.NewWriter(fh)
	for _, it := range items {
		werr := filepath.WalkDir(it.real, func(p string, d fs.DirEntry, werr error) error {
			if werr != nil {
				return werr
			}
			if p == destReal || p == tmp {
				return nil
			}
			info, err := os.Lstat(p)
			if err != nil {
				return err
			}
			if info.Mode()&os.ModeSymlink != 0 {
				return nil // symlink dilewati agar tidak ada tautan keluar root di arsip
			}
			rel, err := filepath.Rel(it.parent, p)
			if err != nil {
				return err
			}
			hdr, err := zip.FileInfoHeader(info)
			if err != nil {
				return err
			}
			hdr.Name = filepath.ToSlash(rel)
			if info.IsDir() {
				hdr.Name += "/"
				_, err := zw.CreateHeader(hdr)
				return err
			}
			if !info.Mode().IsRegular() {
				return nil
			}
			hdr.Method = zip.Deflate
			w, err := zw.CreateHeader(hdr)
			if err != nil {
				return err
			}
			src, err := os.Open(p)
			if err != nil {
				return err
			}
			_, err = io.Copy(w, src)
			_ = src.Close()
			return err
		})
		if werr != nil {
			return werr
		}
	}
	if err := zw.Close(); err != nil {
		return err
	}
	if err := fh.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmp, destReal); err != nil {
		return err
	}
	done = true
	f.chown(destReal)
	return nil
}
__KV_EOF__

emit 'daemon/internal/files/extract.go' <<'__KV_EOF__'
// Paket files: ekstraksi arsip (.zip, .tar, .tar.gz/.tgz) dengan batas keamanan.
// Arsip dibaca sebagai aliran (streaming); tidak ada seluruh isi arsip yang dimuat ke memori.
package files

import (
	"archive/tar"
	"archive/zip"
	"compress/gzip"
	"context"
	"errors"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync/atomic"
	"syscall"
)

// Batas default; nilai di FS (dari daemon.json) menggantikannya bila > 0.
const (
	DefaultExtractMaxFiles = 50000
	DefaultExtractMaxBytes = 4 << 30 // total byte hasil ekstrak
	bombMinSize            = 16 << 20
	bombMaxRatio           = 500 // ukuran/terkompresi; di atas ini dan >16 MB dianggap zip bomb
)

var (
	ErrArchive     = errors.New("arsip rusak atau tidak bisa dibaca")
	ErrUnsupported = errors.New("format belum didukung (gunakan .zip, .tar, .tar.gz, atau .tgz)")
	ErrBomb        = errors.New("arsip ditolak: rasio kompresi mencurigakan")
	ErrCanceled    = errors.New("operasi dibatalkan")
)

// Counter: penghitung progres yang aman dibaca dari goroutine lain (mis. saat polling job).
type Counter struct {
	Files   atomic.Int64
	Dirs    atomic.Int64
	Skipped atomic.Int64
	Bytes   atomic.Int64
}

// ExtractResult ringkasan hasil ekstraksi.
type ExtractResult struct {
	Files   int   `json:"files"`
	Dirs    int   `json:"dirs"`
	Skipped int   `json:"skipped"`
	Bytes   int64 `json:"bytes"`
}

type archEntry struct {
	name    string // relatif terhadap folder tujuan, sudah dibersihkan; "" = abaikan
	dir     bool
	regular bool
	link    bool // symlink/hardlink/perangkat: tidak pernah diekstrak
	size    int64
	csize   int64 // ukuran terkompresi (zip); 0 bila tidak diketahui
	mode    fs.FileMode
}

type opener func() (io.ReadCloser, error)

// archiveKind menentukan format dari nama file; "" bila tidak didukung.
func archiveKind(name string) string {
	n := strings.ToLower(name)
	switch {
	case strings.HasSuffix(n, ".zip"):
		return "zip"
	case strings.HasSuffix(n, ".tar.gz"), strings.HasSuffix(n, ".tgz"):
		return "tgz"
	case strings.HasSuffix(n, ".tar"):
		return "tar"
	}
	return ""
}

// cleanEntry membersihkan nama entri arsip. Awalan "/" dan ".." dihapus sehingga
// hasilnya selalu di bawah folder tujuan (mencegah zip-slip).
func cleanEntry(name string) string {
	name = strings.ReplaceAll(name, "\\", "/")
	if strings.ContainsRune(name, 0) {
		return ""
	}
	return strings.TrimPrefix(path.Clean("/"+name), "/")
}

// walkArchive memanggil fn untuk setiap entri. open hanya non-nil untuk file reguler.
func walkArchive(ctx context.Context, kind, src string, fn func(archEntry, opener) error) error {
	if kind == "zip" {
		zr, err := zip.OpenReader(src)
		if err != nil {
			return ErrArchive
		}
		defer zr.Close()
		for _, zf := range zr.File {
			if err := ctx.Err(); err != nil {
				return ErrCanceled
			}
			m := zf.Mode()
			e := archEntry{
				name:  cleanEntry(zf.Name),
				size:  int64(zf.UncompressedSize64),
				csize: int64(zf.CompressedSize64),
				mode:  m,
			}
			switch {
			case m&fs.ModeSymlink != 0:
				e.link = true
			case zf.FileInfo().IsDir():
				e.dir = true
			case m.IsRegular():
				e.regular = true
			default:
				e.link = true
			}
			var open opener
			if e.regular {
				zfile := zf
				open = func() (io.ReadCloser, error) { return zfile.Open() }
			}
			if err := fn(e, open); err != nil {
				return err
			}
		}
		return nil
	}

	fh, err := os.Open(src)
	if err != nil {
		return err
	}
	defer fh.Close()
	var rd io.Reader = fh
	if kind == "tgz" {
		gz, err := gzip.NewReader(fh)
		if err != nil {
			return ErrArchive
		}
		defer gz.Close()
		rd = gz
	}
	tr := tar.NewReader(rd)
	for {
		if err := ctx.Err(); err != nil {
			return ErrCanceled
		}
		h, err := tr.Next()
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return ErrArchive
		}
		e := archEntry{name: cleanEntry(h.Name), size: h.Size, mode: h.FileInfo().Mode()}
		switch h.Typeflag {
		case tar.TypeDir:
			e.dir = true
		case tar.TypeReg, 0:
			e.regular = true
		default:
			e.link = true
		}
		var open opener
		if e.regular {
			open = func() (io.ReadCloser, error) { return io.NopCloser(tr), nil }
		}
		if err := fn(e, open); err != nil {
			return err
		}
	}
}

// ctxReader membatalkan pembacaan saat konteks selesai (untuk file besar).
type ctxReader struct {
	ctx context.Context
	r   io.Reader
}

func (c ctxReader) Read(p []byte) (int, error) {
	if err := c.ctx.Err(); err != nil {
		return 0, ErrCanceled
	}
	return c.r.Read(p)
}

// mkdirAllOwned membuat folder bertingkat di bawah base (base harus sudah ada)
// dan menyerahkan kepemilikan setiap folder baru ke pemilik server.
func (f *FS) mkdirAllOwned(base, dir string) error {
	rel, err := filepath.Rel(base, dir)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
		return ErrEscape
	}
	if rel == "." {
		return nil
	}
	cur := base
	for _, c := range strings.Split(rel, string(os.PathSeparator)) {
		cur = filepath.Join(cur, c)
		fi, err := os.Lstat(cur)
		if err == nil {
			if !fi.IsDir() {
				return ErrExists
			}
			continue
		}
		if !os.IsNotExist(err) {
			return err
		}
		if err := os.Mkdir(cur, 0o755); err != nil {
			return err
		}
		f.chown(cur)
	}
	return nil
}

func (f *FS) limits() (maxFiles int, maxBytes int64) {
	maxFiles, maxBytes = f.ExtractMaxFiles, f.ExtractMaxBytes
	if maxFiles <= 0 {
		maxFiles = DefaultExtractMaxFiles
	}
	if maxBytes <= 0 {
		maxBytes = DefaultExtractMaxBytes
	}
	return
}

// Extract mengekstrak arsip src (relatif terhadap root server) ke folder dest.
// Folder dest dibuat bila belum ada (dest kosong = root). Berkas dengan nama sama ditimpa.
// Symlink, hardlink, dan entri perangkat dilewati (dihitung di Skipped).
// Tahap 1 memvalidasi jumlah, ukuran, rasio, dan kuota sebelum ada yang ditulis.
// c (boleh nil) menerima progres yang bisa dibaca dari goroutine lain.
func (f *FS) Extract(ctx context.Context, src, dest string, c *Counter) (ExtractResult, error) {
	var res ExtractResult
	if c == nil {
		c = &Counter{}
	}
	if f.Denied(src) || f.Denied(dest) {
		return res, ErrDenied
	}
	kind := archiveKind(path.Base(src))
	if kind == "" {
		return res, ErrUnsupported
	}
	maxFiles, maxBytes := f.limits()
	srcReal, err := f.Resolve(src)
	if err != nil {
		return res, err
	}
	st, err := os.Lstat(srcReal)
	if err != nil {
		return res, err
	}
	if st.IsDir() {
		return res, ErrIsDir
	}
	if !st.Mode().IsRegular() {
		return res, ErrDenied
	}
	dpath, err := Clean(dest)
	if err != nil {
		return res, err
	}
	destReal, err := f.Resolve(dpath)
	if err != nil {
		return res, err
	}
	if fi, err := os.Lstat(destReal); err == nil && !fi.IsDir() {
		return res, ErrExists
	}
	rootReal, err := filepath.EvalSymlinks(f.Root)
	if err != nil {
		return res, err
	}

	// Tahap 1: validasi seluruh arsip tanpa menulis apa pun.
	var total int64
	var count int
	err = walkArchive(ctx, kind, srcReal, func(e archEntry, _ opener) error {
		count++
		if count > maxFiles {
			return ErrTooLarge
		}
		if e.size < 0 || e.size > maxBytes {
			return ErrTooLarge
		}
		if e.regular && e.name != "" {
			total += e.size
			if e.csize > 0 && e.size > bombMinSize && e.size/e.csize > bombMaxRatio {
				return ErrBomb
			}
			if total > maxBytes {
				return ErrTooLarge
			}
		}
		return nil
	})
	if err != nil {
		return res, err
	}
	if err := f.checkQuota(total); err != nil {
		return res, err
	}

	// Tahap 2: tulis entri satu per satu.
	if err := f.mkdirAllOwned(rootReal, destReal); err != nil {
		return res, err
	}
	err = walkArchive(ctx, kind, srcReal, func(e archEntry, open opener) error {
		if e.name == "" {
			return nil
		}
		if e.link {
			res.Skipped++
			c.Skipped.Add(1)
			return nil
		}
		rel := path.Join(dpath, e.name)
		if f.Denied(rel) {
			res.Skipped++
			c.Skipped.Add(1)
			return nil
		}
		target, err := f.Resolve(rel)
		if err != nil {
			return err
		}
		if e.dir {
			if err := f.mkdirAllOwned(rootReal, target); err != nil {
				return err
			}
			res.Dirs++
			c.Dirs.Add(1)
			return nil
		}
		if !e.regular {
			res.Skipped++
			c.Skipped.Add(1)
			return nil
		}
		if err := f.mkdirAllOwned(rootReal, filepath.Dir(target)); err != nil {
			return err
		}
		in, err := open()
		if err != nil {
			return err
		}
		defer in.Close()
		perm := e.mode.Perm() & 0o755
		if perm == 0 {
			perm = 0o644
		}
		// O_NOFOLLOW: bila tujuan berupa symlink, penulisan ditolak (tidak diikuti).
		out, err := os.OpenFile(target, os.O_WRONLY|os.O_CREATE|os.O_TRUNC|syscall.O_NOFOLLOW, perm)
		if err != nil {
			return err
		}
		n, err := io.Copy(out, io.LimitReader(ctxReader{ctx, in}, e.size+1))
		if cerr := out.Close(); err == nil {
			err = cerr
		}
		if err != nil {
			return err
		}
		if n != e.size {
			return ErrArchive
		}
		f.chown(target)
		res.Files++
		res.Bytes += n
		c.Files.Add(1)
		c.Bytes.Add(n)
		return nil
	})
	return res, err
}
__KV_EOF__

emit 'daemon/internal/files/extract_test.go' <<'__KV_EOF__'
package files

import (
	"archive/tar"
	"archive/zip"
	"bytes"
	"compress/gzip"
	"context"
	"os"
	"path/filepath"
	"testing"
)

type entriZip struct{ nama, isi string }

func tulisZip(t *testing.T, p string, entri []entriZip) {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for _, e := range entri {
		w, err := zw.Create(e.nama)
		if err != nil {
			t.Fatal(err)
		}
		if e.isi != "" {
			if _, err := w.Write([]byte(e.isi)); err != nil {
				t.Fatal(err)
			}
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
}

func ekstrak(t *testing.T, f *FS, src, dest string) (ExtractResult, error) {
	t.Helper()
	return f.Extract(context.Background(), src, dest, nil)
}

// ZIP normal: folder, file bertingkat, dan folder tujuan yang belum ada dibuat otomatis.
func TestExtractZipNormal(t *testing.T) {
	f, _ := newFS(t)
	tulisZip(t, filepath.Join(f.Root, "pack.zip"), []entriZip{{"dir/", ""}, {"dir/sub/a.txt", "halo"}})
	res, err := ekstrak(t, f, "pack.zip", "/baru/tujuan")
	if err != nil {
		t.Fatalf("extract gagal: %v", err)
	}
	if res.Files != 1 || res.Dirs != 1 { // "dir/sub/" tidak punya entri sendiri di zip
		t.Fatalf("hasil tidak sesuai: %+v", res)
	}
	b, err := os.ReadFile(filepath.Join(f.Root, "baru", "tujuan", "dir", "sub", "a.txt"))
	if err != nil || string(b) != "halo" {
		t.Fatalf("isi salah: %q %v", b, err)
	}
}

// Zip-slip: nama "../" dan absolut tetap berada di folder tujuan.
func TestExtractZipAmanDariTraversal(t *testing.T) {
	f, base := newFS(t)
	tulisZip(t, filepath.Join(f.Root, "pack.zip"), []entriZip{
		{"../evil.txt", "x"},
		{"/abs.txt", "y"},
	})
	res, err := ekstrak(t, f, "pack.zip", "/out")
	if err != nil {
		t.Fatalf("extract gagal: %v", err)
	}
	if res.Files != 2 {
		t.Fatalf("files=%d", res.Files)
	}
	if _, err := os.Stat(filepath.Join(base, "evil.txt")); err == nil {
		t.Fatal("traversal keluar dari root")
	}
	if _, err := os.Stat(filepath.Join(f.Root, "out", "evil.txt")); err != nil {
		t.Fatal("evil.txt seharusnya ada di folder tujuan")
	}
}

// Symlink di tar.gz dilewati, bukan dibuat.
func TestExtractTarGzLewatiSymlink(t *testing.T) {
	f, base := newFS(t)
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(tw.WriteHeader(&tar.Header{Name: "d/", Typeflag: tar.TypeDir, Mode: 0o755}))
	must(tw.WriteHeader(&tar.Header{Name: "d/x.txt", Typeflag: tar.TypeReg, Mode: 0o644, Size: 3}))
	_, err := tw.Write([]byte("isi"))
	must(err)
	must(tw.WriteHeader(&tar.Header{Name: "link", Typeflag: tar.TypeSymlink, Linkname: filepath.Join(base, "luar.txt")}))
	must(tw.Close())
	must(gz.Close())
	must(os.WriteFile(filepath.Join(f.Root, "pack.tgz"), buf.Bytes(), 0o644))

	res, err := ekstrak(t, f, "pack.tgz", "/t")
	if err != nil {
		t.Fatalf("extract gagal: %v", err)
	}
	if res.Files != 1 || res.Skipped != 1 {
		t.Fatalf("hasil tidak sesuai: %+v", res)
	}
	if _, err := os.Lstat(filepath.Join(f.Root, "t", "link")); err == nil {
		t.Fatal("symlink seharusnya tidak dibuat")
	}
}

// Zip bomb: 20 MB nol terkompresi jadi ~20 KB (rasio >500) harus ditolak sebelum menulis.
func TestExtractZipBombDitolak(t *testing.T) {
	f, _ := newFS(t)
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	w, err := zw.Create("bomb.bin")
	if err != nil {
		t.Fatal(err)
	}
	chunk := make([]byte, 1<<20)
	for i := 0; i < 20; i++ {
		if _, err := w.Write(chunk); err != nil {
			t.Fatal(err)
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.Root, "bomb.zip"), buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := ekstrak(t, f, "bomb.zip", "/b"); err != ErrBomb {
		t.Fatalf("seharusnya ErrBomb, dapat %v", err)
	}
	if _, err := os.Stat(filepath.Join(f.Root, "b", "bomb.bin")); err == nil {
		t.Fatal("tidak boleh ada file yang ditulis")
	}
}

// Batas total byte: ukuran melebihi ExtractMaxBytes ditolak.
func TestExtractBatasTotalByte(t *testing.T) {
	f, _ := newFS(t)
	f.ExtractMaxBytes = 4
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a", "123"}, {"b", "456"}})
	if _, err := ekstrak(t, f, "p.zip", "/x"); err != ErrTooLarge {
		t.Fatalf("seharusnya ErrTooLarge, dapat %v", err)
	}
}

// Batas jumlah file: melebihi ExtractMaxFiles ditolak.
func TestExtractBatasJumlahFile(t *testing.T) {
	f, _ := newFS(t)
	f.ExtractMaxFiles = 2
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a", "1"}, {"b", "2"}, {"c", "3"}})
	if _, err := ekstrak(t, f, "p.zip", "/x"); err != ErrTooLarge {
		t.Fatalf("seharusnya ErrTooLarge, dapat %v", err)
	}
}

// Kuota disk: total melebihi kuota ditolak sebelum menulis.
func TestExtractKuotaDisk(t *testing.T) {
	f, _ := newFS(t)
	f.DiskLimit = 5
	f.DiskUsed = func() int64 { return 0 }
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a", "123456789"}})
	if _, err := ekstrak(t, f, "p.zip", "/x"); err != ErrDiskFull {
		t.Fatalf("seharusnya ErrDiskFull, dapat %v", err)
	}
}

// File bernama sama ditimpa.
func TestExtractMenimpaFile(t *testing.T) {
	f, _ := newFS(t)
	if err := os.MkdirAll(filepath.Join(f.Root, "x"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.Root, "x", "a.txt"), []byte("lama lebih panjang"), 0o644); err != nil {
		t.Fatal(err)
	}
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a.txt", "baru"}})
	if _, err := ekstrak(t, f, "p.zip", "/x"); err != nil {
		t.Fatalf("extract gagal: %v", err)
	}
	b, _ := os.ReadFile(filepath.Join(f.Root, "x", "a.txt"))
	if string(b) != "baru" {
		t.Fatalf("file tidak ditimpa: %q", b)
	}
}

// Arsip rusak dan format tidak didukung.
func TestExtractArsipRusakDanFormat(t *testing.T) {
	f, _ := newFS(t)
	if err := os.WriteFile(filepath.Join(f.Root, "rusak.zip"), []byte("bukan zip"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := ekstrak(t, f, "rusak.zip", "/x"); err != ErrArchive {
		t.Fatalf("seharusnya ErrArchive, dapat %v", err)
	}
	if err := os.WriteFile(filepath.Join(f.Root, "data.rar"), []byte("xx"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := ekstrak(t, f, "data.rar", "/y"); err != ErrUnsupported {
		t.Fatalf("seharusnya ErrUnsupported, dapat %v", err)
	}
	if _, err := os.Stat(filepath.Join(f.Root, "y")); err == nil {
		t.Fatal("folder tujuan tidak boleh dibuat untuk format tak didukung")
	}
}

// Pembatalan: konteks yang sudah batal menghentikan ekstraksi tanpa menulis.
func TestExtractDibatalkan(t *testing.T) {
	f, _ := newFS(t)
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a", "1"}})
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := f.Extract(ctx, "p.zip", "/x", nil); err != ErrCanceled {
		t.Fatalf("seharusnya ErrCanceled, dapat %v", err)
	}
	if _, err := os.Stat(filepath.Join(f.Root, "x", "a")); err == nil {
		t.Fatal("tidak boleh ada file setelah dibatalkan")
	}
}

// Kompres: zip hasil Compress bisa diekstrak lagi dengan isi yang sama.
func TestCompressZipRoundTrip(t *testing.T) {
	f, _ := newFS(t)
	if err := os.MkdirAll(filepath.Join(f.Root, "src", "in"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.Root, "src", "in", "b.txt"), []byte("bulat"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := f.Compress([]string{"src"}, "out.zip"); err != nil {
		t.Fatalf("compress gagal: %v", err)
	}
	if _, err := ekstrak(t, f, "out.zip", "/hasil"); err != nil {
		t.Fatalf("extract hasil kompres gagal: %v", err)
	}
	b, err := os.ReadFile(filepath.Join(f.Root, "hasil", "src", "in", "b.txt"))
	if err != nil || string(b) != "bulat" {
		t.Fatalf("isi hasil salah: %q %v", b, err)
	}
	if err := f.Compress([]string{"src"}, "out.rar"); err != ErrUnsupported {
		t.Fatalf("format tak didukung harus ditolak: %v", err)
	}
}
__KV_EOF__

emit 'apps/web/components/form-page.tsx' <<'__KV_EOF__'
import { ChevronLeft } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { Card } from "@/components/ui/card";

/** Kerangka halaman form (dipakai untuk membuat & mengedit, menggantikan dialog). */
export function FormPage({ title, subtitle, back, children, aside }: { title: string; subtitle?: string; back: { href: string; label: string }; children: React.ReactNode; aside?: React.ReactNode }) {
  return (
    <div className="mx-auto w-full max-w-5xl">
      <Link href={back.href} className="mb-5 inline-flex items-center gap-1.5 text-sm text-muted transition-colors hover:text-fg">
        <ChevronLeft className="h-4 w-4" />
        {back.label}
      </Link>
      <div className="mb-6">
        <h1 className="font-display text-2xl font-bold tracking-tight sm:text-3xl">{title}</h1>
        {subtitle && <p className="mt-1.5 max-w-2xl text-sm text-muted">{subtitle}</p>}
      </div>
      <div className={aside ? "grid gap-6 lg:grid-cols-[1fr_300px]" : undefined}>
        <Card className="p-5 sm:p-7">{children}</Card>
        {aside && <aside className="space-y-4">{aside}</aside>}
      </div>
    </div>
  );
}

/** Judul bagian di dalam form. */
export function Section({ title, hint, children }: { title: string; hint?: string; children: React.ReactNode }) {
  return (
    <section className="space-y-4">
      <div className="border-b border-fg/10 pb-2">
        <h2 className="font-display text-sm font-semibold uppercase tracking-wider text-fg/80">{title}</h2>
        {hint && <p className="mt-0.5 text-xs text-muted">{hint}</p>}
      </div>
      {children}
    </section>
  );
}
__KV_EOF__

emit 'apps/web/components/node-install-panel.tsx' <<'__KV_EOF__'
"use client";
import { KeyRound } from "lucide-react";
import * as React from "react";
import { CopyButton } from "@/components/copy-button";

/** Perintah pemasangan node (ditampilkan sebaris di halaman, bukan di dialog). */
export function NodeInstallPanel({ name, token, command, mins }: { name: string; token: string; command: string; mins: number }) {
  return (
    <div className="space-y-4 text-sm">
      <div>
        <h2 className="font-display text-lg font-semibold">Pasang node: {name}</h2>
        <p className="mt-1 text-muted">
          Jalankan perintah ini <b className="text-fg">sekali</b> di VPS node (Ubuntu/Debian, user dengan akses <code>sudo</code>). Kode berlaku {mins} menit dan hangus setelah dipakai.
        </p>
      </div>
      <div className="flex items-start justify-between gap-3 rounded-xl border border-fg/10 bg-black/40 p-3 font-mono text-xs text-emerald-300">
        <code className="break-all">{command}</code>
        <CopyButton text={command} />
      </div>
      <details className="rounded-xl border border-fg/10 p-3">
        <summary className="flex cursor-pointer items-center gap-2 text-muted">
          <KeyRound className="h-4 w-4" />
          Token node (untuk pemasangan manual)
        </summary>
        <div className="mt-3 flex items-center justify-between gap-3">
          <code className="break-all font-mono text-xs">{token}</code>
          <CopyButton text={token} />
        </div>
      </details>
      <p className="rounded-lg border border-amber-400/30 bg-amber-400/10 px-3 py-2 text-xs text-amber-300">
        Token hanya tampil sekali. Jika hilang, buat perintah pasang baru dari halaman Node (token lama langsung tidak berlaku).
      </p>
    </div>
  );
}
__KV_EOF__

emit 'apps/web/components/reinstall-button.tsx' <<'__KV_EOF__'
"use client";
import { RotateCw } from "lucide-react";
import * as React from "react";
import { api } from "@/lib/client";
import { Button } from "./ui/button";
import { useToast } from "./ui/toast";

/** Dua langkah: klik pertama meminta konfirmasi, klik kedua benar-benar menjalankan install ulang. */
export function ReinstallButton({ serverId, disabled, onDone }: { serverId: string; disabled?: boolean; onDone?: () => void }) {
  const toast = useToast();
  const [armed, setArmed] = React.useState(false);
  const [busy, setBusy] = React.useState(false);
  React.useEffect(() => {
    if (!armed) return;
    const t = setTimeout(() => setArmed(false), 4000);
    return () => clearTimeout(t);
  }, [armed]);
  const go = async () => {
    if (!armed) {
      setArmed(true);
      return;
    }
    setBusy(true);
    try {
      await api(`/api/servers/${serverId}/reinstall`, { method: "POST" });
      toast.success("Install ulang dimulai");
      setArmed(false);
      onDone?.();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal memulai install ulang");
    } finally {
      setBusy(false);
    }
  };
  return (
    <Button variant={armed ? "danger" : "outline"} size="md" disabled={disabled} loading={busy} onClick={go} aria-label="Install ulang" title="Install ulang server (file dihapus)">
      <RotateCw className="h-4 w-4" aria-hidden />{armed ? "Klik lagi untuk konfirmasi" : "Install ulang"}
    </Button>
  );
}
__KV_EOF__

emit 'apps/web/components/suspend-button.tsx' <<'__KV_EOF__'
"use client";
import { Ban, ShieldCheck } from "lucide-react";
import * as React from "react";
import { api } from "@/lib/client";
import { Button } from "./ui/button";
import { useToast } from "./ui/toast";

/** Khusus admin: tangguhkan server (dimatikan dan tidak bisa dinyalakan pengguna) atau aktifkan kembali. */
export function SuspendButton({ serverId, suspended, compact, onDone }: { serverId: string; suspended: boolean; compact?: boolean; onDone?: () => void }) {
  const toast = useToast();
  const [busy, setBusy] = React.useState(false);
  const toggle = async () => {
    setBusy(true);
    try {
      await api(`/api/admin/servers/${serverId}/suspend`, { method: "POST", body: { suspended: !suspended } });
      toast.success(suspended ? "Server diaktifkan kembali" : "Server ditangguhkan");
      onDone?.();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal mengubah status server");
    } finally {
      setBusy(false);
    }
  };
  const label = suspended ? "Aktifkan" : "Tangguhkan";
  return (
    <Button variant={suspended ? "outline" : "danger"} size={compact ? "sm" : "md"} loading={busy} onClick={toggle} aria-label={`${label} server`} title={`${label} server`}>
      {suspended ? <ShieldCheck className="h-4 w-4" aria-hidden /> : <Ban className="h-4 w-4" aria-hidden />}{label}
    </Button>
  );
}
__KV_EOF__

emit 'apps/web/components/tilt-card.tsx' <<'__KV_EOF__'
"use client";
import { motion, useMotionValue, useReducedMotion, useSpring, useTransform } from "framer-motion";
import * as React from "react";
import { cn } from "@/lib/utils";

/** Kartu 3D: miring mengikuti kursor. Hanya untuk mouse; layar sentuh dan reduced-motion tampil datar. */
export function TiltCard({ className, children }: { className?: string; children: React.ReactNode }) {
  const reduce = useReducedMotion();
  const px = useMotionValue(0.5);
  const py = useMotionValue(0.5);
  const rx = useSpring(useTransform(py, [0, 1], [6, -6]), { stiffness: 220, damping: 22 });
  const ry = useSpring(useTransform(px, [0, 1], [-6, 6]), { stiffness: 220, damping: 22 });
  if (reduce) return <div className={cn("h-full", className)}>{children}</div>;
  const onMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (e.pointerType !== "mouse") return;
    const r = e.currentTarget.getBoundingClientRect();
    px.set((e.clientX - r.left) / r.width);
    py.set((e.clientY - r.top) / r.height);
  };
  const onLeave = () => {
    px.set(0.5);
    py.set(0.5);
  };
  return (
    <motion.div style={{ rotateX: rx, rotateY: ry, transformPerspective: 900 }} onPointerMove={onMove} onPointerLeave={onLeave} className={cn("h-full", className)}>
      {children}
    </motion.div>
  );
}
__KV_EOF__

emit 'apps/web/app/apple-icon.tsx' <<'__KV_EOF__'
import { ImageResponse } from "next/og";

export const size = { width: 180, height: 180 };
export const contentType = "image/png";

/** Ikon layar utama iOS/Android (PNG). Logo heksagon >_ yang sama dengan favicon. */
export default function AppleIcon() {
  return new ImageResponse(
    (
      <div style={{ width: "100%", height: "100%", display: "flex", alignItems: "center", justifyContent: "center", background: "#090a0d" }}>
        <svg width="132" height="132" viewBox="0 0 48 48" fill="none">
          <polygon points="24,6 39,14.5 39,33.5 24,42 9,33.5 9,14.5" stroke="#eceef2" strokeWidth="2" fill="#090a0d" />
          <path d="M16 19 L22.5 24 L16 29" stroke="#00f0ff" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" />
          <path d="M25 30 H33" stroke="#eceef2" strokeWidth="3" strokeLinecap="round" />
        </svg>
      </div>
    ),
    size,
  );
}
__KV_EOF__

emit 'apps/web/app/icon.svg' <<'__KV_EOF__'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" fill="none">
  <rect width="48" height="48" rx="11" fill="#090a0d"/>
  <polygon points="24,6 39,14.5 39,33.5 24,42 9,33.5 9,14.5" stroke="#eceef2" stroke-width="2" fill="#090a0d"/>
  <path d="M16 19 L22.5 24 L16 29" stroke="#00f0ff" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M25 30 H33" stroke="#eceef2" stroke-width="3" stroke-linecap="round"/>
</svg>
__KV_EOF__

emit 'apps/web/app/manifest.ts' <<'__KV_EOF__'
import type { MetadataRoute } from "next";

export default function manifest(): MetadataRoute.Manifest {
  return {
    name: "Kenverse Server Container",
    short_name: "Kenverse",
    description: "Panel pengelolaan container server game dan bot.",
    start_url: "/dashboard",
    display: "standalone",
    background_color: "#090a0d",
    theme_color: "#090a0d",
    icons: [{ src: "/icon.svg", sizes: "any", type: "image/svg+xml" }],
  };
}
__KV_EOF__

emit 'apps/web/app/api/admin/nests/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { z } from "zod";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";

export const dynamic = "force-dynamic";

const nestBody = z.object({
  name: z.string().trim().min(2, "minimal 2 karakter").max(60),
  description: z.string().trim().max(300).nullable().optional(),
  author: z.string().trim().max(120).nullable().optional(),
});

export const GET = route({ auth: "admin" }, async () => {
  const nests = await prisma.nest.findMany({ orderBy: { name: "asc" }, include: { _count: { select: { eggs: true } } } });
  return { nests };
});

export const POST = route({ auth: "admin", body: nestBody }, async ({ body, user, req, ip }) => {
  try {
    const n = await prisma.nest.create({ data: { name: body.name, description: body.description || null, author: body.author || null } });
    await audit({ user, ip, req }, "nest.create", "nest", n.id, { name: n.name });
    return { nest: n };
  } catch (e) {
    throw mapDbError(e);
  }
});
__KV_EOF__

emit 'apps/web/app/api/admin/nests/[id]/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";

export const dynamic = "force-dynamic";

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id, "Nest");
  if ((await prisma.egg.count({ where: { nestId: id } })) > 0) throw new HttpError(409, "Nest masih berisi egg. Pindahkan atau hapus egg-nya dulu.", "in_use");
  await prisma.nest.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "nest.delete", "nest", id);
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/admin/eggs/[id]/export/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { HttpError, route, uuid } from "@/lib/http";
import { eggToPtdl } from "@/lib/ptdl";

export const dynamic = "force-dynamic";

// Ekspor egg ke JSON PTDL_v2 (bisa diimpor ulang di Pterodactyl maupun kenverse).
export const GET = route({ auth: "admin" }, async ({ params }) => {
  const id = uuid(params.id, "Egg");
  const egg = await prisma.egg.findUnique({ where: { id }, include: { variables: { orderBy: { name: "asc" } } } });
  if (!egg) throw new HttpError(404, "Egg tidak ditemukan", "not_found");
  return eggToPtdl(egg);
});
__KV_EOF__

emit 'apps/web/app/api/admin/eggs/import/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { z } from "zod";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route } from "@/lib/http";
import { ptdlToEgg } from "@/lib/ptdl";
import { eggBodySchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

// Impor egg format Pterodactyl (PTDL_v1/v2). JSON dikirim apa adanya lalu divalidasi di sini.
const importBody = z.object({ nestId: z.string().uuid().nullable().optional(), ptdl: z.unknown() });

export const POST = route({ auth: "admin", body: importBody }, async ({ body, user, req, ip }) => {
  let draft;
  try {
    draft = ptdlToEgg(body.ptdl);
  } catch (e) {
    throw new HttpError(400, e instanceof Error ? e.message : "JSON bukan format egg Pterodactyl", "bad_ptdl");
  }
  const parsed = eggBodySchema.safeParse({ ...draft, nestId: body.nestId ?? null });
  if (!parsed.success) {
    const issue = parsed.error.issues[0];
    const where = issue?.path.length ? ` (${issue.path.join(".")})` : "";
    throw new HttpError(400, `Egg tidak valid: ${issue?.message ?? "periksa isi JSON"}${where}`, "invalid");
  }
  const { variables, ...egg } = parsed.data;
  try {
    const e = await prisma.egg.create({
      data: {
        ...egg,
        installImage: egg.installImage || null,
        variables: { create: variables.map((v) => ({ ...v, rules: v.rules as object })) },
      },
    });
    await audit({ user, ip, req }, "egg.import", "egg", e.id, { name: e.name, format: "PTDL_v2", variables: variables.length });
    return { egg: { id: e.id, name: e.name } };
  } catch (e) {
    throw mapDbError(e);
  }
});
__KV_EOF__

emit 'apps/web/app/api/admin/servers/[id]/suspend/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { route } from "@/lib/http";
import { isNodeOnline, rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const body = z.object({ suspended: z.boolean() });

/** Admin: tangguhkan (matikan server dan blokir start) atau aktifkan kembali. */
export const POST = route({ auth: "admin", body }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  await prisma.server.update({ where: { id: s.id }, data: { suspended: body.suspended } });
  let stopped = false;
  if (body.suspended && (await isNodeOnline(s.nodeId))) {
    try {
      await rpc(s.nodeId, "server.power", { serverId: s.id, action: "stop" });
      stopped = true;
    } catch {
      stopped = false;
    }
  }
  await audit({ user, ip, req }, body.suspended ? "server.suspend" : "server.unsuspend", "server", s.id, { name: s.name });
  return { ok: true, stopped };
});
__KV_EOF__

emit 'apps/web/app/api/api-keys/route.ts' <<'__KV_EOF__'
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { CATALOG, validatePermissions, type KeyKind } from "@/lib/apikey-core";
import { createApiKey } from "@/lib/apikeys";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";

export const dynamic = "force-dynamic";

const MAX_ACTIVE = 20;

// Daftar API key milik akun yang sedang login (hanya yang belum dicabut).
export const GET = route({}, async ({ user }) => {
  const keys = await prisma.apiKey.findMany({
    where: { userId: user!.id, revokedAt: null },
    orderBy: { createdAt: "desc" },
    select: { id: true, name: true, kind: true, prefix: true, permissions: true, createdAt: true, lastUsedAt: true },
  });
  return { keys, catalog: CATALOG, isAdmin: user!.role === "ADMIN" };
});

const body = z.object({
  name: z.string().trim().min(1, "wajib diisi").max(60),
  kind: z.enum(["PLTA", "PLTC"]),
  permissions: z.record(z.string(), z.string()).default({}),
});

// Token asli hanya dikembalikan di sini, sekali. Setelah itu tidak bisa dilihat lagi.
export const POST = route({ body, limit: { key: "apikey-create", max: 20, windowSec: 300 } }, async ({ body, user, req, ip }) => {
  if (body.kind === "PLTA" && user!.role !== "ADMIN") {
    throw new HttpError(403, "Hanya admin yang bisa membuat API key PLTA", "forbidden");
  }
  const v = validatePermissions(body.kind as KeyKind, body.permissions);
  if (!v.ok) throw new HttpError(400, v.message, "validation");
  const active = await prisma.apiKey.count({ where: { userId: user!.id, revokedAt: null } });
  if (active >= MAX_ACTIVE) throw new HttpError(409, `Maksimal ${MAX_ACTIVE} API key aktif. Cabut yang tidak dipakai.`, "limit");

  const { token, row } = await createApiKey(user!.id, body.name, body.kind as KeyKind, v.perms);
  await audit({ user, ip, req }, "apikey.create", "apikey", row.id, { name: row.name, kind: row.kind });
  return {
    key: { id: row.id, name: row.name, kind: row.kind, prefix: row.prefix, permissions: v.perms, createdAt: row.createdAt, lastUsedAt: null },
    token,
  };
});
__KV_EOF__

emit 'apps/web/app/api/api-keys/[id]/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route, uuid } from "@/lib/http";

export const dynamic = "force-dynamic";

// Cabut API key milik sendiri. Key yang dicabut langsung tidak bisa dipakai lagi.
export const DELETE = route({}, async ({ params, user, req, ip }) => {
  const id = uuid(params.id, "API key");
  const r = await prisma.apiKey.updateMany({ where: { id, userId: user!.id, revokedAt: null }, data: { revokedAt: new Date() } });
  if (r.count === 0) throw new HttpError(404, "API key tidak ditemukan", "not_found");
  await audit({ user, ip, req }, "apikey.revoke", "apikey", id);
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/application/[...path]/route.ts' <<'__KV_EOF__'
import { papiHandle } from "@/lib/papi";
import { APPLICATION_ROUTES } from "@/lib/papi-application";

export const dynamic = "force-dynamic";

// API kompatibel Pterodactyl (Application API), autentikasi: Bearer API key kenverse_... jenis PLTA.
// Lihat docs/API.md. Batas per IP dan per key ada di papiHandle dan authenticateApiKey.
const handler = (req: Request) => papiHandle(req, "application", APPLICATION_ROUTES);

export const GET = handler;
export const POST = handler;
export const DELETE = handler;
__KV_EOF__

emit 'apps/web/app/api/client/[...path]/route.ts' <<'__KV_EOF__'
import { papiHandle } from "@/lib/papi";
import { CLIENT_ROUTES } from "@/lib/papi-client";

export const dynamic = "force-dynamic";

// API kompatibel Pterodactyl (Client API), autentikasi: Bearer API key kenverse_... jenis PLTC.
// Hanya server milik pemilik key. Lihat docs/API.md.
const handler = (req: Request) => papiHandle(req, "client", CLIENT_ROUTES);

export const GET = handler;
export const POST = handler;
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/files/jobs/[jobId]/route.ts' <<'__KV_EOF__'
import { audit } from "@/lib/audit";
import { mapNodeError } from "@/lib/errors";
import { route, HttpError } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const JOB_ID = /^[a-f0-9]{24}$/;

function jobIdOf(params: Record<string, string>): string {
  if (!JOB_ID.test(params.jobId ?? "")) throw new HttpError(400, "ID operasi tidak valid", "invalid");
  return params.jobId;
}

// Status job ekstrak (dipolling oleh panel).
export const GET = route({}, async ({ params, user }) => {
  const s = await getServerFor(user!, params.id);
  const st = await rpc<Record<string, unknown> & { code?: string }>(s.nodeId, "fs.job", { serverId: s.id, jobId: jobIdOf(params) }, 5000);
  if (st.code) return { ...st, message: mapNodeError(st.code).message };
  return st;
});

// Batalkan job yang masih berjalan.
export const DELETE = route({}, async ({ params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  await rpc(s.nodeId, "fs.jobCancel", { serverId: s.id, jobId: jobIdOf(params) }, 5000);
  await audit({ user, ip, req }, "server.file.extract.cancel", "server", s.id, { jobId: params.jobId });
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/api/servers/[id]/reinstall/route.ts' <<'__KV_EOF__'
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { buildDaemonConfig, getServerFor, serverInclude } from "@/lib/servers";

export const dynamic = "force-dynamic";

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/**
 * Install ulang: hapus container dan file server di daemon, lalu buat ulang dari konfigurasi di database.
 * Hanya memakai RPC yang sudah ada (server.delete dan server.create), jadi daemon di node tidak perlu diperbarui.
 */
export const POST = route({}, async ({ params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  if (s.suspended) throw new HttpError(403, "Server ditangguhkan admin. Aktifkan dulu sebelum install ulang.", "suspended");
  const fresh = await prisma.server.findUniqueOrThrow({ where: { id: s.id }, include: serverInclude });
  const cfg = buildDaemonConfig(fresh);
  await rpc(s.nodeId, "server.delete", { serverId: s.id });
  // daemon menghapus container dan file secara async, jadi create dicoba ulang sampai server lama benar-benar hilang
  let lastErr: unknown = null;
  for (let attempt = 0; attempt < 40; attempt++) {
    await sleep(1000);
    try {
      await rpc(s.nodeId, "server.create", cfg);
      lastErr = null;
      break;
    } catch (e) {
      lastErr = e;
      if (!(e instanceof Error && /sudah ada/i.test(e.message))) break;
    }
  }
  if (lastErr) {
    const why = lastErr instanceof Error ? lastErr.message : "error tidak diketahui";
    throw new HttpError(502, `Install ulang gagal di node: ${why}. Coba install ulang lagi.`, "reinstall_failed");
  }
  await audit({ user, ip, req }, "server.reinstall", "server", s.id, { name: s.name });
  return { ok: true };
});
__KV_EOF__

emit 'apps/web/app/(app)/admin/users/new/page.tsx' <<'__KV_EOF__'
"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Field, Input, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";

export default function Page() {
  const toast = useToast();
  const router = useRouter();
  const [f, setF] = React.useState({ email: "", username: "", password: "", role: "USER" as "ADMIN" | "USER" });
  const [busy, setBusy] = React.useState(false);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      await api("/api/admin/users", { method: "POST", body: f });
      toast.success("Pengguna dibuat");
      router.push("/admin/users");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
      setBusy(false);
    }
  };

  return (
    <FormPage title="Pengguna baru" subtitle="Buat akun admin atau pelanggan." back={{ href: "/admin/users", label: "Kembali ke daftar pengguna" }}>
      <form onSubmit={submit} className="space-y-8">
        <Section title="Akun">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Email"><Input type="email" autoFocus required value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></Field>
            <Field label="Username"><Input required value={f.username} onChange={(e) => setF({ ...f, username: e.target.value })} /></Field>
            <Field label="Password" hint="Minimal 12 karakter"><Input type="password" required autoComplete="new-password" value={f.password} onChange={(e) => setF({ ...f, password: e.target.value })} /></Field>
            <Field label="Role"><Select value={f.role} onChange={(e) => setF({ ...f, role: e.target.value as "ADMIN" | "USER" })}><option value="USER">Pelanggan</option><option value="ADMIN">Admin</option></Select></Field>
          </div>
        </Section>
        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/users")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Buat pengguna</Button>
        </div>
      </form>
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/users/[id]/edit/page.tsx' <<'__KV_EOF__'
"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Checkbox, Field, Input, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface U { id: string; username: string; email: string; role: "ADMIN" | "USER" }

export default function Page({ params }: { params: { id: string } }) {
  const toast = useToast();
  const router = useRouter();
  const users = useApi<{ users: U[] }>("/api/admin/users");
  const u = users.data?.users.find((x) => x.id === params.id);
  const [f, setF] = React.useState<{ role: "ADMIN" | "USER"; password: string; resetTotp: boolean; unlock: boolean } | null>(null);
  const [busy, setBusy] = React.useState(false);

  // Isi form sekali saat data pengguna tiba.
  React.useEffect(() => {
    if (u && !f) setF({ role: u.role, password: "", resetTotp: false, unlock: false });
  }, [u, f]);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!f) return;
    setBusy(true);
    try {
      await api(`/api/admin/users/${params.id}`, {
        method: "PATCH",
        body: { role: f.role, ...(f.password ? { password: f.password } : {}), ...(f.resetTotp ? { resetTotp: true } : {}), ...(f.unlock ? { unlock: true } : {}) },
      });
      toast.success("Pengguna diperbarui");
      router.push("/admin/users");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
      setBusy(false);
    }
  };

  return (
    <FormPage title={u ? `Edit ${u.username}` : "Edit pengguna"} subtitle={u?.email} back={{ href: "/admin/users", label: "Kembali ke daftar pengguna" }}>
      {!u || !f ? (
        <p className="text-sm text-muted">{users.loading ? "Memuat…" : "Pengguna tidak ditemukan."}</p>
      ) : (
        <form onSubmit={submit} className="space-y-8">
          <Section title="Peran & akses">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="Role"><Select value={f.role} onChange={(e) => setF({ ...f, role: e.target.value as "ADMIN" | "USER" })}><option value="USER">Pelanggan</option><option value="ADMIN">Admin</option></Select></Field>
            </div>
          </Section>
          <Section title="Keamanan" hint="Kosongkan password bila tidak diubah. Mengganti password mencabut semua sesi pengguna ini.">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="Password baru"><Input type="password" autoComplete="new-password" value={f.password} onChange={(e) => setF({ ...f, password: e.target.value })} /></Field>
            </div>
            <div className="space-y-3 pt-2">
              <Checkbox label="Reset 2FA" checked={f.resetTotp} onChange={(e) => setF({ ...f, resetTotp: e.target.checked })} />
              <Checkbox label="Buka kunci akun" checked={f.unlock} onChange={(e) => setF({ ...f, unlock: e.target.checked })} />
            </div>
          </Section>
          <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
            <Button variant="ghost" onClick={() => router.push("/admin/users")}>Batal</Button>
            <Button type="submit" variant="primary" loading={busy}>Simpan perubahan</Button>
          </div>
        </form>
      )}
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/locations/new/page.tsx' <<'__KV_EOF__'
"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Field, Input } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";

export default function Page() {
  const toast = useToast();
  const router = useRouter();
  const [f, setF] = React.useState({ short: "", description: "" });
  const [busy, setBusy] = React.useState(false);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      await api("/api/admin/locations", { method: "POST", body: { short: f.short, description: f.description || null } });
      toast.success("Lokasi dibuat");
      router.push("/admin/locations");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
      setBusy(false);
    }
  };

  return (
    <FormPage title="Lokasi baru" subtitle="Lokasi mengelompokkan node. Gunakan kode singkat yang mudah dibaca, mis. id-jkt." back={{ href: "/admin/locations", label: "Kembali ke daftar lokasi" }}>
      <form onSubmit={submit} className="space-y-6">
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
          <Field label="Kode singkat" hint="Huruf kecil, angka, dan strip" className="sm:col-span-1">
            <Input required autoFocus value={f.short} onChange={(e) => setF({ ...f, short: e.target.value })} placeholder="id-jkt" pattern="[a-z0-9][a-z0-9-]{1,31}" />
          </Field>
          <Field label="Deskripsi" className="sm:col-span-1">
            <Input value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} placeholder="Jakarta, Indonesia" />
          </Field>
        </div>
        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/locations")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Simpan lokasi</Button>
        </div>
      </form>
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/nodes/node-form.tsx' <<'__KV_EOF__'
"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { NodeInstallPanel } from "@/components/node-install-panel";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface NodeRow {
  id: string;
  name: string;
  description: string | null;
  locationId: string;
  memoryMb: number;
  memoryOverallocate: number;
  diskMb: number;
  diskOverallocate: number;
  uploadLimitMb: number;
}

const EMPTY = { name: "", description: "", locationId: "", memoryMb: 4096, memoryOverallocate: 0, diskMb: 40960, diskOverallocate: 0, uploadLimitMb: 95 };
type FormValues = typeof EMPTY;

/** Form node: dipakai untuk halaman "Node baru" dan "Edit node". */
export function NodeForm({ mode, id }: { mode: "create" | "edit"; id?: string }) {
  const toast = useToast();
  const router = useRouter();
  const locs = useApi<{ locations: { id: string; short: string }[] }>("/api/admin/locations");
  const nodes = useApi<{ nodes: NodeRow[] }>(mode === "edit" ? "/api/admin/nodes" : null);
  const [v, setV] = React.useState<FormValues>(EMPTY);
  const [ready, setReady] = React.useState(mode === "create");
  const [busy, setBusy] = React.useState(false);
  const [created, setCreated] = React.useState<null | { name: string; token: string; command: string; mins: number }>(null);

  // Mode edit: isi form sekali saat data node tiba (tidak menimpa ketikan pengguna).
  React.useEffect(() => {
    if (mode !== "edit" || ready || !nodes.data) return;
    const n = nodes.data.nodes.find((x) => x.id === id);
    if (!n) return;
    setV({ name: n.name, description: n.description ?? "", locationId: n.locationId, memoryMb: n.memoryMb, memoryOverallocate: n.memoryOverallocate, diskMb: n.diskMb, diskOverallocate: n.diskOverallocate, uploadLimitMb: n.uploadLimitMb });
    setReady(true);
  }, [mode, id, nodes.data, ready]);

  // Mode buat: pilih lokasi pertama secara otomatis bila belum dipilih.
  React.useEffect(() => {
    if (mode !== "create" || v.locationId || !locs.data?.locations[0]) return;
    setV((x) => ({ ...x, locationId: locs.data!.locations[0].id }));
  }, [mode, v.locationId, locs.data]);

  const set = <K extends keyof FormValues>(k: K, val: FormValues[K]) => setV((x) => ({ ...x, [k]: val }));

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      const body = { ...v, description: v.description || null };
      if (mode === "edit") {
        await api(`/api/admin/nodes/${id}`, { method: "PATCH", body });
        toast.success("Node diperbarui");
        router.push("/admin/nodes");
        return;
      }
      const r = await api<{ node: { name: string }; token: string; installCommand: string; expiresInSec: number }>("/api/admin/nodes", { method: "POST", body });
      toast.success("Node dibuat. Jalankan perintah pemasangan di VPS node.");
      setCreated({ name: r.node.name, token: r.token, command: r.installCommand, mins: Math.round(r.expiresInSec / 60) });
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal menyimpan node");
    } finally {
      setBusy(false);
    }
  };

  if (created) {
    return (
      <FormPage title="Node dibuat" back={{ href: "/admin/nodes", label: "Kembali ke daftar node" }}>
        <NodeInstallPanel {...created} />
        <div className="mt-6 flex flex-wrap gap-2">
          <Button variant="primary" onClick={() => router.push("/admin/nodes")}>Selesai</Button>
        </div>
      </FormPage>
    );
  }

  const loading = mode === "edit" && !ready;
  return (
    <FormPage
      title={mode === "edit" ? "Edit node" : "Node baru"}
      subtitle="Node adalah VPS tempat container server berjalan. Setelah dibuat, jalankan perintah pemasangan di VPS tersebut."
      back={{ href: "/admin/nodes", label: "Kembali ke daftar node" }}
      aside={
        <Card className="space-y-2 p-5 text-sm text-muted">
          <div className="font-display font-semibold text-fg">Panduan singkat</div>
          <p>RAM dan disk di sini adalah kapasitas yang boleh dialokasikan ke server pelanggan.</p>
          <p>Overalokasi (%) membuat panel menerima lebih banyak server daripada kapasitas fisik. Pakai dengan hati-hati.</p>
          <p>Batas unggah maksimal 95 MB karena Cloudflare membatasi 100 MB per request.</p>
        </Card>
      }
    >
      {loading ? (
        <p className="text-sm text-muted">Memuat data node…</p>
      ) : (
        <form onSubmit={submit} className="space-y-8">
          <Section title="Identitas" hint="Nama tampil di panel dan dipakai saat memilih node untuk server baru.">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="Nama" className="sm:col-span-2">
                <Input required autoFocus value={v.name} onChange={(e) => set("name", e.target.value)} placeholder="node-jkt-1" />
              </Field>
              <Field label="Lokasi">
                <Select required value={v.locationId} onChange={(e) => set("locationId", e.target.value)}>
                  <option value="">— pilih lokasi —</option>
                  {locs.data?.locations.map((l) => <option key={l.id} value={l.id}>{l.short}</option>)}
                </Select>
              </Field>
              <Field label="Deskripsi (opsional)">
                <Input value={v.description} onChange={(e) => set("description", e.target.value)} placeholder="VPS 4 GB Jakarta" />
              </Field>
            </div>
          </Section>

          <Section title="Kapasitas" hint="Nilai dalam MB. Overalokasi dalam persen (0 = tanpa overalokasi).">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="RAM total (MB)"><Input type="number" min={128} required value={v.memoryMb} onChange={(e) => set("memoryMb", Number(e.target.value))} /></Field>
              <Field label="Overalokasi RAM (%)"><Input type="number" min={0} max={500} value={v.memoryOverallocate} onChange={(e) => set("memoryOverallocate", Number(e.target.value))} /></Field>
              <Field label="Disk total (MB)"><Input type="number" min={512} required value={v.diskMb} onChange={(e) => set("diskMb", Number(e.target.value))} /></Field>
              <Field label="Overalokasi disk (%)"><Input type="number" min={0} max={500} value={v.diskOverallocate} onChange={(e) => set("diskOverallocate", Number(e.target.value))} /></Field>
              <Field label="Batas unggah (MB)" hint="Maks 95 (batas Cloudflare 100 MB)" className="sm:col-span-2">
                <Input type="number" min={1} max={95} value={v.uploadLimitMb} onChange={(e) => set("uploadLimitMb", Number(e.target.value))} />
              </Field>
            </div>
          </Section>

          <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
            <Button variant="ghost" onClick={() => router.push("/admin/nodes")}>Batal</Button>
            <Button type="submit" variant="primary" loading={busy}>{mode === "edit" ? "Simpan perubahan" : "Buat node"}</Button>
          </div>
        </form>
      )}
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/nodes/new/page.tsx' <<'__KV_EOF__'
import { NodeForm } from "../node-form";

export const metadata = { title: "Node baru" };

export default function Page() {
  return <NodeForm mode="create" />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/nodes/[id]/edit/page.tsx' <<'__KV_EOF__'
import { NodeForm } from "../../node-form";

export const metadata = { title: "Edit node" };

export default function Page({ params }: { params: { id: string } }) {
  return <NodeForm mode="edit" id={params.id} />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/nodes/[id]/install/install-view.tsx' <<'__KV_EOF__'
"use client";
import * as React from "react";
import { FormPage } from "@/components/form-page";
import { NodeInstallPanel } from "@/components/node-install-panel";
import { Button } from "@/components/ui/button";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

/** Halaman "Perintah pasang": membuat token baru untuk node yang sudah ada. */
export function NodeInstallView({ id }: { id: string }) {
  const toast = useToast();
  const nodes = useApi<{ nodes: { id: string; name: string }[] }>("/api/admin/nodes");
  const name = nodes.data?.nodes.find((n) => n.id === id)?.name ?? "";
  const [out, setOut] = React.useState<null | { name: string; token: string; command: string; mins: number }>(null);
  const [busy, setBusy] = React.useState(false);

  const make = async () => {
    setBusy(true);
    try {
      const r = await api<{ token: string; installCommand: string; expiresInSec: number }>(`/api/admin/nodes/${id}/token`, { method: "POST" });
      setOut({ name, token: r.token, command: r.installCommand, mins: Math.round(r.expiresInSec / 60) });
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal membuat token");
    } finally {
      setBusy(false);
    }
  };

  return (
    <FormPage title="Perintah pasang" subtitle="Buat perintah pemasangan baru untuk VPS node ini. Token lama otomatis tidak berlaku." back={{ href: "/admin/nodes", label: "Kembali ke daftar node" }}>
      {out ? (
        <NodeInstallPanel {...out} />
      ) : (
        <div className="space-y-4 text-sm text-muted">
          <p>Perintah ini akan membuat token sekali pakai (berlaku 15 menit). Token asli tidak disimpan di panel dan tidak tampil lagi setelah halaman ini ditinggalkan.</p>
          <Button variant="primary" loading={busy} onClick={() => void make()}>Buat perintah pasang</Button>
        </div>
      )}
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/nodes/[id]/install/page.tsx' <<'__KV_EOF__'
import { NodeInstallView } from "./install-view";

export const metadata = { title: "Perintah pasang node" };

export default function Page({ params }: { params: { id: string } }) {
  return <NodeInstallView id={params.id} />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/nodes/[id]/ports/page.tsx' <<'__KV_EOF__'
import { PortsView } from "./ports-view";

export const metadata = { title: "Port node" };

export default function Page({ params }: { params: { id: string } }) {
  return <PortsView id={params.id} />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/nodes/[id]/ports/ports-view.tsx' <<'__KV_EOF__'
"use client";
import { Plus, Trash2 } from "lucide-react";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface Alloc { id: string; ip: string; port: number; alias: string | null; server: { id: string; name: string } | null }

/** Halaman port node: tambah rentang port dan hapus port yang belum dipakai. */
export function PortsView({ id }: { id: string }) {
  const toast = useToast();
  const nodes = useApi<{ nodes: { id: string; name: string }[] }>("/api/admin/nodes");
  const list = useApi<{ allocations: Alloc[] }>(`/api/admin/nodes/${id}/allocations`);
  const name = nodes.data?.nodes.find((n) => n.id === id)?.name ?? "";
  const [f, setF] = React.useState({ ip: "0.0.0.0", portStart: 25565, portEnd: 25574, alias: "" });
  const [busy, setBusy] = React.useState(false);

  const add = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      const r = await api<{ created: number }>(`/api/admin/nodes/${id}/allocations`, { method: "POST", body: { ...f, alias: f.alias || null } });
      toast.success(`${r.created} port ditambahkan`);
      void list.reload();
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
    } finally {
      setBusy(false);
    }
  };

  const remove = async (a: Alloc) => {
    try {
      await api(`/api/admin/allocations/${a.id}`, { method: "DELETE" });
      void list.reload();
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
    }
  };

  return (
    <FormPage title={`Port node ${name}`} subtitle="Port yang tersedia untuk server pelanggan. Port yang sudah dipakai server tidak bisa dihapus." back={{ href: "/admin/nodes", label: "Kembali ke daftar node" }}>
      <div className="space-y-8">
        <form onSubmit={add}>
          <Section title="Tambah rentang port">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
              <Field label="IP bind"><Input value={f.ip} onChange={(e) => setF({ ...f, ip: e.target.value })} /></Field>
              <Field label="Port awal"><Input type="number" value={f.portStart} onChange={(e) => setF({ ...f, portStart: Number(e.target.value) })} /></Field>
              <Field label="Port akhir"><Input type="number" value={f.portEnd} onChange={(e) => setF({ ...f, portEnd: Number(e.target.value) })} /></Field>
              <Field label="Alias publik" hint="IP/domain untuk pelanggan"><Input value={f.alias} onChange={(e) => setF({ ...f, alias: e.target.value })} placeholder="play.contoh.com" /></Field>
            </div>
            <div className="pt-2"><Button type="submit" variant="primary" loading={busy}><Plus className="h-4 w-4" />Tambah rentang</Button></div>
          </Section>
        </form>

        <Section title={`Daftar port (${list.data?.allocations.length ?? 0})`}>
          <Card className="overflow-x-auto">
            <table className="w-full min-w-[520px] text-sm">
              <thead className="text-left text-xs uppercase tracking-wide text-muted">
                <tr><th className="p-3">IP</th><th className="p-3">Port</th><th className="p-3">Alias</th><th className="p-3">Status</th><th className="p-3" /></tr>
              </thead>
              <tbody>
                {list.data?.allocations.map((a) => (
                  <tr key={a.id} className="border-t border-fg/5">
                    <td className="p-3 font-mono text-xs">{a.ip}</td>
                    <td className="p-3 font-mono text-xs">{a.port}</td>
                    <td className="p-3 text-xs text-muted">{a.alias ?? "—"}</td>
                    <td className="p-3 text-xs">{a.server ? <span>dipakai · {a.server.name}</span> : <span className="text-emerald-400">bebas</span>}</td>
                    <td className="p-3 text-right">
                      {!a.server && (
                        <button onClick={() => void remove(a)} aria-label={`Hapus port ${a.port}`} className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-red-400 hover:bg-red-500/10"><Trash2 className="h-3.5 w-3.5" /></button>
                      )}
                    </td>
                  </tr>
                ))}
                {list.data?.allocations.length === 0 && <tr><td colSpan={5} className="p-6 text-center text-muted">Belum ada port. Tambahkan rentang di atas.</td></tr>}
              </tbody>
            </table>
          </Card>
        </Section>
      </div>
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/eggs/egg-form.tsx' <<'__KV_EOF__'
"use client";
import { Plus, X } from "lucide-react";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Card, Skeleton } from "@/components/ui/card";
import { Checkbox, Field, Input, Select, Textarea } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface Var {
  name: string;
  description: string;
  envKey: string;
  defaultValue: string;
  rules: { type: string; required: boolean; min?: number; max?: number; regex?: string; options?: string[] };
  userViewable: boolean;
  userEditable: boolean;
}
interface EggDTO {
  id: string;
  name: string;
  description: string | null;
  author: string | null;
  nestId: string | null;
  dockerImage: string;
  startup: string;
  stopType: "COMMAND" | "SIGNAL";
  stopValue: string;
  startupDoneRegex: string | null;
  installImage: string | null;
  installScript: string | null;
  fileDenylist: string[];
  variables: (Omit<Var, "description"> & { description: string | null })[];
}

const blankVar = (): Var => ({ name: "", description: "", envKey: "", defaultValue: "", rules: { type: "string", required: false }, userViewable: true, userEditable: false });
const blank = () => ({
  name: "",
  description: "",
  author: "",
  nestId: "",
  dockerImage: "",
  startup: "",
  stopType: "COMMAND" as "COMMAND" | "SIGNAL",
  stopValue: "stop",
  startupDoneRegex: "",
  installImage: "",
  installScript: "",
  fileDenylist: "",
  variables: [] as Var[],
});
type FormValues = ReturnType<typeof blank>;

/** Form egg: dipakai untuk halaman "Egg baru" dan "Edit egg". */
export function EggForm({ mode, id }: { mode: "create" | "edit"; id?: string }) {
  const toast = useToast();
  const router = useRouter();
  const nests = useApi<{ nests: { id: string; name: string }[] }>("/api/admin/nests");
  const eggs = useApi<{ eggs: EggDTO[] }>(mode === "edit" ? "/api/admin/eggs" : null);
  const [v, setV] = React.useState<FormValues>(blank());
  const [ready, setReady] = React.useState(mode === "create");
  const [busy, setBusy] = React.useState(false);

  React.useEffect(() => {
    if (mode !== "edit" || ready || !eggs.data) return;
    const e = eggs.data.eggs.find((x) => x.id === id);
    if (!e) return;
    setV({
      name: e.name,
      description: e.description ?? "",
      author: e.author ?? "",
      nestId: e.nestId ?? "",
      dockerImage: e.dockerImage,
      startup: e.startup,
      stopType: e.stopType,
      stopValue: e.stopValue,
      startupDoneRegex: e.startupDoneRegex ?? "",
      installImage: e.installImage ?? "",
      installScript: e.installScript ?? "",
      fileDenylist: e.fileDenylist.join(", "),
      variables: e.variables.map((x) => ({ ...x, description: x.description ?? "", rules: { type: "string", required: false, ...(x.rules as object) } })),
    });
    setReady(true);
  }, [mode, id, eggs.data, ready]);

  const up = (patch: Partial<FormValues>) => setV((x) => ({ ...x, ...patch }));
  const upVar = (i: number, patch: Partial<Var>) => setV((x) => ({ ...x, variables: x.variables.map((y, j) => (j === i ? { ...y, ...patch } : y)) }));

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      const body = {
        name: v.name,
        description: v.description || null,
        author: v.author || null,
        nestId: v.nestId || null,
        dockerImage: v.dockerImage,
        startup: v.startup,
        stopType: v.stopType,
        stopValue: v.stopValue,
        startupDoneRegex: v.startupDoneRegex || null,
        installImage: v.installImage || null,
        installScript: v.installScript || null,
        fileDenylist: v.fileDenylist.split(",").map((s) => s.trim()).filter(Boolean),
        variables: v.variables.map((x) => ({
          ...x,
          description: x.description || null,
          rules: { ...x.rules, options: x.rules.type === "enum" ? x.rules.options ?? [] : undefined, regex: x.rules.regex || undefined },
        })),
      };
      await api(mode === "edit" ? `/api/admin/eggs/${id}` : "/api/admin/eggs", { method: mode === "edit" ? "PATCH" : "POST", body });
      toast.success("Egg disimpan");
      router.push("/admin/eggs");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal menyimpan egg");
      setBusy(false);
    }
  };

  if (mode === "edit" && !ready) {
    return <FormPage title="Edit egg" back={{ href: "/admin/eggs", label: "Kembali ke daftar egg" }}><Skeleton className="h-64" /></FormPage>;
  }

  return (
    <FormPage
      title={mode === "edit" ? `Edit egg: ${v.name}` : "Egg baru"}
      subtitle="Egg adalah template server: image Docker, perintah startup, dan variabel. Egg dikelompokkan dalam nest."
      back={{ href: "/admin/eggs", label: "Kembali ke daftar egg" }}
    >
      <form onSubmit={submit} className="space-y-8">
        <Section title="Identitas" hint="Nest menentukan pengelompokan egg, mis. Minecraft atau Bot WhatsApp.">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Nest">
              <Select value={v.nestId} onChange={(e) => up({ nestId: e.target.value })}>
                <option value="">Tanpa nest</option>
                {nests.data?.nests.map((n) => <option key={n.id} value={n.id}>{n.name}</option>)}
              </Select>
            </Field>
            <Field label="Nama egg"><Input required autoFocus value={v.name} onChange={(e) => up({ name: e.target.value })} placeholder="Paper 1.21" /></Field>
            <Field label="Author (opsional)"><Input value={v.author} onChange={(e) => up({ author: e.target.value })} placeholder="kenxzo" /></Field>
            <Field label="Deskripsi" className="sm:col-span-2"><Input value={v.description} onChange={(e) => up({ description: e.target.value })} /></Field>
          </div>
        </Section>

        <Section title="Runtime">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Image Docker" className="sm:col-span-2"><Input required value={v.dockerImage} onChange={(e) => up({ dockerImage: e.target.value })} placeholder="node:20-bookworm-slim" /></Field>
            <Field label="Startup command" hint="Pakai {{VARIABEL}}, mis. node {{MAIN_FILE}}. Nilai dikutip aman." className="sm:col-span-2">
              <Textarea required className="font-mono text-xs" value={v.startup} onChange={(e) => up({ startup: e.target.value })} />
            </Field>
            <Field label="Cara berhenti">
              <Select value={v.stopType} onChange={(e) => up({ stopType: e.target.value as "COMMAND" | "SIGNAL" })}>
                <option value="COMMAND">Perintah (stdin)</option>
                <option value="SIGNAL">Sinyal</option>
              </Select>
            </Field>
            <Field label={v.stopType === "COMMAND" ? "Perintah" : "Sinyal"}>
              <Input required value={v.stopValue} onChange={(e) => up({ stopValue: e.target.value })} placeholder={v.stopType === "COMMAND" ? "stop" : "SIGTERM"} />
            </Field>
            <Field label="Regex status RUNNING" hint="Kosong = langsung RUNNING setelah start" className="sm:col-span-2">
              <Input value={v.startupDoneRegex} onChange={(e) => up({ startupDoneRegex: e.target.value })} placeholder="\]: Done \(" />
            </Field>
          </div>
        </Section>

        <Section title="Instalasi" hint="Skrip sh yang dijalankan sekali di container instalasi saat server dibuat.">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Image instalasi"><Input value={v.installImage} onChange={(e) => up({ installImage: e.target.value })} placeholder="alpine:3.20" /></Field>
            <Field label="Path terlarang (koma)" hint="Glob relatif root server"><Input value={v.fileDenylist} onChange={(e) => up({ fileDenylist: e.target.value })} placeholder="*.key, .ssh" /></Field>
            <Field label="Skrip instalasi" className="sm:col-span-2"><Textarea className="min-h-[160px] font-mono text-xs" value={v.installScript} onChange={(e) => up({ installScript: e.target.value })} /></Field>
          </div>
        </Section>

        <Section title="Variabel" hint="Nilai yang bisa diatur saat membuat server. Aturan mengikuti format Pterodactyl saat diekspor.">
          <div className="space-y-3">
            {v.variables.map((x, i) => (
              <Card key={i} className="grid grid-cols-1 gap-3 p-4 sm:grid-cols-6">
                <Field label="Nama" className="sm:col-span-2"><Input value={x.name} onChange={(e) => upVar(i, { name: e.target.value })} /></Field>
                <Field label="ENV key" className="sm:col-span-2"><Input value={x.envKey} onChange={(e) => upVar(i, { envKey: e.target.value.toUpperCase() })} placeholder="MAIN_FILE" /></Field>
                <Field label="Default" className="sm:col-span-2"><Input value={x.defaultValue} onChange={(e) => upVar(i, { defaultValue: e.target.value })} /></Field>
                <Field label="Tipe">
                  <Select value={x.rules.type} onChange={(e) => upVar(i, { rules: { ...x.rules, type: e.target.value } })}>
                    <option value="string">string</option><option value="number">number</option><option value="boolean">boolean</option><option value="enum">enum</option>
                  </Select>
                </Field>
                <Field label={x.rules.type === "enum" ? "Opsi (koma)" : "Regex"} className="sm:col-span-3">
                  <Input
                    value={x.rules.type === "enum" ? (x.rules.options ?? []).join(",") : x.rules.regex ?? ""}
                    onChange={(e) => upVar(i, { rules: x.rules.type === "enum" ? { ...x.rules, options: e.target.value.split(",").map((s) => s.trim()).filter(Boolean) } : { ...x.rules, regex: e.target.value } })}
                  />
                </Field>
                <div className="flex flex-col justify-end gap-2 sm:col-span-2">
                  <Checkbox label="Wajib diisi" checked={x.rules.required} onChange={(e) => upVar(i, { rules: { ...x.rules, required: e.target.checked } })} />
                  <Checkbox label="Pelanggan boleh ubah" checked={x.userEditable} onChange={(e) => upVar(i, { userEditable: e.target.checked })} />
                </div>
                <div className="flex justify-end sm:col-span-6">
                  <Button size="sm" variant="ghost" onClick={() => up({ variables: v.variables.filter((_, j) => j !== i) })}><X className="h-3.5 w-3.5" />Hapus variabel</Button>
                </div>
              </Card>
            ))}
            <Button size="sm" onClick={() => up({ variables: [...v.variables, blankVar()] })}><Plus className="h-3.5 w-3.5" />Tambah variabel</Button>
          </div>
        </Section>

        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/eggs")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Simpan egg</Button>
        </div>
      </form>
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/eggs/nests/new/page.tsx' <<'__KV_EOF__'
"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Field, Input, Textarea } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";

export default function Page() {
  const toast = useToast();
  const router = useRouter();
  const [f, setF] = React.useState({ name: "", description: "", author: "" });
  const [busy, setBusy] = React.useState(false);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      await api("/api/admin/nests", { method: "POST", body: { name: f.name, description: f.description || null, author: f.author || null } });
      toast.success("Nest dibuat");
      router.push("/admin/eggs");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
      setBusy(false);
    }
  };

  return (
    <FormPage title="Nest baru" subtitle="Nest mengelompokkan egg, mis. Minecraft atau Bot WhatsApp." back={{ href: "/admin/eggs", label: "Kembali ke daftar egg" }}>
      <form onSubmit={submit} className="space-y-6">
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
          <Field label="Nama nest" className="sm:col-span-2"><Input required autoFocus value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="Minecraft" /></Field>
          <Field label="Author (opsional)"><Input value={f.author} onChange={(e) => setF({ ...f, author: e.target.value })} placeholder="kenxzo" /></Field>
          <Field label="Deskripsi (opsional)" className="sm:col-span-2"><Textarea value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} /></Field>
        </div>
        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/eggs")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Simpan nest</Button>
        </div>
      </form>
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/eggs/new/page.tsx' <<'__KV_EOF__'
import { EggForm } from "../egg-form";

export const metadata = { title: "Egg baru" };

export default function Page() {
  return <EggForm mode="create" />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/eggs/[id]/edit/page.tsx' <<'__KV_EOF__'
import { EggForm } from "../../egg-form";

export const metadata = { title: "Edit egg" };

export default function Page({ params }: { params: { id: string } }) {
  return <EggForm mode="edit" id={params.id} />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/eggs/import/page.tsx' <<'__KV_EOF__'
"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

/** Impor egg: unggah file .json format Pterodactyl (PTDL_v1/v2). Validasi dilakukan di server. */
export default function Page() {
  const toast = useToast();
  const router = useRouter();
  const nests = useApi<{ nests: { id: string; name: string }[] }>("/api/admin/nests");
  const [fileName, setFileName] = React.useState("");
  const [json, setJson] = React.useState<unknown>(null);
  const [parseError, setParseError] = React.useState<string | null>(null);
  const [nestId, setNestId] = React.useState("");
  const [busy, setBusy] = React.useState(false);
  const [done, setDone] = React.useState<{ id: string; name: string } | null>(null);

  const onFile = async (f: File | undefined) => {
    setDone(null);
    setJson(null);
    setParseError(null);
    if (!f) return;
    setFileName(f.name);
    try {
      const text = await f.text();
      if (text.length > 1_900_000) throw new Error("file terlalu besar (maks ±1,9 MB)");
      setJson(JSON.parse(text));
    } catch (e) {
      setParseError(e instanceof Error ? `Bukan JSON yang valid: ${e.message}` : "Bukan JSON yang valid");
    }
  };

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!json) return;
    setBusy(true);
    try {
      const r = await api<{ egg: { id: string; name: string } }>("/api/admin/eggs/import", { method: "POST", body: { nestId: nestId || null, ptdl: json } });
      setDone(r.egg);
      toast.success(`Egg "${r.egg.name}" diimpor`);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Impor gagal");
    } finally {
      setBusy(false);
    }
  };

  return (
    <FormPage
      title="Impor egg (JSON)"
      subtitle="Unggah file egg Pterodactyl (PTDL_v1 atau PTDL_v2). Sama persis dengan file yang diekspor dari Pterodactyl."
      back={{ href: "/admin/eggs", label: "Kembali ke daftar egg" }}
      aside={
        <Card className="space-y-2 p-5 text-sm text-muted">
          <div className="font-display font-semibold text-fg">Yang dikonversi</div>
          <p>Nama, deskripsi, image Docker, startup, cara berhenti, regex status, skrip instalasi, dan path terlarang.</p>
          <p>Variabel beserta aturannya (<span className="font-mono">required|string|max:20</span> dsb.) diterjemahkan ke aturan kenverse.</p>
        </Card>
      }
    >
      {done ? (
        <div className="space-y-4">
          <p className="text-sm">Egg <b>{done.name}</b> berhasil diimpor.</p>
          <div className="flex flex-wrap gap-2">
            <Button variant="primary" onClick={() => router.push(`/admin/eggs/${done.id}/edit`)}>Buka & periksa egg</Button>
            <Button onClick={() => router.push("/admin/eggs")}>Kembali ke daftar egg</Button>
          </div>
        </div>
      ) : (
        <form onSubmit={submit} className="space-y-8">
          <Section title="Berkas">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="File JSON egg" hint={fileName ? `Dipilih: ${fileName}` : "Pilih file .json"} className="sm:col-span-2">
                <input
                  type="file"
                  accept="application/json,.json"
                  className="field file:mr-3 file:rounded-lg file:border-0 file:bg-neon-cyan/15 file:px-3 file:py-1.5 file:text-sm file:font-medium file:text-neon-cyan"
                  onChange={(e) => void onFile(e.target.files?.[0])}
                />
              </Field>
              {parseError && <p role="alert" className="rounded-lg border border-red-500/40 bg-red-500/10 px-3 py-2 text-sm text-red-300 sm:col-span-2">{parseError}</p>}
              {json !== null && !parseError && <p className="rounded-lg border border-emerald-500/30 bg-emerald-500/10 px-3 py-2 text-sm text-emerald-300 sm:col-span-2">JSON terbaca. Lanjutkan untuk memvalidasi dan menyimpan egg.</p>}
            </div>
          </Section>
          <Section title="Tujuan">
            <Field label="Masukkan ke nest">
              <Select value={nestId} onChange={(e) => setNestId(e.target.value)}>
                <option value="">Tanpa nest</option>
                {nests.data?.nests.map((n) => <option key={n.id} value={n.id}>{n.name}</option>)}
              </Select>
            </Field>
          </Section>
          <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
            <Button variant="ghost" onClick={() => router.push("/admin/eggs")}>Batal</Button>
            <Button type="submit" variant="primary" loading={busy} disabled={!json || !!parseError}>Impor egg</Button>
          </div>
        </form>
      )}
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/servers/new/page.tsx' <<'__KV_EOF__'
import { ServerCreate } from "./server-create";

export const metadata = { title: "Server baru" };

export default function Page() {
  return <ServerCreate />;
}
__KV_EOF__

emit 'apps/web/app/(app)/admin/servers/new/server-create.tsx' <<'__KV_EOF__'
"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface Egg {
  id: string;
  name: string;
  nest: { name: string } | null;
  variables: { envKey: string; name: string; defaultValue: string; description: string | null; rules: { type?: string; options?: string[] } }[];
}

export function ServerCreate() {
  const toast = useToast();
  const router = useRouter();
  const users = useApi<{ users: { id: string; username: string }[] }>("/api/admin/users");
  const nodes = useApi<{ nodes: { id: string; name: string; online: boolean }[] }>("/api/admin/nodes");
  const eggs = useApi<{ eggs: Egg[] }>("/api/admin/eggs");
  const [busy, setBusy] = React.useState(false);
  const [f, setF] = React.useState({ name: "", ownerId: "", nodeId: "", eggId: "", allocationId: "", memoryMb: 1024, swapMb: 0, cpuPercent: 100, diskMb: 5120 });
  const [vars, setVars] = React.useState<Record<string, string>>({});
  const allocs = useApi<{ allocations: { id: string; ip: string; port: number; alias: string | null }[] }>(f.nodeId ? `/api/admin/nodes/${f.nodeId}/allocations?free=1` : null);
  const egg = eggs.data?.eggs.find((e) => e.id === f.eggId);

  // Isi variabel dengan default egg setiap kali egg berganti.
  React.useEffect(() => {
    if (egg) setVars(Object.fromEntries(egg.variables.map((v) => [v.envKey, v.defaultValue])));
  }, [egg?.id]); // eslint-disable-line react-hooks/exhaustive-deps

  const set = (k: keyof typeof f, v: string | number) => setF((x) => ({ ...x, [k]: v }));

  const create = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      const r = await api<{ server: { id: string } }>("/api/servers", { method: "POST", body: { ...f, variables: vars } });
      toast.success("Server dibuat. Instalasi berjalan di node…");
      router.push(`/servers/${r.server.id}`);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal membuat server");
      setBusy(false);
    }
  };

  return (
    <FormPage
      title="Server baru"
      subtitle="Buat server untuk pelanggan. Pilih egg untuk menentukan template, lalu node dan port utama."
      back={{ href: "/admin/servers", label: "Kembali ke daftar server" }}
      aside={
        <Card className="space-y-2 p-5 text-sm text-muted">
          <div className="font-display font-semibold text-fg">Catatan</div>
          <p>Port utama harus dari node yang dipilih. Tambahkan port di halaman Node → Port bila daftar kosong.</p>
          <p>RAM dan disk adalah batas untuk server ini. Disk bersifat batas lunak yang dipantau berkala.</p>
        </Card>
      }
    >
      <form onSubmit={create} className="space-y-8">
        <Section title="Identitas">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Nama server" className="sm:col-span-2"><Input required autoFocus value={f.name} onChange={(e) => set("name", e.target.value)} placeholder="Survival Budi" /></Field>
            <Field label="Pemilik">
              <Select required value={f.ownerId} onChange={(e) => set("ownerId", e.target.value)}>
                <option value="">— pilih pemilik —</option>
                {users.data?.users.map((u) => <option key={u.id} value={u.id}>{u.username}</option>)}
              </Select>
            </Field>
            <Field label="Egg (template)" hint={egg ? `${egg.nest?.name ?? "Tanpa nest"} — ${egg.name}` : "Nest — Egg"}>
              <Select required value={f.eggId} onChange={(e) => set("eggId", e.target.value)}>
                <option value="">— pilih egg —</option>
                {eggs.data?.eggs.map((x) => <option key={x.id} value={x.id}>{x.nest?.name ?? "Tanpa nest"} — {x.name}</option>)}
              </Select>
            </Field>
          </div>
        </Section>

        <Section title="Lokasi & jaringan">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Node">
              <Select required value={f.nodeId} onChange={(e) => { set("nodeId", e.target.value); set("allocationId", ""); }}>
                <option value="">— pilih node —</option>
                {nodes.data?.nodes.map((n) => <option key={n.id} value={n.id}>{n.name}{n.online ? "" : " (offline)"}</option>)}
              </Select>
            </Field>
            <Field label="Port utama" hint={f.nodeId && allocs.data?.allocations.length === 0 ? "Node belum punya port bebas" : undefined}>
              <Select required value={f.allocationId} onChange={(e) => set("allocationId", e.target.value)}>
                <option value="">— pilih port —</option>
                {allocs.data?.allocations.map((a) => <option key={a.id} value={a.id}>{a.alias ?? a.ip}:{a.port}</option>)}
              </Select>
            </Field>
          </div>
        </Section>

        <Section title="Batas resource">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
            <Field label="RAM (MB)" hint="0 = tanpa batas"><Input type="number" min={0} required value={f.memoryMb} onChange={(e) => set("memoryMb", Number(e.target.value))} /></Field>
            <Field label="CPU (%)" hint="100 = 1 core · 0 = tanpa batas"><Input type="number" min={0} required value={f.cpuPercent} onChange={(e) => set("cpuPercent", Number(e.target.value))} /></Field>
            <Field label="Disk (MB)" hint="Batas lunak · 0 = tanpa batas"><Input type="number" min={0} required value={f.diskMb} onChange={(e) => set("diskMb", Number(e.target.value))} /></Field>
            <Field label="Swap (MB)"><Input type="number" min={0} value={f.swapMb} onChange={(e) => set("swapMb", Number(e.target.value))} /></Field>
          </div>
        </Section>

        {egg && egg.variables.length > 0 && (
          <Section title="Variabel egg" hint={`Pengaturan khusus dari egg ${egg.name}.`}>
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              {egg.variables.map((v) => (
                <Field key={v.envKey} label={v.name} hint={v.description ?? v.envKey}>
                  {v.rules.type === "enum" ? (
                    <Select value={vars[v.envKey] ?? ""} onChange={(e) => setVars({ ...vars, [v.envKey]: e.target.value })}>
                      {(v.rules.options ?? []).map((o) => <option key={o}>{o}</option>)}
                    </Select>
                  ) : (
                    <Input value={vars[v.envKey] ?? ""} onChange={(e) => setVars({ ...vars, [v.envKey]: e.target.value })} />
                  )}
                </Field>
              ))}
            </div>
          </Section>
        )}

        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/servers")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Buat server</Button>
        </div>
      </form>
    </FormPage>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/account/api/api-keys-view.tsx' <<'__KV_EOF__'
"use client";
import { KeyRound, Plus, Trash2 } from "lucide-react";
import * as React from "react";
import { CopyButton } from "@/components/copy-button";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Field, Input, Select } from "@/components/ui/form";
import { Confirm, Modal } from "@/components/ui/modal";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";

type Level = "none" | "read" | "write";
type Kind = "PLTA" | "PLTC";
interface KeyRow { id: string; name: string; kind: Kind; prefix: string; permissions: Record<string, Level>; createdAt: string; lastUsedAt: string | null }
interface Data { keys: KeyRow[]; catalog: Record<Kind, Record<string, Level[]>>; isAdmin: boolean }

const RES: Record<string, string> = {
  servers: "Server", nodes: "Node", locations: "Lokasi", nests: "Nest", eggs: "Egg", users: "Pengguna", power: "Kontrol daya server",
};
const LVL: Record<Level, string> = { none: "Tidak ada", read: "Baca", write: "Tulis" };
const KIND_HINT: Record<Kind, string> = {
  PLTA: "Admin. Akses ke data seluruh panel lewat /api/application (kompatibel Pterodactyl).",
  PLTC: "Pelanggan. Akses hanya ke server milik akun ini lewat /api/client (kompatibel Pterodactyl).",
};
const fmt = (iso: string | null) => (iso ? new Date(iso).toLocaleString("id-ID", { dateStyle: "medium", timeStyle: "short" }) : null);

export function ApiKeysView() {
  const toast = useToast();
  const [data, setData] = React.useState<Data | null>(null);
  const [createOpen, setCreateOpen] = React.useState(false);
  const [form, setForm] = React.useState<{ name: string; kind: Kind; perms: Record<string, Level> }>({ name: "", kind: "PLTC", perms: {} });
  const [busy, setBusy] = React.useState(false);
  const [created, setCreated] = React.useState<{ name: string; token: string } | null>(null);
  const [revoke, setRevoke] = React.useState<KeyRow | null>(null);

  const load = React.useCallback(async () => {
    try {
      setData(await api<Data>("/api/api-keys"));
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal memuat API key");
    }
  }, [toast]);
  React.useEffect(() => { void load(); }, [load]);

  const defaults = (kind: Kind, catalog: Data["catalog"]): Record<string, Level> =>
    Object.fromEntries(Object.keys(catalog[kind]).map((r) => [r, "none" as Level]));

  const openCreate = () => {
    if (!data) return;
    setForm({ name: "", kind: "PLTC", perms: defaults("PLTC", data.catalog) });
    setCreateOpen(true);
  };
  const changeKind = (kind: Kind) => {
    if (!data) return;
    setForm((f) => ({ ...f, kind, perms: defaults(kind, data.catalog) }));
  };

  const submit = async () => {
    if (busy) return;
    setBusy(true);
    try {
      const r = await api<{ token: string; key: { name: string } }>("/api/api-keys", {
        method: "POST",
        body: { name: form.name.trim(), kind: form.kind, permissions: form.perms },
      });
      setCreateOpen(false);
      setCreated({ name: r.key.name, token: r.token });
      await load();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal membuat API key");
    } finally {
      setBusy(false);
    }
  };

  const doRevoke = async () => {
    if (!revoke) return;
    try {
      await api(`/api/api-keys/${revoke.id}`, { method: "DELETE" });
      toast.success("API key dicabut");
      await load();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal mencabut API key");
    }
  };

  return (
    <>
      <PageHeader
        title="API Key"
        subtitle="Kunci untuk mengakses API kenverse (kompatibel Pterodactyl) dari skrip atau aplikasi Anda. Token hanya ditampilkan sekali saat dibuat."
        actions={<Button variant="primary" onClick={openCreate} disabled={!data}><Plus className="h-4 w-4" aria-hidden />Buat API key</Button>}
      />

      {!data && <div className="grid grid-cols-1 min-w-0 gap-3">{[0, 1].map((i) => <Skeleton key={i} className="h-24" />)}</div>}

      {data && data.keys.length === 0 && (
        <EmptyState
          icon={<KeyRound className="h-6 w-6" aria-hidden />}
          title="Belum ada API key"
          hint="Buat key untuk mengakses API. Pelanggan membuat PLTC; admin juga bisa membuat PLTA."
        />
      )}

      {data && data.keys.length > 0 && (
        <div className="grid grid-cols-1 min-w-0 gap-3">
          {data.keys.map((k) => {
            const granted = Object.entries(k.permissions).filter(([, l]) => l !== "none");
            return (
              <Card key={k.id} className="p-4">
                <div className="flex flex-wrap items-start justify-between gap-3">
                  <div className="min-w-0 flex-1">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="font-medium">{k.name}</span>
                      <Pill tone={k.kind === "PLTA" ? "info" : "muted"}>{k.kind}</Pill>
                    </div>
                    <code className="mt-1 block truncate font-mono text-xs text-muted">{k.prefix}••••••••••••••••••••••••••••</code>
                    <div className="mt-2 flex flex-wrap gap-1.5">
                      {granted.length === 0 && <span className="text-xs text-muted">Tidak ada izin</span>}
                      {granted.map(([r, l]) => <Pill key={r} tone={l === "write" ? "warn" : "ok"}>{RES[r] ?? r}: {LVL[l]}</Pill>)}
                    </div>
                    <div className="mt-2 text-xs text-muted">
                      Dibuat {fmt(k.createdAt)} · {k.lastUsedAt ? `terakhir dipakai ${fmt(k.lastUsedAt)}` : "belum pernah dipakai"}
                    </div>
                  </div>
                  <Button variant="ghost" size="sm" onClick={() => setRevoke(k)} aria-label={`Cabut API key ${k.name}`}>
                    <Trash2 className="h-3.5 w-3.5 text-red-400" aria-hidden />Cabut
                  </Button>
                </div>
              </Card>
            );
          })}
        </div>
      )}

      <Card className="mt-6 p-4 text-sm">
        <div className="font-medium">Cara pakai</div>
        <pre className="mt-2 overflow-x-auto rounded-lg bg-fg/5 p-3 text-xs"><code>{`curl -H "Authorization: Bearer <api-key>" \\
  https://<domain-panel>/api/client`}</code></pre>
        <p className="mt-2 text-muted">
          PLTC: <code>GET /api/client</code> (daftar server), <code>GET /api/client/servers/{"{identifier}"}</code>, <code>POST /api/client/servers/{"{identifier}"}/power</code> (body: <code>{`{"signal":"start"}`}</code>).
          PLTA: <code>GET /api/application/servers|nodes|locations|nests|eggs|users</code>, <code>POST /api/application/servers</code>, <code>POST /api/application/users</code>.
          Dokumentasi lengkap: docs/API.md.
        </p>
      </Card>

      <Modal open={createOpen} onClose={() => { if (!busy) setCreateOpen(false); }} title="Buat API key">
        {data && (
          <form onSubmit={(e) => { e.preventDefault(); void submit(); }} className="space-y-4">
            <Field label="Nama" hint="Untuk pengingat, misalnya: skrip bot WA">
              <Input value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} maxLength={60} autoFocus required disabled={busy} />
            </Field>
            <Field label="Jenis key" hint={KIND_HINT[form.kind]}>
              <Select value={form.kind} onChange={(e) => changeKind(e.target.value as Kind)} disabled={busy}>
                <option value="PLTC">PLTC · Pelanggan (server sendiri)</option>
                <option value="PLTA" disabled={!data.isAdmin}>PLTA · Admin {data.isAdmin ? "" : "(khusus admin)"}</option>
              </Select>
            </Field>
            <div className="space-y-3">
              <div className="text-sm font-medium">Izin per resource</div>
              {Object.keys(data.catalog[form.kind]).map((r) => (
                <Field key={r} label={RES[r] ?? r}>
                  <Select value={form.perms[r] ?? "none"} onChange={(e) => setForm({ ...form, perms: { ...form.perms, [r]: e.target.value as Level } })} disabled={busy}>
                    {data.catalog[form.kind][r].map((l) => <option key={l} value={l}>{LVL[l]}</option>)}
                  </Select>
                </Field>
              ))}
            </div>
            <div className="flex justify-end gap-2">
              <Button variant="ghost" onClick={() => setCreateOpen(false)} disabled={busy}>Batal</Button>
              <Button type="submit" variant="primary" loading={busy} disabled={busy || !form.name.trim()}>Buat key</Button>
            </div>
          </form>
        )}
      </Modal>

      <Modal open={!!created} onClose={() => setCreated(null)} title="API key dibuat">
        {created && (
          <div className="space-y-4">
            <p className="text-sm text-amber-400">Salin sekarang. Token ini tidak akan ditampilkan lagi. Jika hilang, cabut lalu buat ulang.</p>
            <code className="block break-all rounded-lg bg-fg/5 p-3 font-mono text-xs">{created.token}</code>
            <div className="flex justify-end"><CopyButton text={created.token} label="Salin token" /></div>
          </div>
        )}
      </Modal>

      <Confirm
        open={!!revoke}
        danger
        title="Cabut API key?"
        message={<>Key <b>{revoke?.name}</b> tidak bisa dipakai lagi. Skrip yang memakainya akan gagal.</>}
        confirmLabel="Cabut"
        onClose={() => setRevoke(null)}
        onConfirm={doRevoke}
      />
    </>
  );
}
__KV_EOF__

emit 'apps/web/app/(app)/account/api/page.tsx' <<'__KV_EOF__'
import { ApiKeysView } from "./api-keys-view";

export const metadata = { title: "API Key" };

export default function Page() {
  return <ApiKeysView />;
}
__KV_EOF__

emit 'apps/web/scripts/reset-admin.mjs' <<'__KV_EOF__'
// Mengganti password akun admin yang sudah ada (dipanggil installer: --reset-admin-password).
// Exit: 0 = diganti, 2 = input tidak valid, 11 = akun admin tidak ditemukan.
// Password HANYA dibaca dari env KENVERSE_ADMIN_PASSWORD (tidak pernah dari argumen).
// Efek samping: lockout dibersihkan dan semua sesi login akun tersebut dicabut.
import { randomBytes } from "node:crypto";
import { PrismaClient } from "@prisma/client";
import { argon2id } from "hash-wasm";

const email = (process.env.KENVERSE_ADMIN_EMAIL ?? "").trim().toLowerCase();
const username = (process.env.KENVERSE_ADMIN_USER ?? "").trim().toLowerCase();
const password = process.env.KENVERSE_ADMIN_PASSWORD ?? "";
delete process.env.KENVERSE_ADMIN_PASSWORD;

const bad = (m) => {
  console.error("[reset-admin] " + m);
  process.exit(2);
};
if (!email && !username) bad("username atau email admin wajib diisi");
if (password.length < 12) bad("password minimal 12 karakter");
if (password.toLowerCase() === username || password.toLowerCase() === email) bad("password tidak boleh sama dengan username/email");

const match = [];
if (username) match.push({ username: { equals: username, mode: "insensitive" } });
if (email) match.push({ email: { equals: email, mode: "insensitive" } });

const prisma = new PrismaClient();
try {
  const user = await prisma.user.findFirst({ where: { role: "ADMIN", OR: match } });
  if (!user) {
    console.error("[reset-admin] akun admin tidak ditemukan");
    process.exitCode = 11;
  } else {
    // parameter sama dengan apps/web/lib/password.ts
    const passwordHash = await argon2id({ password, salt: randomBytes(16), parallelism: 1, iterations: 2, memorySize: 19456, hashLength: 32, outputType: "encoded" });
    await prisma.$transaction([
      prisma.user.update({ where: { id: user.id }, data: { passwordHash, failedLogins: 0, lockedUntil: null } }),
      prisma.session.deleteMany({ where: { userId: user.id } }),
      prisma.auditLog.create({
        data: { actorLabel: "installer", action: "user.password.reset", targetType: "user", targetId: user.id, metadata: { username: user.username, source: "installer" } },
      }),
    ]);
    console.log(`[reset-admin] password diganti: ${user.username}`);
  }
} finally {
  await prisma.$disconnect();
}
__KV_EOF__

emit 'apps/web/tests/apikey-core.test.ts' <<'__KV_EOF__'
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  allows, displayPrefix, generateToken, hashToken, isWellFormed, parseBearer, validatePermissions, KEY_PREFIX,
} from "../lib/apikey-core.ts";

test("token: format kenverse_ + 32 base62, lolos validasi", () => {
  assert.equal(KEY_PREFIX, "kenverse_");
  for (let i = 0; i < 50; i++) {
    const t = generateToken();
    assert.ok(t.startsWith(KEY_PREFIX), t);
    assert.equal(t.length, KEY_PREFIX.length + 32);
    assert.ok(isWellFormed(t), t);
  }
});

test("token: rejection sampling membuang byte >= 248 (tidak bias)", () => {
  // urutan: 250 (dibuang), lalu 0 berulang; hasil harus tepat 32 karakter 'A'
  let calls = 0;
  const fake = (n: number) => {
    calls++;
    if (calls === 1) return new Uint8Array(n).fill(250); // semua dibuang
    return new Uint8Array(n).fill(0); // 'A' berulang
  };
  const t = generateToken(fake);
  assert.equal(t, KEY_PREFIX + "A".repeat(32));
  assert.equal(calls, 2);
});

test("isWellFormed menolak prefix lama, panjang, dan karakter salah", () => {
  const ok = KEY_PREFIX + "a".repeat(32);
  assert.ok(isWellFormed(ok));
  assert.ok(!isWellFormed("kxverse_1.0" + "a".repeat(32)), "format lama harus ditolak");
  assert.ok(!isWellFormed("ptlc_" + "a".repeat(32)));
  assert.ok(!isWellFormed(KEY_PREFIX + "a".repeat(31)));
  assert.ok(!isWellFormed(KEY_PREFIX + "a".repeat(33)));
  assert.ok(!isWellFormed(KEY_PREFIX + "a".repeat(31) + "-"));
  assert.ok(!isWellFormed(KEY_PREFIX + "a".repeat(31) + " "));
});

test("hashToken: SHA-256 yang diketahui", () => {
  assert.equal(hashToken("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
});

test("displayPrefix: awalan + 6 karakter, tidak membocorkan seluruh token", () => {
  const t = generateToken();
  assert.equal(displayPrefix(t).length, KEY_PREFIX.length + 6);
  assert.ok(t.startsWith(displayPrefix(t)));
});

test("parseBearer", () => {
  assert.equal(parseBearer("Bearer abc123"), "abc123");
  assert.equal(parseBearer("bearer abc123  "), "abc123");
  assert.equal(parseBearer("Basic abc"), null);
  assert.equal(parseBearer("Bearer"), null);
  assert.equal(parseBearer("Bearer a b"), null);
  assert.equal(parseBearer(null), null);
  assert.equal(parseBearer(""), null);
});

test("validatePermissions: default none untuk resource yang tidak disebut", () => {
  const r = validatePermissions("PLTA", { servers: "read" });
  assert.ok(r.ok);
  assert.deepEqual(r.perms, { servers: "read", nodes: "none", locations: "none", nests: "none", eggs: "none", users: "none" });
});

test("validatePermissions: menolak resource tak dikenal", () => {
  const r = validatePermissions("PLTC", { servers: "read", databases: "read" });
  assert.equal(r.ok, false);
});

test("validatePermissions: menolak level yang tidak tersedia untuk resource", () => {
  assert.ok(validatePermissions("PLTA", { servers: "write" }).ok); // servers PLTA: none/read/write
  assert.equal(validatePermissions("PLTA", { nodes: "write" }).ok, false); // nodes hanya none/read
  assert.equal(validatePermissions("PLTC", { servers: "write" }).ok, false); // servers PLTC hanya none/read
  assert.equal(validatePermissions("PLTC", { power: "read" }).ok, false); // power hanya none/write
  assert.ok(validatePermissions("PLTA", { users: "write" }).ok);
  assert.ok(validatePermissions("PLTC", { power: "write" }).ok);
});

test("validatePermissions: menolak level tak dikenal dan tipe input salah", () => {
  assert.equal(validatePermissions("PLTA", { servers: "admin" }).ok, false);
  assert.equal(validatePermissions("PLTA", { servers: 1 }).ok, false);
  assert.equal(validatePermissions("PLTA", null).ok, false);
  assert.equal(validatePermissions("PLTA", ["servers"]).ok, false);
});

test("validatePermissions: nama prototype tidak lolos (constructor, __proto__)", () => {
  assert.equal(validatePermissions("PLTA", { constructor: "read" }).ok, false);
  assert.equal(validatePermissions("PLTA", JSON.parse('{"__proto__":"read"}')).ok, false);
});

test("allows: write > read > none", () => {
  const p = { servers: "read", power: "write", users: "none" };
  assert.equal(allows(p, "servers", "read"), true);
  assert.equal(allows(p, "servers", "write"), false);
  assert.equal(allows(p, "power", "read"), true);
  assert.equal(allows(p, "power", "write"), true);
  assert.equal(allows(p, "users", "read"), false);
  assert.equal(allows(p, "nodes", "read"), false); // tidak ada di izin
  assert.equal(allows(null, "servers", "read"), false);
  assert.equal(allows("rusak", "servers", "read"), false);
  assert.equal(allows({}, "constructor", "read"), false); // prototype bawaan tidak dihitung izin
  assert.equal(allows({ constructor: "write" }, "constructor", "write"), true); // properti milik sendiri tetap berlaku
});
__KV_EOF__

emit 'apps/web/tests/papi-core.test.ts' <<'__KV_EOF__'
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  clientState, limitsError, papiErrorFor, pageMeta, parseId, parsePagination, parsePortRanges, parsePowerSignal,
  pickDeployment, portInRanges, type DeployNode,
} from "../lib/papi-core.ts";

test("pagination: default 1/50, per_page dibatasi 100, nilai rusak dipakai default", () => {
  assert.deepEqual(parsePagination(new URLSearchParams()), { page: 1, perPage: 50 });
  assert.deepEqual(parsePagination(new URLSearchParams("page=3&per_page=20")), { page: 3, perPage: 20 });
  assert.deepEqual(parsePagination(new URLSearchParams("per_page=5000")), { page: 1, perPage: 100 });
  assert.deepEqual(parsePagination(new URLSearchParams("page=-2&per_page=abc")), { page: 1, perPage: 50 });
});

test("pageMeta: total_pages minimal 1 dan dihitung dari total", () => {
  assert.deepEqual(pageMeta(0, 1, 50, 0).total_pages, 1);
  assert.equal(pageMeta(101, 1, 50, 50).total_pages, 3);
  assert.equal(pageMeta(101, 2, 50, 50).current_page, 2);
  assert.equal(pageMeta(5, 1, 50, 5).count, 5);
});

test("papiErrorFor: kode bergaya Pterodactyl, konflik 409 dikirim sebagai 422", () => {
  assert.deepEqual(papiErrorFor(401), { status: 401, code: "AuthenticationException" });
  assert.deepEqual(papiErrorFor(403), { status: 403, code: "AuthorizationException" });
  assert.deepEqual(papiErrorFor(404), { status: 404, code: "NotFoundHttpException" });
  assert.deepEqual(papiErrorFor(409), { status: 422, code: "ValidationException" });
  assert.deepEqual(papiErrorFor(429), { status: 429, code: "TooManyRequestsHttpException" });
  assert.deepEqual(papiErrorFor(999), { status: 500, code: "ServerErrorException" });
});

test("parseId: hanya angka positif", () => {
  assert.equal(parseId("15"), 15);
  assert.equal(parseId("0"), null);
  assert.equal(parseId("-1"), null);
  assert.equal(parseId("1a"), null);
  assert.equal(parseId("12345678901"), null);
  assert.equal(parseId(""), null);
});

test("parsePowerSignal: signal valid, action sebagai cadangan, selain itu null", () => {
  assert.equal(parsePowerSignal({ signal: "start" }), "start");
  assert.equal(parsePowerSignal({ action: "restart" }), "restart");
  assert.equal(parsePowerSignal({ signal: "reboot" }), null);
  assert.equal(parsePowerSignal({}), null);
  assert.equal(parsePowerSignal(null), null);
  assert.equal(parsePowerSignal("start"), null);
});

test("clientState: huruf kecil", () => {
  assert.equal(clientState("RUNNING"), "running");
  assert.equal(clientState("OFFLINE"), "offline");
});

test("parsePortRanges: angka tunggal, rentang, dan tolak yang rusak", () => {
  assert.deepEqual(parsePortRanges(["25565", "30000-30010"]), [{ lo: 25565, hi: 25565 }, { lo: 30000, hi: 30010 }]);
  assert.deepEqual(parsePortRanges([]), []);
  assert.throws(() => parsePortRanges(["abc"]));
  assert.throws(() => parsePortRanges(["30010-30000"]));
  assert.throws(() => parsePortRanges(["0-10"]));
  assert.throws(() => parsePortRanges(["70000"]));
});

test("portInRanges: kosong berarti semua port diterima", () => {
  assert.equal(portInRanges(1234, []), true);
  assert.equal(portInRanges(25565, [{ lo: 25560, hi: 25570 }]), true);
  assert.equal(portInRanges(25571, [{ lo: 25560, hi: 25570 }]), false);
});

const nodes: DeployNode[] = [
  { id: "n-maint", locationExtId: 1, maintenance: true, memFree: 9999, diskFree: 9999, allocs: [{ id: "a0", port: 25565 }] },
  { id: "n-loc", locationExtId: 2, maintenance: false, memFree: 9999, diskFree: 9999, allocs: [{ id: "a1", port: 25565 }] },
  { id: "n-small", locationExtId: 1, maintenance: false, memFree: 512, diskFree: 9999, allocs: [{ id: "a2", port: 25565 }] },
  { id: "n-port", locationExtId: 1, maintenance: false, memFree: 4096, diskFree: 9999, allocs: [{ id: "a3", port: 8080 }] },
  { id: "n-ok", locationExtId: 1, maintenance: false, memFree: 4096, diskFree: 9999, allocs: [{ id: "a4", port: 25570 }] },
];

test("pickDeployment: lewati maintenance, lokasi lain, kapasitas kurang, dan port tidak cocok", () => {
  const pick = pickDeployment(nodes, { locations: [1], memoryMb: 1024, diskMb: 1000, ranges: parsePortRanges(["25560-25575"]) });
  assert.deepEqual(pick, { nodeId: "n-ok", allocationId: "a4" });
});

test("pickDeployment: null bila tidak ada yang cocok", () => {
  assert.equal(pickDeployment(nodes, { locations: [9], memoryMb: 1, diskMb: 1, ranges: [] }), null);
  assert.equal(pickDeployment(nodes, { locations: [1], memoryMb: 999999, diskMb: 1, ranges: [] }), null);
});

test("limitsError: 0 berarti tanpa batas, swap -1 tanpa batas, nilai di luar rentang ditolak", () => {
  const ok = { memory: 1024, swap: 0, disk: 5000, cpu: 100 };
  assert.equal(limitsError(ok), null);
  assert.equal(limitsError({ memory: 0, swap: 0, disk: 0, cpu: 0 }), null);
  assert.equal(limitsError({ ...ok, swap: -1 }), null);
  assert.notEqual(limitsError({ ...ok, swap: -2 }), null);
  assert.notEqual(limitsError({ ...ok, memory: 10 }), null);
  assert.notEqual(limitsError({ ...ok, memory: -1 }), null);
  assert.notEqual(limitsError({ ...ok, disk: 50 }), null);
  assert.notEqual(limitsError({ ...ok, cpu: 3 }), null);
  assert.notEqual(limitsError({ ...ok, cpu: 7000 }), null);
});
__KV_EOF__

emit 'apps/web/tests/toast-queue.test.ts' <<'__KV_EOF__'
// Jalankan: node --experimental-strip-types --test tests/toast-queue.test.ts
import assert from "node:assert/strict";
import { test } from "node:test";
import { MAX_VISIBLE, pushToast, type ToastItem } from "../lib/toast-queue.ts";

test("pesan yang sama dan masih tampil tidak digandakan", () => {
  let items: ToastItem[] = [];
  let id = 1;
  const a = pushToast(items, "error", "Arsip terlalu besar.", id);
  items = a.items;
  id++;
  // klik/double-click berulang menghasilkan pesan identik
  for (let i = 0; i < 3; i++) {
    const r = pushToast(items, "error", "Arsip terlalu besar.", id);
    items = r.items;
    assert.equal(r.created, false);
    assert.equal(r.id, a.id);
  }
  assert.equal(items.length, 1);
});

test("jenis sama tetapi teks beda tetap ditambahkan", () => {
  const r1 = pushToast([], "info", "A", 1);
  const r2 = pushToast(r1.items, "info", "B", 2);
  assert.equal(r2.items.length, 2);
  assert.equal(r2.created, true);
});

test("teks sama tetapi jenis beda dianggap pesan berbeda", () => {
  const r1 = pushToast([], "info", "Sama", 1);
  const r2 = pushToast(r1.items, "error", "Sama", 2);
  assert.equal(r2.items.length, 2);
});

test("maksimal MAX_VISIBLE toast tampil; yang paling lama dibuang", () => {
  let items: ToastItem[] = [];
  for (let i = 1; i <= 6; i++) items = pushToast(items, "info", `pesan ${i}`, i).items;
  assert.equal(items.length, MAX_VISIBLE);
  assert.deepEqual(items.map((t) => t.text), ["pesan 4", "pesan 5", "pesan 6"]);
});

test("setelah pesan dibuang, pesan yang sama boleh tampil lagi", () => {
  let items = pushToast([], "error", "X", 1).items;
  items = items.filter((t) => t.id !== 1); // sudah hilang otomatis
  const r = pushToast(items, "error", "X", 2);
  assert.equal(r.created, true);
});
__KV_EOF__

emit 'apps/web/lib/apikey-core.ts' <<'__KV_EOF__'
import { createHash, randomBytes } from "node:crypto";

// Logika API key yang murni (tanpa database) supaya bisa diuji langsung.
//
// Format token: "kenverse_" + 32 karakter base62 acak, contoh: kenverse_Ab3dE...
// Bentuknya sama seperti key Pterodactyl (ptla_/ptlc_), hanya awalannya yang berbeda.
// Token asli hanya ditampilkan sekali saat dibuat. Database hanya menyimpan SHA-256-nya.

export const KEY_PREFIX = "kenverse_";
export const KEY_SECRET_LEN = 32;
const KEY_RE = /^kenverse_[A-Za-z0-9]{32}$/;
const ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";

export type KeyKind = "PLTA" | "PLTC";
export type Level = "none" | "read" | "write";
export type Need = "read" | "write";
export const LEVELS: readonly Level[] = ["none", "read", "write"];

/**
 * Katalog izin: resource -> level yang boleh dipilih.
 * PLTA (application): akses admin. PLTC (client): akses ke server milik pemilik key.
 * Hanya resource yang benar-benar punya endpoint di /api/application atau /api/client yang didaftarkan di sini.
 */
export const CATALOG: Record<KeyKind, Record<string, readonly Level[]>> = {
  PLTA: {
    servers: ["none", "read", "write"],
    nodes: ["none", "read"],
    locations: ["none", "read"],
    nests: ["none", "read"],
    eggs: ["none", "read"],
    users: ["none", "read", "write"],
  },
  PLTC: {
    servers: ["none", "read"],
    power: ["none", "write"],
  },
};

const has = (o: object, k: string): boolean => Object.prototype.hasOwnProperty.call(o, k);

/** Buat token baru. `bytes` bisa diganti untuk tes; default memakai crypto acak. */
export function generateToken(bytes: (n: number) => Uint8Array = (n) => randomBytes(n)): string {
  let out = "";
  while (out.length < KEY_SECRET_LEN) {
    for (const b of bytes(KEY_SECRET_LEN)) {
      // rejection sampling: 248 = 62 * 4, membuang nilai yang membuat distribusi bias
      if (b < 248 && out.length < KEY_SECRET_LEN) out += ALPHABET[b % 62];
    }
  }
  return KEY_PREFIX + out;
}

export const isWellFormed = (token: string): boolean => KEY_RE.test(token);

export const hashToken = (token: string): string => createHash("sha256").update(token).digest("hex");

/** Awalan untuk tampilan di panel dan log. Bukan rahasia lengkap. */
export const displayPrefix = (token: string): string => token.slice(0, KEY_PREFIX.length + 6);

/** Ambil token dari header "Authorization: Bearer <token>". */
export function parseBearer(header: string | null | undefined): string | null {
  if (!header) return null;
  const m = /^Bearer\s+(\S+)\s*$/i.exec(header);
  return m ? m[1] : null;
}

export type PermResult = { ok: true; perms: Record<string, Level> } | { ok: false; message: string };

/**
 * Validasi izin dari input. Resource yang tidak disebut dianggap "none".
 * Menolak resource tak dikenal, level tak dikenal, dan level yang tidak tersedia untuk resource itu.
 */
export function validatePermissions(kind: KeyKind, input: unknown): PermResult {
  if (typeof input !== "object" || input === null || Array.isArray(input)) {
    return { ok: false, message: "izin harus berupa objek" };
  }
  const cat = CATALOG[kind];
  const src = input as Record<string, unknown>;
  for (const k of Object.keys(src)) {
    if (!has(cat, k)) return { ok: false, message: `resource "${k}" tidak dikenal untuk ${kind}` };
  }
  const perms: Record<string, Level> = {};
  for (const r of Object.keys(cat)) {
    const v = has(src, r) ? src[r] : "none";
    if (typeof v !== "string" || !(LEVELS as readonly string[]).includes(v)) {
      return { ok: false, message: `level "${String(v)}" tidak valid untuk ${r}` };
    }
    if (!cat[r].includes(v as Level)) {
      return { ok: false, message: `level "${v}" tidak tersedia untuk ${r}` };
    }
    perms[r] = v as Level;
  }
  return { ok: true, perms };
}

/** Apakah izin tersimpan mengizinkan aksi `need` pada `resource`. write > read > none. */
export function allows(perms: unknown, resource: string, need: Need): boolean {
  const p = typeof perms === "object" && perms !== null ? (perms as Record<string, unknown>) : {};
  const lvl = has(p, resource) ? p[resource] : "none";
  if (need === "read") return lvl === "read" || lvl === "write";
  return lvl === "write";
}
__KV_EOF__

emit 'apps/web/lib/apikeys.ts' <<'__KV_EOF__'
import { Prisma, prisma } from "@kenverse/db";
import {
  allows,
  displayPrefix,
  generateToken,
  hashToken,
  isWellFormed,
  parseBearer,
  type KeyKind,
  type Need,
} from "./apikey-core";
import { HttpError, rateLimit } from "./http";

/** Buat API key baru. Token asli dikembalikan sekali; database hanya menyimpan hash-nya. */
export async function createApiKey(userId: string, name: string, kind: KeyKind, perms: Record<string, string>) {
  const token = generateToken();
  const row = await prisma.apiKey.create({
    data: {
      userId,
      name,
      kind,
      prefix: displayPrefix(token),
      tokenHash: hashToken(token),
      permissions: perms as Prisma.InputJsonValue,
    },
  });
  return { token, row };
}

/**
 * Autentikasi permintaan API (application/client) dengan Bearer API key.
 * Urutan: format -> pemilik key -> jenis key -> rate limit per key -> izin resource.
 */
export async function authenticateApiKey(req: Request, kind: KeyKind, resource: string, need: Need) {
  const token = parseBearer(req.headers.get("authorization"));
  if (!token) throw new HttpError(401, "Access to this endpoint must include an Authorization header.", "unauthenticated");
  if (!isWellFormed(token)) throw new HttpError(401, "The provided API key is invalid.", "unauthenticated");

  const key = await prisma.apiKey.findUnique({ where: { tokenHash: hashToken(token) }, include: { user: true } });
  if (!key || key.revokedAt) throw new HttpError(401, "The provided API key is invalid.", "unauthenticated");
  if (key.kind !== kind) {
    throw new HttpError(403, "This API key cannot access this endpoint.", "wrong_kind");
  }
  if (key.kind === "PLTA" && key.user.role !== "ADMIN") {
    throw new HttpError(403, "You do not have permission to access this resource.", "forbidden");
  }
  await rateLimit(`apikey:${key.id}`, 120, 60);
  if (!allows(key.permissions, resource, need)) {
    throw new HttpError(403, "You do not have permission to access this resource.", "forbidden");
  }
  // lastUsedAt ditulis paling sering sekali per menit agar tidak membebani database
  if (!key.lastUsedAt || Date.now() - key.lastUsedAt.getTime() > 60_000) {
    prisma.apiKey.update({ where: { id: key.id }, data: { lastUsedAt: new Date() } }).catch(() => undefined);
  }
  return { key, user: key.user };
}
__KV_EOF__

emit 'apps/web/lib/errors.ts' <<'__KV_EOF__'
// Pemeta error terpusat: kode mesin dari node/daemon → status HTTP dan pesan Indonesia.
// Modul ini murni (tanpa impor) supaya bisa dipakai di server maupun klien.

export interface MappedError {
  status: number;
  code: string;
  message: string;
}

const TABLE: Record<string, { status: number; message: string }> = {
  archive_invalid: { status: 422, message: "Arsip rusak atau tidak bisa dibaca." },
  unsupported_format: { status: 415, message: "Format belum didukung. Gunakan .zip, .tar, .tar.gz, atau .tgz." },
  archive_bomb: { status: 422, message: "Arsip ditolak karena rasio kompresinya mencurigakan." },
  disk_full: { status: 507, message: "Kuota disk server tidak cukup untuk operasi ini." },
  too_large: { status: 413, message: "Ukuran atau jumlah file melebihi batas." },
  denied: { status: 403, message: "Path ini dilindungi dan tidak bisa diubah." },
  exists: { status: 409, message: "Sudah ada file atau folder dengan nama itu." },
  is_dir: { status: 400, message: "Path ini adalah folder, bukan file." },
  escape: { status: 400, message: "Path berada di luar folder server." },
  not_found: { status: 404, message: "File, folder, atau operasi tidak ditemukan." },
  permission: { status: 403, message: "Izin ditolak oleh sistem file." },
  canceled: { status: 409, message: "Operasi dibatalkan." },
  busy: { status: 429, message: "Terlalu banyak operasi berjalan. Tunggu sebentar lalu coba lagi." },
  timeout: { status: 504, message: "Operasi melewati batas waktu." },
  invalid: { status: 400, message: "Data permintaan tidak valid." },
  unknown_request: { status: 409, message: "Node perlu diperbarui: daemon di node belum mendukung operasi ini. Pasang ulang daemon dari halaman Node." },
  node_outdated: { status: 409, message: "Node perlu diperbarui: versi daemon tidak cocok dengan panel. Pasang ulang daemon dari halaman Node." },
  node_offline: { status: 503, message: "Node sedang offline." },
  internal: { status: 502, message: "Terjadi kesalahan pada node." },
};

/** Memetakan kode dari node. Kode tak dikenal memakai pesan umum (pesan mentah tidak diteruskan). */
export function mapNodeError(code: string | undefined | null): MappedError {
  const key = code && TABLE[code] ? code : "internal";
  const e = TABLE[key];
  return { status: e.status, code: key, message: e.message };
}
__KV_EOF__

emit 'apps/web/lib/papi-application.ts' <<'__KV_EOF__'
import { randomBytes } from "node:crypto";
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "./audit";
import { HttpError, mapDbError } from "./http";
import { hashPassword } from "./password";
import { isNodeOnline, rpc } from "./rpc";
import { buildDaemonConfig } from "./servers";
import { checkValue, descSchema, emailSchema, nameSchema, passwordSchema, usernameSchema } from "./schemas";
import {
  appServerInclude, eggInclude, idParam, ser, nodeInclude, nodeMemCap, nodeDiskCap, nfErr, noContent, one, paged,
  readJson, userSelect, vErr, type AppServer, type PCtx, type PRoute,
} from "./papi";
import { parseId, parsePortRanges, pickDeployment, limitsError, type DeployNode, type PortRange } from "./papi-core";

// Endpoint PLTA, setara /api/application milik Pterodactyl. Autentikasi: API key kenverse_... dengan jenis PLTA.
// ID di sini adalah ID angka (id), bukan UUID. UUID tetap ada sebagai field "uuid".

const ID = "(?<id>\\d{1,10})";

const findServer = async (extId: number): Promise<AppServer> => {
  const s = await prisma.server.findUnique({ where: { extId }, include: appServerInclude });
  if (!s) throw nfErr();
  return s;
};

const findNode = async (extId: number) => {
  const n = await prisma.node.findUnique({ where: { extId }, include: nodeInclude });
  if (!n) throw nfErr();
  return n;
};

const findNest = async (extId: number) => {
  const n = await prisma.nest.findUnique({ where: { extId } });
  if (!n) throw nfErr();
  return n;
};

const findUser = async (extId: number) => {
  const u = await prisma.user.findUnique({ where: { extId }, select: userSelect });
  if (!u) throw nfErr();
  return u;
};

// ───────────── Pembuatan server ─────────────

const createServerBody = z.object({
  name: nameSchema,
  description: descSchema.optional(),
  user: z.number().int().positive(),
  egg: z.number().int().positive(),
  docker_image: z.string().min(1).max(255).regex(/^[A-Za-z0-9][A-Za-z0-9._/:@-]*$/).optional(),
  startup: z.string().min(1).max(2000).regex(/^[\x20-\x7E]+$/).optional(),
  // nilai variabel egg. Kunci yang bukan variabel egg diabaikan.
  environment: z.record(z.string().max(100), z.union([z.string().max(4096), z.number(), z.boolean()])).default({}),
  limits: z.object({
    memory: z.number().int(),
    swap: z.number().int(),
    disk: z.number().int(),
    io: z.number().int().optional(), // diterima, tidak dipakai: kenverse belum punya batas I/O
    cpu: z.number().int(),
  }),
  feature_limits: z
    .object({ databases: z.number().int().optional(), allocations: z.number().int().optional(), backups: z.number().int().optional() })
    .optional(), // diterima, tidak dipakai
  allocation: z.object({ default: z.number().int().positive() }).optional(),
  deploy: z
    .object({
      locations: z.array(z.number().int().positive()).min(1).max(100),
      dedicated_ip: z.boolean().default(false),
      port_range: z.array(z.string().max(20)).max(100).default([]),
    })
    .optional(),
  start_on_completion: z.boolean().default(false), // diterima; server dipasang lewat daemon seperti biasa
});

type Lim = { memoryMb: number; swapMb: number; diskMb: number; cpuPercent: number };

/** Kandidat node untuk deploy: node di lokasi yang diminta, dengan sisa kapasitas dan alokasi bebas. */
async function deployCandidates(locations: number[]): Promise<DeployNode[]> {
  const nodes = await prisma.node.findMany({
    where: { maintenance: false, location: { extId: { in: locations } } },
    include: {
      location: { select: { extId: true } },
      allocations: { where: { serverId: null }, select: { id: true, port: true } },
    },
    orderBy: { name: "asc" },
  });
  const used = await prisma.server.groupBy({
    by: ["nodeId"],
    where: { nodeId: { in: nodes.map((n) => n.id) } },
    _sum: { memoryMb: true, diskMb: true },
  });
  const usedBy = new Map(used.map((u) => [u.nodeId, u._sum]));
  return nodes.map((n) => {
    const u = usedBy.get(n.id);
    return {
      id: n.id,
      locationExtId: n.location.extId,
      maintenance: n.maintenance,
      memFree: nodeMemCap(n) - (u?.memoryMb ?? 0),
      diskFree: nodeDiskCap(n) - (u?.diskMb ?? 0),
      allocs: n.allocations.map((a) => ({ id: a.id, port: a.port })),
    };
  });
}

async function placeByDeploy(
  d: { locations: number[]; dedicated_ip: boolean; port_range: string[] },
  lim: Lim,
): Promise<{ nodeId: string; allocationId: string }> {
  if (d.dedicated_ip) throw vErr("deploy.dedicated_ip: belum didukung kenverse, isi false");
  let ranges: PortRange[];
  try {
    ranges = parsePortRanges(d.port_range);
  } catch (e) {
    throw vErr(`deploy.port_range: ${(e as Error).message}`);
  }
  const found = pickDeployment(await deployCandidates(d.locations), {
    locations: d.locations,
    memoryMb: lim.memoryMb,
    diskMb: lim.diskMb,
    ranges,
  });
  if (!found) throw vErr("deploy: tidak ada node dengan kapasitas dan port yang cocok di lokasi tersebut");
  return found;
}

async function placeByAllocation(a: { default: number } | undefined): Promise<{ nodeId: string; allocationId: string }> {
  if (!a) throw vErr("allocation.default atau deploy wajib diisi");
  const alloc = await prisma.allocation.findUnique({
    where: { extId: a.default },
    select: { id: true, nodeId: true, serverId: true },
  });
  if (!alloc || alloc.serverId) throw vErr("allocation.default: tidak tersedia");
  return { nodeId: alloc.nodeId, allocationId: alloc.id };
}

/** Node harus tidak maintenance dan kapasitasnya cukup, sama seperti aturan panel. */
async function checkCapacity(nodeId: string, lim: Lim) {
  const node = await prisma.node.findUniqueOrThrow({ where: { id: nodeId } });
  if (node.maintenance) throw vErr("node sedang maintenance");
  const used = await prisma.server.aggregate({ where: { nodeId }, _sum: { memoryMb: true, diskMb: true } });
  if ((used._sum.memoryMb ?? 0) + lim.memoryMb > nodeMemCap(node)) {
    throw vErr(`memory: node tidak cukup (kapasitas ${nodeMemCap(node)} MB)`);
  }
  if ((used._sum.diskMb ?? 0) + lim.diskMb > nodeDiskCap(node)) {
    throw vErr(`disk: node tidak cukup (kapasitas ${nodeDiskCap(node)} MB)`);
  }
  return node;
}

async function createServer(c: PCtx): Promise<Response> {
  const body = createServerBody.parse(await readJson(c.req));
  const lim: Lim = {
    memoryMb: body.limits.memory,
    swapMb: body.limits.swap,
    diskMb: body.limits.disk,
    cpuPercent: body.limits.cpu,
  };
  const limErr = limitsError({ memory: body.limits.memory, swap: body.limits.swap, disk: body.limits.disk, cpu: body.limits.cpu });
  if (limErr) throw vErr(limErr);

  const [egg, owner] = await Promise.all([
    prisma.egg.findUnique({ where: { extId: body.egg }, include: { variables: true } }),
    prisma.user.findUnique({ where: { extId: body.user }, select: { id: true } }),
  ]);
  if (!egg) throw vErr("egg: tidak ditemukan");
  if (!owner) throw vErr("user: tidak ditemukan");

  const placed = body.deploy ? await placeByDeploy(body.deploy, lim) : await placeByAllocation(body.allocation);
  const node = await checkCapacity(placed.nodeId, lim);

  // nilai variabel: dari environment bila ada, selain itu default egg. Aturan egg tetap dicek.
  const values: { eggVariableId: string; value: string }[] = [];
  for (const v of egg.variables) {
    const raw = body.environment[v.envKey];
    const val = raw === undefined ? v.defaultValue : String(raw);
    const err = checkValue(v.rules, val);
    if (err) throw vErr(`environment.${v.envKey}: ${err}`);
    values.push({ eggVariableId: v.id, value: val });
  }

  // image dan startup hanya disimpan bila berbeda dari egg
  const imageOverride = body.docker_image && body.docker_image !== egg.dockerImage ? body.docker_image : null;
  const startupOverride = body.startup && body.startup !== egg.startup ? body.startup : null;

  let created: { id: string } | null = null;
  for (let i = 0; i < 5 && !created; i++) {
    try {
      created = await prisma.$transaction(async (tx) => {
        const s = await tx.server.create({
          data: {
            shortId: randomBytes(4).toString("hex"),
            name: body.name,
            description: body.description ?? null,
            ownerId: owner.id,
            nodeId: node.id,
            eggId: egg.id,
            memoryMb: lim.memoryMb,
            swapMb: lim.swapMb,
            cpuPercent: lim.cpuPercent,
            diskMb: lim.diskMb,
            primaryAllocationId: placed.allocationId,
            imageOverride,
            startupOverride,
            variables: { create: values },
          },
          select: { id: true },
        });
        const claimed = await tx.allocation.updateMany({ where: { id: placed.allocationId, serverId: null }, data: { serverId: s.id } });
        if (claimed.count !== 1) throw vErr("allocation: baru saja dipakai server lain");
        return s;
      });
    } catch (e) {
      // tabrakan shortId acak: coba lagi. Selain itu teruskan sebagai error biasa.
      if ((e as { code?: string }).code === "P2002" && i < 4 && !(await prisma.allocation.findFirst({ where: { id: placed.allocationId, serverId: { not: null } } }))) continue;
      throw mapDbError(e);
    }
  }
  if (!created) throw new HttpError(500, "Gagal membuat server", "internal");

  const full = await prisma.server.findUniqueOrThrow({ where: { id: created.id }, include: appServerInclude });
  try {
    await rpc(node.id, "server.create", buildDaemonConfig(full), 20000);
  } catch (e) {
    // daemon menolak atau offline: batalkan baris database agar alokasi bebas lagi
    await prisma.server.delete({ where: { id: created.id } }).catch(() => undefined);
    throw e;
  }
  await audit({ user: c.user, ip: c.ip, req: c.req }, "apikey.server.create", "server", created.id, {
    name: body.name,
    node: node.name,
    egg: egg.name,
    via: "api",
    ref: c.key.id,
  });
  return one("server", ser.server(full), 201);
}

async function deleteServer(c: PCtx): Promise<Response> {
  const s = await findServer(idParam(c.m, "id", parseId));
  const force = ["1", "true"].includes(new URL(c.req.url).searchParams.get("force") ?? "");
  if (await isNodeOnline(s.nodeId)) {
    try {
      await rpc(s.nodeId, "server.delete", { serverId: s.id }, 20000);
    } catch (e) {
      if (!force) throw e;
    }
  } else if (!force) {
    throw new HttpError(503, "Node sedang offline. Tambahkan ?force=true untuk menghapus data panel saja.", "node_offline");
  }
  await prisma.server.delete({ where: { id: s.id } });
  await audit({ user: c.user, ip: c.ip, req: c.req }, "apikey.server.delete", "server", s.id, {
    name: s.name,
    force,
    via: "api",
    ref: c.key.id,
  });
  return noContent();
}

// ───────────── Pengguna ─────────────

const createUserBody = z.object({
  email: emailSchema,
  username: usernameSchema,
  password: passwordSchema,
  root_admin: z.boolean().default(false),
  first_name: z.string().max(100).optional(), // diterima, tidak disimpan: kenverse belum punya nama depan/belakang
  last_name: z.string().max(100).optional(),
  language: z.string().max(10).optional(),
});

async function createUser(c: PCtx): Promise<Response> {
  const body = createUserBody.parse(await readJson(c.req));
  try {
    const u = await prisma.user.create({
      data: {
        email: body.email,
        username: body.username.toLowerCase(),
        role: body.root_admin ? "ADMIN" : "USER",
        passwordHash: await hashPassword(body.password),
      },
      select: userSelect,
    });
    await audit({ user: c.user, ip: c.ip, req: c.req }, "apikey.user.create", "user", u.id, {
      username: u.username,
      role: u.role,
      via: "api",
      ref: c.key.id,
    });
    return one("user", ser.user(u), 201);
  } catch (e) {
    throw mapDbError(e);
  }
}

// ───────────── Tabel rute ─────────────

export const APPLICATION_ROUTES: PRoute[] = [
  // server
  {
    method: "GET", re: /^servers$/, kind: "PLTA", resource: "servers", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "server",
        () => prisma.server.count(),
        (skip, take) => prisma.server.findMany({ orderBy: { extId: "asc" }, skip, take, include: appServerInclude }),
        ser.server,
      ),
  },
  {
    method: "GET", re: new RegExp(`^servers/${ID}$`), kind: "PLTA", resource: "servers", need: "read",
    run: async ({ m }) => one("server", ser.server(await findServer(idParam(m, "id", parseId)))),
  },
  { method: "POST", re: /^servers$/, kind: "PLTA", resource: "servers", need: "write", run: createServer },
  { method: "DELETE", re: new RegExp(`^servers/${ID}$`), kind: "PLTA", resource: "servers", need: "write", run: deleteServer },

  // node
  {
    method: "GET", re: /^nodes$/, kind: "PLTA", resource: "nodes", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "node",
        () => prisma.node.count(),
        (skip, take) => prisma.node.findMany({ orderBy: { extId: "asc" }, skip, take, include: nodeInclude }),
        ser.node,
      ),
  },
  {
    method: "GET", re: new RegExp(`^nodes/${ID}$`), kind: "PLTA", resource: "nodes", need: "read",
    run: async ({ m }) => one("node", ser.node(await findNode(idParam(m, "id", parseId)))),
  },

  // lokasi
  {
    method: "GET", re: /^locations$/, kind: "PLTA", resource: "locations", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "location",
        () => prisma.location.count(),
        (skip, take) => prisma.location.findMany({ orderBy: { extId: "asc" }, skip, take }),
        ser.location,
      ),
  },
  {
    method: "GET", re: new RegExp(`^locations/${ID}$`), kind: "PLTA", resource: "locations", need: "read",
    run: async ({ m }) => {
      const l = await prisma.location.findUnique({ where: { extId: idParam(m, "id", parseId) } });
      if (!l) throw nfErr();
      return one("location", ser.location(l));
    },
  },

  // nest dan egg
  {
    method: "GET", re: /^nests$/, kind: "PLTA", resource: "nests", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "nest",
        () => prisma.nest.count(),
        (skip, take) => prisma.nest.findMany({ orderBy: { extId: "asc" }, skip, take }),
        ser.nest,
      ),
  },
  {
    method: "GET", re: new RegExp(`^nests/${ID}$`), kind: "PLTA", resource: "nests", need: "read",
    run: async ({ m }) => one("nest", ser.nest(await findNest(idParam(m, "id", parseId)))),
  },
  {
    method: "GET", re: new RegExp(`^nests/${ID}/eggs$`), kind: "PLTA", resource: "eggs", need: "read",
    run: async ({ req, m }) => {
      const nest = await findNest(idParam(m, "id", parseId));
      return paged(
        req,
        "egg",
        () => prisma.egg.count({ where: { nestId: nest.id } }),
        (skip, take) => prisma.egg.findMany({ where: { nestId: nest.id }, orderBy: { extId: "asc" }, skip, take, include: eggInclude }),
        ser.egg,
      );
    },
  },
  {
    method: "GET", re: new RegExp(`^nests/${ID}/eggs/(?<egg>\\d{1,10})$`), kind: "PLTA", resource: "eggs", need: "read",
    run: async ({ m }) => {
      const nest = await findNest(idParam(m, "id", parseId));
      const egg = await prisma.egg.findUnique({ where: { extId: idParam(m, "egg", parseId) }, include: eggInclude });
      if (!egg || egg.nestId !== nest.id) throw nfErr();
      return one("egg", ser.egg(egg));
    },
  },

  // pengguna
  {
    method: "GET", re: /^users$/, kind: "PLTA", resource: "users", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "user",
        () => prisma.user.count(),
        (skip, take) => prisma.user.findMany({ orderBy: { extId: "asc" }, skip, take, select: userSelect }),
        ser.user,
      ),
  },
  {
    method: "GET", re: new RegExp(`^users/${ID}$`), kind: "PLTA", resource: "users", need: "read",
    run: async ({ m }) => one("user", ser.user(await findUser(idParam(m, "id", parseId)))),
  },
  { method: "POST", re: /^users$/, kind: "PLTA", resource: "users", need: "write", run: createUser },
];
__KV_EOF__

emit 'apps/web/lib/papi-client.ts' <<'__KV_EOF__'
import { prisma, type User } from "@kenverse/db";
import { audit } from "./audit";
import { rpc } from "./rpc";
import { buildDaemonConfig } from "./servers";
import { appServerInclude, nfErr, noContent, one, paged, PErr, readJson, ser, vErr, type PCtx, type PRoute } from "./papi";
import { parsePowerSignal } from "./papi-core";

// Endpoint PLTC, setara /api/client milik Pterodactyl. Hanya server milik pemilik key.
// "identifier" server adalah 8 karakter hex (shortId), sama seperti di Pterodactyl.

const IDENT = "(?<id>[0-9a-f]{8})";

/** Identifier yang bukan milik pemilik key dianggap tidak ada (404), agar keberadaannya tidak bocor. */
async function ownedServer(user: User, identifier: string) {
  const s = await prisma.server.findFirst({
    where: { shortId: identifier, ownerId: user.id },
    include: appServerInclude,
  });
  if (!s) throw nfErr();
  return s;
}

const identOf = (c: PCtx): string => {
  const id = c.m.groups?.id ?? "";
  if (!/^[0-9a-f]{8}$/.test(id)) throw nfErr();
  return id;
};

async function power(c: PCtx): Promise<Response> {
  const signal = parsePowerSignal(await readJson(c.req));
  if (!signal) throw vErr("signal: must be one of start, stop, restart, or kill");

  const s = await ownedServer(c.user, identOf(c));
  if (s.suspended && signal !== "stop" && signal !== "kill") {
    throw new PErr(403, "AuthorizationException", "This server has been suspended. Contact an administrator.");
  }
  if (signal === "start" || signal === "restart") {
    // pastikan daemon memakai konfigurasi terbaru, sama seperti panel
    const fresh = await prisma.server.findUniqueOrThrow({ where: { id: s.id }, include: appServerInclude });
    await rpc(s.nodeId, "server.sync", buildDaemonConfig(fresh));
  }
  await rpc(s.nodeId, "server.power", { serverId: s.id, action: signal });
  await audit({ user: c.user, ip: c.ip, req: c.req }, `apikey.server.power.${signal}`, "server", s.id, {
    name: s.name,
    via: "api",
    ref: c.key.id,
  });
  return noContent();
}

export const CLIENT_ROUTES: PRoute[] = [
  {
    method: "GET", re: /^(servers)?$/, kind: "PLTC", resource: "servers", need: "read",
    run: ({ req, user }) =>
      paged(
        req,
        "server",
        () => prisma.server.count({ where: { ownerId: user.id } }),
        (skip, take) =>
          prisma.server.findMany({
            where: { ownerId: user.id },
            orderBy: { createdAt: "desc" },
            skip,
            take,
            include: appServerInclude,
          }),
        (s) => ser.clientServer(s, user),
      ),
  },
  {
    method: "GET", re: new RegExp(`^servers/${IDENT}$`), kind: "PLTC", resource: "servers", need: "read",
    run: async (c) => one("server", ser.clientServer(await ownedServer(c.user, identOf(c)), c.user)),
  },
  {
    method: "POST", re: new RegExp(`^servers/${IDENT}/power$`), kind: "PLTC", resource: "power", need: "write",
    run: power,
  },
  {
    method: "GET", re: /^account$/, kind: "PLTC", resource: "servers", need: "read",
    run: async (c) => one("user", ser.account(c.user)),
  },
];
__KV_EOF__

emit 'apps/web/lib/papi-core.ts' <<'__KV_EOF__'
// Logika murni untuk API kompatibel Pterodactyl (tanpa database, tanpa framework), supaya bisa diuji langsung.
// Jangan impor modul lain dari sini: file ini dijalankan oleh `node --experimental-strip-types --test`.

export const PAGE_DEFAULT = 50;
export const PAGE_MAX = 100;

/** Parameter ?page= dan ?per_page=. Nilai tidak valid dipakai default; per_page dibatasi 100. */
export function parsePagination(sp: URLSearchParams): { page: number; perPage: number } {
  const num = (v: string | null, d: number): number => {
    const n = Number.parseInt(v ?? "", 10);
    return Number.isFinite(n) && n > 0 ? n : d;
  };
  return { page: num(sp.get("page"), 1), perPage: Math.min(PAGE_MAX, num(sp.get("per_page"), PAGE_DEFAULT)) };
}

/** Objek meta.pagination seperti Pterodactyl. `links` dikosongkan: klien cukup memakai ?page=. */
export function pageMeta(total: number, page: number, perPage: number, count: number) {
  return {
    total,
    count,
    per_page: perPage,
    current_page: page,
    total_pages: Math.max(1, Math.ceil(total / perPage)),
    links: {},
  };
}

/** Pemetaan status HTTP ke kode error bergaya Pterodactyl. 409 (konflik) dikirim sebagai 422 seperti Pterodactyl. */
export function papiErrorFor(status: number): { status: number; code: string } {
  switch (status) {
    case 400: return { status, code: "BadRequestException" };
    case 401: return { status, code: "AuthenticationException" };
    case 403: return { status, code: "AuthorizationException" };
    case 404: return { status, code: "NotFoundHttpException" };
    case 405: return { status, code: "MethodNotAllowedHttpException" };
    case 409: return { status: 422, code: "ValidationException" };
    case 413: return { status, code: "RequestEntityTooLargeHttpException" };
    case 415: return { status, code: "UnsupportedMediaTypeHttpException" };
    case 429: return { status, code: "TooManyRequestsHttpException" };
    case 503: return { status, code: "ServiceUnavailableException" };
    case 504: return { status, code: "GatewayTimeoutException" };
    default: return { status: 500, code: "ServerErrorException" };
  }
}

/** ID angka dari path. Hanya digit positif; selain itu dianggap tidak ditemukan. */
export function parseId(raw: string): number | null {
  if (!/^\d{1,10}$/.test(raw)) return null;
  const n = Number(raw);
  return n > 0 ? n : null;
}

/** Sinyal power klien: body {"signal":"start"}. "action" juga diterima agar bot lama tidak rusak. */
export const POWER_SIGNALS = ["start", "stop", "restart", "kill"] as const;
export function parsePowerSignal(body: unknown): string | null {
  if (typeof body !== "object" || body === null) return null;
  const b = body as Record<string, unknown>;
  const v = b.signal ?? b.action;
  return typeof v === "string" && (POWER_SIGNALS as readonly string[]).includes(v) ? v : null;
}

/** Status server untuk klien, dalam huruf kecil seperti current_state Pterodactyl. */
export function clientState(status: string): string {
  return status.toLowerCase();
}

export interface PortRange {
  lo: number;
  hi: number;
}

/** Rentang port dari port_range Pterodactyl: "25565" atau "25565-25575". Melempar Error bila tidak valid. */
export function parsePortRanges(items: string[]): PortRange[] {
  return items.map((raw) => {
    const m = /^\s*(\d{1,5})(?:\s*-\s*(\d{1,5}))?\s*$/.exec(raw);
    if (!m) throw new Error(`"${raw}" tidak valid (contoh: 25565 atau 25565-25575)`);
    const lo = Number(m[1]);
    const hi = m[2] ? Number(m[2]) : lo;
    if (lo < 1 || hi > 65535 || lo > hi) throw new Error(`"${raw}" di luar 1-65535 atau rentang terbalik`);
    return { lo, hi };
  });
}

/** Port masuk rentang. Tanpa rentang berarti semua port diterima. */
export const portInRanges = (port: number, ranges: PortRange[]): boolean =>
  ranges.length === 0 || ranges.some((r) => port >= r.lo && port <= r.hi);

export interface DeployNode {
  id: string;
  locationExtId: number;
  maintenance: boolean;
  memFree: number;
  diskFree: number;
  /** alokasi yang belum dipakai server mana pun */
  allocs: { id: string; port: number }[];
}

/**
 * Pilih node dan alokasi untuk `deploy`. Node dicoba sesuai urutan yang diberikan (pemanggil mengurutkan).
 * Node dilewati bila maintenance, lokasinya tidak diminta, kapasitasnya kurang, atau tidak ada port yang cocok.
 */
export function pickDeployment(
  nodes: DeployNode[],
  q: { locations: number[]; memoryMb: number; diskMb: number; ranges: PortRange[] },
): { nodeId: string; allocationId: string } | null {
  for (const n of nodes) {
    if (n.maintenance) continue;
    if (!q.locations.includes(n.locationExtId)) continue;
    if (n.memFree < q.memoryMb || n.diskFree < q.diskMb) continue;
    const a = n.allocs.find((x) => portInRanges(x.port, q.ranges));
    if (a) return { nodeId: n.id, allocationId: a.id };
  }
  return null;
}

/**
 * Validasi limits dari permintaan, mengikuti Pterodactyl: 0 = tanpa batas (memori, disk, CPU);
 * swap -1 = swap tanpa batas, 0 = tanpa swap. Mengembalikan pesan error, atau null bila valid.
 */
export function limitsError(l: { memory: number; swap: number; disk: number; cpu: number }): string | null {
  if (l.memory !== 0 && (l.memory < 64 || l.memory > 4194304)) return "limits.memory: isi 0 (tanpa batas) atau 64 sampai 4194304 MB";
  if (l.swap < -1 || l.swap > 4194304) return "limits.swap: isi -1 (tanpa batas), 0 (tanpa swap), atau 1 sampai 4194304 MB";
  if (l.disk !== 0 && (l.disk < 100 || l.disk > 268435456)) return "limits.disk: isi 0 (tanpa batas) atau 100 sampai 268435456 MB";
  if (l.cpu !== 0 && (l.cpu < 5 || l.cpu > 6400)) return "limits.cpu: isi 0 (tanpa batas) atau 5 sampai 6400 (100 = 1 core)";
  return null;
}
__KV_EOF__

emit 'apps/web/lib/papi.ts' <<'__KV_EOF__'
import { ZodError } from "zod";
import { Prisma, type ApiKey, type User } from "@kenverse/db";
import { authenticateApiKey } from "./apikeys";
import type { KeyKind, Need } from "./apikey-core";
import { HttpError, getIp, mapDbError, rateLimit } from "./http";
import { clientState, pageMeta, papiErrorFor, parsePagination } from "./papi-core";

// Lapisan bersama API kompatibel Pterodactyl: envelope JSON, format error, autentikasi key, dan serializer.
// Rute konkret ada di papi-application.ts (PLTA, /api/application) dan papi-client.ts (PLTC, /api/client).

/** Error yang dikirim apa adanya dalam format Pterodactyl. */
export class PErr extends Error {
  constructor(
    public status: number,
    public code: string,
    detail: string,
  ) {
    super(detail);
  }
}
export const vErr = (detail: string): PErr => new PErr(422, "ValidationException", detail);
export const nfErr = (): PErr => new PErr(404, "NotFoundHttpException", "The requested resource does not exist on the system.");

const NO_STORE = { "Cache-Control": "no-store" };
const MAX_BODY = 64 * 1024;

function errorResponse(status: number, code: string, detail: string): Response {
  return Response.json({ errors: [{ code, status: String(status), detail }] }, { status, headers: NO_STORE });
}

function toErrorResponse(e: unknown, req: Request): Response {
  if (e instanceof PErr) return errorResponse(e.status, e.code, e.message);
  if (e instanceof HttpError) {
    const m = papiErrorFor(e.status);
    // teks 429 sama dengan Pterodactyl; teks lain dari HttpError dipakai apa adanya
    return errorResponse(m.status, m.code, e.status === 429 ? "Too many requests" : e.message);
  }
  if (e instanceof ZodError) {
    const i = e.issues[0];
    return errorResponse(422, "ValidationException", `${i.path.join(".") || "input"}: ${i.message}`);
  }
  const mapped = mapDbError(e);
  if (mapped !== e) return toErrorResponse(mapped, req);
  console.error("[papi]", req.method, new URL(req.url).pathname, e instanceof Error ? e.message : "error");
  return errorResponse(500, "ServerErrorException", "Terjadi kesalahan pada server.");
}

export interface PCtx {
  req: Request;
  user: User;
  key: ApiKey;
  ip: string;
  m: RegExpExecArray;
}

export interface PRoute {
  method: "GET" | "POST" | "DELETE";
  /** dicocokkan terhadap path setelah /api/application atau /api/client, tanpa garis miring di ujung */
  re: RegExp;
  kind: KeyKind;
  resource: string;
  need: Need;
  run: (c: PCtx) => Promise<Response>;
}

/** Titik masuk untuk route.ts: cocokkan path, cek metode, autentikasi key, lalu jalankan handler. */
export async function papiHandle(req: Request, scope: "application" | "client", routes: PRoute[]): Promise<Response> {
  try {
    const ip = getIp(req);
    await rateLimit(`papi:${ip}`, 300, 60);
    const rel = new URL(req.url).pathname.replace(new RegExp(`^/api/${scope}(/|$)`), "").replace(/\/+$/, "");
    const hits = routes.flatMap((r) => {
      const m = r.re.exec(rel);
      return m ? [{ r, m }] : [];
    });
    if (hits.length === 0) throw new PErr(404, "NotFoundHttpException", "The requested resource does not exist on the system.");
    const hit = hits.find((h) => h.r.method === req.method);
    if (!hit) throw new PErr(405, "MethodNotAllowedHttpException", "The method is not supported for this endpoint.");
    const { user, key } = await authenticateApiKey(req, hit.r.kind, hit.r.resource, hit.r.need);
    return await hit.r.run({ req, user, key, ip, m: hit.m });
  } catch (e) {
    return toErrorResponse(e, req);
  }
}

/** Baca body JSON. Body kosong dianggap objek kosong. */
export async function readJson(req: Request): Promise<unknown> {
  const text = await req.text();
  if (text.length > MAX_BODY) throw new PErr(413, "RequestEntityTooLargeHttpException", "The request body is too large.");
  if (!text.trim()) return {};
  try {
    return JSON.parse(text);
  } catch {
    throw new PErr(400, "BadRequestException", "The JSON data passed in the request appears to be malformed: Syntax error");
  }
}

/** Ambil ID angka dari parameter path, atau 404 bila bukan angka. */
export function idParam(m: RegExpExecArray, name: string, parse: (raw: string) => number | null): number {
  const n = parse(m.groups?.[name] ?? "");
  if (n === null) throw nfErr();
  return n;
}

export const one = (object: string, attributes: Record<string, unknown>, status = 200): Response =>
  Response.json({ object, attributes }, { status, headers: NO_STORE });

export const noContent = (): Response => new Response(null, { status: 204, headers: NO_STORE });

/** Daftar dengan paginasi ?page= dan ?per_page=, bentuk {object:"list", data:[...], meta:{pagination}}. */
export async function paged<T>(
  req: Request,
  object: string,
  count: () => Promise<number>,
  find: (skip: number, take: number) => Promise<T[]>,
  ser: (row: T) => Record<string, unknown>,
): Promise<Response> {
  const { page, perPage } = parsePagination(new URL(req.url).searchParams);
  const [total, rows] = await Promise.all([count(), find((page - 1) * perPage, perPage)]);
  return Response.json(
    {
      object: "list",
      data: rows.map((r) => ({ object, attributes: ser(r) })),
      meta: { pagination: pageMeta(total, page, perPage, rows.length) },
    },
    { headers: NO_STORE },
  );
}

// ───────────── Include dan tipe bersama ─────────────

export const appServerInclude = {
  egg: { include: { variables: true, nest: { select: { extId: true } } } },
  node: { include: { location: true } },
  owner: { select: { extId: true } },
  variables: true,
  allocations: true,
  primaryAllocation: true,
} satisfies Prisma.ServerInclude;
export type AppServer = Prisma.ServerGetPayload<{ include: typeof appServerInclude }>;

export const nodeInclude = { location: { select: { extId: true } } } satisfies Prisma.NodeInclude;
export const eggInclude = { nest: { select: { extId: true } } } satisfies Prisma.EggInclude;
export const userSelect = {
  id: true,
  extId: true,
  username: true,
  email: true,
  role: true,
  totpEnabled: true,
  createdAt: true,
  updatedAt: true,
} satisfies Prisma.UserSelect;

// ───────────── Serializer: baris database -> atribut seperti Pterodactyl ─────────────

/** Angka kapasitas node dengan overallocate, sama seperti di panel. */
export const nodeMemCap = (n: { memoryMb: number; memoryOverallocate: number }): number =>
  Math.floor((n.memoryMb * (100 + n.memoryOverallocate)) / 100);
export const nodeDiskCap = (n: { diskMb: number; diskOverallocate: number }): number =>
  Math.floor((n.diskMb * (100 + n.diskOverallocate)) / 100);

const limitsOf = (s: { memoryMb: number; swapMb: number; diskMb: number; cpuPercent: number }) => ({
  memory: s.memoryMb,
  swap: s.swapMb,
  disk: s.diskMb,
  io: 500,
  cpu: s.cpuPercent,
});

export const ser = {
  server: (s: AppServer) => ({
    id: s.extId,
    external_id: null,
    uuid: s.id,
    identifier: s.shortId,
    name: s.name,
    description: s.description ?? "",
    status: s.status === "INSTALLING" ? "installing" : s.status === "INSTALL_FAILED" ? "install_failed" : s.suspended ? "suspended" : null,
    suspended: s.suspended,
    limits: { ...limitsOf(s), threads: null, oom_disabled: true },
    feature_limits: { databases: 0, allocations: 1, backups: 0 },
    user: s.owner.extId,
    node: s.node.extId,
    allocation: s.primaryAllocation?.extId ?? null,
    nest: s.egg.nest?.extId ?? null,
    egg: s.egg.extId,
    container: {
      startup_command: s.startupOverride ?? s.egg.startup,
      image: s.imageOverride ?? s.egg.dockerImage,
      installed: s.installedAt ? 1 : 0,
      environment: {},
    },
    created_at: s.createdAt,
    updated_at: s.updatedAt,
  }),

  /** Server milik pemilik key (PLTC). Menyertakan identifier yang dipakai di /api/client. */
  clientServer: (s: AppServer, user: User) => {
    const prim = s.primaryAllocation ?? s.allocations[0];
    return {
      server_owner: s.ownerId === user.id,
      identifier: s.shortId,
      uuid: s.id,
      name: s.name,
      description: s.description ?? "",
      node: s.node.name,
      status: s.status === "INSTALLING" ? "installing" : s.status === "INSTALL_FAILED" ? "install_failed" : null,
      is_suspended: s.suspended,
      is_installing: s.status === "INSTALLING",
      current_state: clientState(s.status),
      limits: limitsOf(s),
      feature_limits: { databases: 0, allocations: 1, backups: 0 },
      allocation: prim ? { ip: prim.alias ?? prim.ip, port: prim.port } : null,
    };
  },

  node: (n: {
    extId: number; id: string; name: string; description: string | null; memoryMb: number; memoryOverallocate: number;
    diskMb: number; diskOverallocate: number; uploadLimitMb: number; maintenance: boolean; createdAt: Date; updatedAt: Date;
    location: { extId: number };
  }) => ({
    id: n.extId,
    uuid: n.id,
    name: n.name,
    description: n.description ?? "",
    location_id: n.location.extId,
    memory: n.memoryMb,
    memory_overallocate: n.memoryOverallocate,
    disk: n.diskMb,
    disk_overallocate: n.diskOverallocate,
    upload_size: n.uploadLimitMb,
    maintenance_mode: n.maintenance,
    created_at: n.createdAt,
    updated_at: n.updatedAt,
  }),

  location: (l: { extId: number; short: string; description: string | null; createdAt: Date }) => ({
    id: l.extId,
    short: l.short,
    long: l.description ?? "",
    created_at: l.createdAt,
    updated_at: l.createdAt,
  }),

  nest: (n: { extId: number; id: string; name: string; author: string | null; description: string | null; createdAt: Date }) => ({
    id: n.extId,
    uuid: n.id,
    author: n.author ?? "kenverse",
    name: n.name,
    description: n.description ?? "",
    created_at: n.createdAt,
    updated_at: n.createdAt,
  }),

  egg: (e: {
    extId: number; id: string; name: string; author: string | null; description: string | null; dockerImage: string;
    startup: string; createdAt: Date; updatedAt: Date; nest: { extId: number } | null;
  }) => ({
    id: e.extId,
    uuid: e.id,
    nest: e.nest?.extId ?? null,
    author: e.author ?? "kenverse",
    name: e.name,
    description: e.description ?? "",
    docker_image: e.dockerImage,
    startup: e.startup,
    created_at: e.createdAt,
    updated_at: e.updatedAt,
  }),

  /** Pengguna. Password dan secret 2FA tidak pernah ikut. */
  user: (u: { extId: number; id: string; username: string; email: string; role: string; totpEnabled: boolean; createdAt: Date; updatedAt: Date }) => ({
    id: u.extId,
    uuid: u.id,
    external_id: null,
    username: u.username,
    email: u.email,
    first_name: "",
    last_name: "",
    language: "en",
    root_admin: u.role === "ADMIN",
    "2fa": u.totpEnabled,
    created_at: u.createdAt,
    updated_at: u.updatedAt,
  }),

  account: (u: User) => ({
    id: u.extId,
    admin: u.role === "ADMIN",
    username: u.username,
    email: u.email,
    first_name: "",
    last_name: "",
    language: "en",
    "2fa_enabled": u.totpEnabled,
    created_at: u.createdAt,
    updated_at: u.updatedAt,
  }),
};
__KV_EOF__

emit 'apps/web/lib/protocol.ts' <<'__KV_EOF__'
// Versi protokol panel ↔ daemon. Harus sama dengan protocolVersion di daemon/cmd/kenverse-daemon/rpc.go.
// Bila node melaporkan versi lain (atau tidak mengenal perintah), panel meminta node diperbarui.
export const PROTOCOL_VERSION = 3;
__KV_EOF__

emit 'apps/web/lib/ptdl.ts' <<'__KV_EOF__'
// Konversi egg format Pterodactyl (PTDL_v1/PTDL_v2) <-> skema egg kenverse.
// Modul murni (tanpa database) agar bisa diuji langsung. Lihat juga docs/PROTOCOL.md.
import { z } from "zod";

export type RuleType = "string" | "number" | "boolean" | "enum";
export interface Rules {
  type: RuleType;
  required: boolean;
  min?: number;
  max?: number;
  regex?: string;
  options?: string[];
}
export interface DraftVar {
  name: string;
  description: string | null;
  envKey: string;
  defaultValue: string;
  rules: Rules;
  userViewable: boolean;
  userEditable: boolean;
}
export interface DraftEgg {
  name: string;
  description: string | null;
  author: string | null;
  dockerImage: string;
  startup: string;
  stopType: "COMMAND" | "SIGNAL";
  stopValue: string;
  startupDoneRegex: string | null;
  installImage: string | null;
  installScript: string | null;
  fileDenylist: string[];
  variables: DraftVar[];
}

const flag = z.union([z.boolean(), z.number(), z.string()]).nullable().optional();
const ptdlSchema = z
  .object({
    meta: z.object({ version: z.string().optional() }).passthrough().optional(),
    name: z.string().trim().min(1, "name kosong").max(100),
    author: z.string().nullable().optional(),
    description: z.string().nullable().optional(),
    docker_images: z.record(z.string()).nullable().optional(),
    docker_image: z.string().nullable().optional(),
    startup: z.string().min(1, "startup kosong"),
    config: z
      .object({ stop: z.string().nullable().optional(), startup: z.union([z.string(), z.record(z.unknown())]).nullable().optional() })
      .passthrough()
      .nullable()
      .optional(),
    scripts: z
      .object({
        installation: z.object({ script: z.string().nullable().optional(), container: z.string().nullable().optional() }).passthrough().nullable().optional(),
      })
      .passthrough()
      .nullable()
      .optional(),
    file_denylist: z.array(z.string()).nullable().optional(),
    variables: z
      .array(
        z
          .object({
            name: z.string().min(1, "nama variabel kosong"),
            description: z.string().nullable().optional(),
            env_variable: z.string().min(1, "env_variable kosong"),
            default_value: z.string().nullable().optional(),
            user_viewable: flag,
            user_editable: flag,
            rules: z.string().nullable().optional(),
          })
          .passthrough(),
      )
      .nullable()
      .optional(),
  })
  .passthrough();

const truthy = (v: unknown) => v === true || v === 1 || v === "1" || v === "true";

export function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/** Kebalikan escapeRegex: bila regex hanya berisi literal yang di-escape, kembalikan teks aslinya. */
export function unescapeRegexLiteral(re: string): string {
  const literal = re.replace(/\\([.*+?^${}()|[\]\\])/g, "$1");
  return escapeRegex(literal) === re ? literal : re;
}

/** Ubah string aturan Pterodactyl ("required|string|max:20") menjadi objek aturan kenverse. */
export function parseRules(s: string | null | undefined): Rules {
  const out: Rules = { type: "string", required: false };
  if (!s) return out;
  for (const raw of s.split("|")) {
    const t = raw.trim();
    if (!t) continue;
    const idx = t.indexOf(":");
    const key = idx === -1 ? t : t.slice(0, idx);
    const arg = idx === -1 ? "" : t.slice(idx + 1);
    switch (key) {
      case "required":
        out.required = true;
        break;
      case "string":
        out.type = "string";
        break;
      case "numeric":
      case "integer":
      case "number":
        out.type = "number";
        break;
      case "boolean":
        out.type = "boolean";
        break;
      case "in":
        out.type = "enum";
        out.options = arg.split(",").map((x) => x.trim()).filter(Boolean);
        break;
      case "min": {
        const n = Number(arg);
        if (Number.isFinite(n)) out.min = n;
        break;
      }
      case "max": {
        const n = Number(arg);
        if (Number.isFinite(n)) out.max = n;
        break;
      }
      case "regex": {
        const m = arg.match(/^\/(.*)\/([a-z]*)$/s);
        out.regex = m ? m[1] : arg;
        break;
      }
      default:
        break; // aturan lain (nullable, alpha_num, dll.) tidak punya padanan dan diabaikan
    }
  }
  return out;
}

/** Kebalikan parseRules: objek aturan kenverse -> string aturan Pterodactyl. */
export function buildRules(r: Rules): string {
  const parts: string[] = [r.required ? "required" : "nullable"];
  if (r.type === "enum") parts.push(`in:${(r.options ?? []).join(",")}`);
  else parts.push({ string: "string", number: "numeric", boolean: "boolean" }[r.type]);
  if (r.min !== undefined) parts.push(`min:${r.min}`);
  if (r.max !== undefined) parts.push(`max:${r.max}`);
  if (r.regex) parts.push(`regex:/${r.regex}/`);
  return parts.join("|");
}

function doneOf(startup: unknown): string | null {
  let o: unknown = startup;
  if (typeof startup === "string") {
    if (!startup.trim()) return null;
    try {
      o = JSON.parse(startup);
    } catch {
      return null;
    }
  }
  const done = (o as { done?: unknown } | null)?.done;
  const first = Array.isArray(done) ? done.find((x) => typeof x === "string" && x.length > 0) : done;
  return typeof first === "string" && first.length > 0 ? escapeRegex(first) : null;
}

function stopOf(s: string | null | undefined): { stopType: "COMMAND" | "SIGNAL"; stopValue: string } {
  const v = (s ?? "").trim();
  if (v.startsWith("^")) {
    const c = v.slice(1).toUpperCase();
    return { stopType: "SIGNAL", stopValue: c === "C" ? "SIGINT" : "SIGTERM" };
  }
  if (/^SIG[A-Z]+$/.test(v)) return { stopType: "SIGNAL", stopValue: v };
  return { stopType: "COMMAND", stopValue: v || "stop" };
}

/** Impor: JSON PTDL (v1/v2) -> draf egg kenverse. Melempar Error bila format tidak valid. */
export function ptdlToEgg(raw: unknown): DraftEgg {
  const j = ptdlSchema.parse(raw);
  const images = j.docker_images ? Object.values(j.docker_images) : [];
  const dockerImage = images[0] || j.docker_image || "";
  if (!dockerImage) throw new Error("docker_images kosong: egg Pterodactyl harus punya minimal satu image");
  const inst = j.scripts?.installation ?? null;
  return {
    name: j.name.trim(),
    description: j.description || null,
    author: j.author || null,
    dockerImage,
    startup: j.startup,
    ...stopOf(j.config?.stop),
    startupDoneRegex: doneOf(j.config?.startup),
    installImage: inst?.container || null,
    installScript: inst?.script || null,
    fileDenylist: j.file_denylist ?? [],
    variables: (j.variables ?? []).map((v) => ({
      name: v.name,
      description: v.description || null,
      envKey: v.env_variable,
      defaultValue: v.default_value ?? "",
      rules: parseRules(v.rules),
      userViewable: v.user_viewable === undefined || v.user_viewable === null ? true : truthy(v.user_viewable),
      userEditable: truthy(v.user_editable),
    })),
  };
}

export interface EggForExport {
  name: string;
  description: string | null;
  author: string | null;
  dockerImage: string;
  startup: string;
  stopType: "COMMAND" | "SIGNAL";
  stopValue: string;
  startupDoneRegex: string | null;
  installImage: string | null;
  installScript: string | null;
  fileDenylist: string[];
  variables: { name: string; description: string | null; envKey: string; defaultValue: string; rules: unknown; userViewable: boolean; userEditable: boolean }[];
}

/** Ekspor: egg kenverse -> JSON PTDL_v2 yang bisa diimpor ulang di Pterodactyl. */
export function eggToPtdl(e: EggForExport, now: Date = new Date()) {
  const stop = e.stopType === "SIGNAL" ? (e.stopValue === "SIGINT" ? "^C" : e.stopValue) : e.stopValue;
  return {
    _comment: "DIBUAT OTOMATIS OLEH KENVERSE SERVER CONTAINER — format PTDL_v2",
    meta: { version: "PTDL_v2" },
    exported_at: now.toISOString(),
    name: e.name,
    author: e.author || "kenverse",
    description: e.description || "",
    features: null,
    file_denylist: e.fileDenylist,
    docker_images: { [e.name]: e.dockerImage },
    startup: e.startup,
    config: {
      files: "{}",
      startup: JSON.stringify({ done: e.startupDoneRegex ? unescapeRegexLiteral(e.startupDoneRegex) : "", userInteraction: [] }),
      logs: "{}",
      stop,
    },
    scripts: {
      installation: { script: e.installScript || "", container: e.installImage || "alpine:3.4", entrypoint: "ash" },
    },
    variables: e.variables.map((v) => ({
      name: v.name,
      description: v.description || "",
      env_variable: v.envKey,
      default_value: v.defaultValue,
      user_viewable: v.userViewable,
      user_editable: v.userEditable,
      rules: buildRules({ type: "string", required: false, ...(v.rules as object) } as Rules),
    })),
  };
}
__KV_EOF__

emit 'apps/web/lib/toast-queue.ts' <<'__KV_EOF__'
// Antrean toast murni: dedupe pesan yang sama selagi masih tampil, dan batas jumlah tampil.
// Tanpa dependensi UI agar bisa diuji langsung.

export type ToastKind = "success" | "error" | "info";

export interface ToastItem {
  id: number;
  kind: ToastKind;
  text: string;
}

export const MAX_VISIBLE = 3;

/** Lama tampil sebelum hilang otomatis; error tampil lebih lama. */
export const DISMISS_MS: Record<ToastKind, number> = { success: 3500, info: 3500, error: 6000 };

export interface PushResult {
  items: ToastItem[];
  /** id toast yang ditampilkan (baru, atau yang sudah ada bila pesan sama) */
  id: number;
  /** false bila pesan sama sudah tampil dan hanya diperpanjang */
  created: boolean;
}

/**
 * Menambah toast. Bila jenis + teks yang sama masih tampil, tidak ditambahkan lagi:
 * toast yang ada dipakai ulang (pemanggil mengatur ulang timer hilangnya).
 * Bila lebih dari MAX_VISIBLE, toast paling lama dibuang.
 */
export function pushToast(items: ToastItem[], kind: ToastKind, text: string, nextId: number): PushResult {
  const dup = items.find((t) => t.kind === kind && t.text === text);
  if (dup) return { items, id: dup.id, created: false };
  const next = [...items, { id: nextId, kind, text }];
  return { items: next.slice(-MAX_VISIBLE), id: nextId, created: true };
}
__KV_EOF__

emit 'apps/web/lib/version.ts' <<'__KV_EOF__'
// Versi panel. Harus sama dengan "version" di package.json dan daemon/cmd/kenverse-daemon/main.go.
export const APP_VERSION = "0.3.21";
__KV_EOF__

emit 'docs/API.md' <<'__KV_EOF__'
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
__KV_EOF__

emit .kenverse-stage <<__KV_EOF__
FINAL
__KV_EOF__

ok "File: $CREATED baru, $UPDATED diperbarui, $UNCHANGED tidak berubah"
if [[ $UPDATED -gt 0 ]]; then
  info "Versi lama file yang diperbarui dicadangkan di: $BACKUP_DIR"
fi

# ═══════════════════════════ .env ═══════════════════════════
cd "$ROOT"

if [[ ! -f .env ]]; then
  cp .env.example .env
  ok ".env dibuat dari .env.example"
else
  info ".env sudah ada, tidak ditimpa (hanya secret kosong yang diisi)"
fi

for k in POSTGRES_PASSWORD REDIS_PASSWORD AUTH_SECRET ENCRYPTION_KEY WS_JWT_SECRET; do
  if grep -qE "^${k}=$" .env; then
    sed -i.bak "s|^${k}=\$|${k}=$(openssl rand -hex 32)|" .env && rm -f .env.bak
    ok "Secret $k dibuat"
  fi
done
chmod 600 .env
apply_config

# ═══════════════════════════ GIT ═══════════════════════════
if [[ ! -d .git ]]; then
  git init -q && ok "Repositori git diinisialisasi"
fi

# ═══════════════════════════ BUILD & JALANKAN ═══════════════════════════
preflight() {
  local free_mb mem_mb swap_mb
  free_mb="$(df -Pm "$ROOT" | awk 'NR==2{print $4}')"
  if [[ "${free_mb:-0}" -lt 6000 ]]; then
    warn "Disk bebas ${free_mb} MB (<6 GB). Build bisa gagal; bersihkan dengan: docker system prune -af"
  fi
  mem_mb="$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)"
  swap_mb="$(awk '/SwapTotal/{print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)"
  if [[ $((mem_mb + swap_mb)) -lt 3000 ]]; then
    warn "RAM+swap ${mem_mb}+${swap_mb} MB (<3 GB): build Next.js bisa kehabisan memori. Tambahkan swap."
  fi
}

wait_healthy() {
  local wp gp wb i
  wp="$(grep -E '^WEB_PORT=' .env | head -n1 | cut -d= -f2-)"; wp="${wp:-3000}"
  gp="$(grep -E '^GATEWAY_PORT=' .env | head -n1 | cut -d= -f2-)"; gp="${gp:-4000}"
  wb="$(grep -E '^WEB_BIND=' .env | head -n1 | cut -d= -f2-)"; wb="${wb:-127.0.0.1}"
  info "Menunggu web & gateway sehat..."
  for i in $(seq 1 "${KENVERSE_WAIT_TRIES:-90}"); do
    if curl -fsS --max-time 3 "http://$wb:$wp/api/health" >/dev/null 2>&1 && curl -fsS --max-time 3 "http://$wb:$gp/healthz" >/dev/null 2>&1; then
      ok "Web dan gateway sehat"; return 0
    fi
    sleep 2
  done
  warn "Web/gateway belum sehat setelah 3 menit. Cek: kenverse logs web  |  docker compose ps"
  return 1
}

# ───── Menyalakan stack dengan pencegahan, diagnosis, dan pemulihan otomatis ─────
# Alur: validasi config → secret terisi → postgres & redis sehat (bila gagal:
# diagnosis, hapus container, coba lagi) → migrasi → sisa stack.

envval() { grep -E "^$1=" .env 2>/dev/null | head -n1 | cut -d= -f2- || true; }

# status satu service: healthy | unhealthy | starting | running | exited | missing
svc_status() {
  local cid st
  cid="$(docker compose ps -a -q "$1" 2>/dev/null | head -n1 || true)"
  if [[ -z "$cid" ]]; then echo missing; return 0; fi
  st="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$cid" 2>/dev/null || true)"
  echo "${st:-missing}"
}

# tampilkan penyebab: hasil healthcheck terakhir + log terakhir service
svc_diag() {
  local s="$1" cid
  warn "Diagnosis '$s' (status: $(svc_status "$s"))"
  cid="$(docker compose ps -a -q "$s" 2>/dev/null | head -n1 || true)"
  if [[ -n "$cid" ]]; then
    docker inspect -f '{{range .State.Health.Log}}  healthcheck exit={{.ExitCode}}: {{.Output}}{{end}}' "$cid" 2>/dev/null | tail -n 3 || true
  fi
  docker compose logs --tail 30 "$s" 2>&1 | sed 's/^/    | /' || true
}

# tunggu service sehat (atau running untuk service tanpa healthcheck)
wait_svc() {
  local s="$1" max="${2:-120}" t=0 st
  while (( t < max )); do
    st="$(svc_status "$s")"
    case "$st" in
      healthy|running) return 0 ;;
      unhealthy|exited|dead|missing) return 1 ;;
    esac
    sleep 3; t=$((t + 3))
  done
  return 1
}

# pastikan satu service sehat; bila gagal: diagnosis → hapus container → nyalakan ulang
ensure_service() {
  local s="$1"
  docker compose up -d "$s" || warn "docker compose up $s mengembalikan error (dicoba ulang)"
  if wait_svc "$s" 120; then ok "$s sehat"; return 0; fi
  svc_diag "$s"
  warn "$s belum sehat. Pemulihan otomatis: hapus container lalu nyalakan ulang..."
  docker compose rm -sf "$s" >/dev/null 2>&1 || true
  docker compose up -d "$s" || warn "docker compose up $s (percobaan ulang) mengembalikan error"
  if wait_svc "$s" 120; then ok "$s sehat setelah pemulihan"; return 0; fi
  svc_diag "$s"
  die "$s tetap tidak sehat. Lihat diagnosis di atas. Setelah diperbaiki, jalankan ulang: bash kenverse-install.sh --install"
}

# Volume pgdata bisa tersisa dari instalasi sebelumnya (mis. yang gagal) dengan password
# lama. Postgres hanya memakai POSTGRES_PASSWORD saat volume masih kosong, jadi password
# role disamakan dengan .env. Koneksi lewat socket lokal di container memakai trust,
# sehingga tidak perlu password lama dan data tidak dihapus.
sync_db_password() {
  local pw; pw="$(envval POSTGRES_PASSWORD)"
  [[ "$pw" =~ ^[A-Za-z0-9]+$ ]] || die "POSTGRES_PASSWORD di .env harus berisi huruf/angka saja. Hapus baris itu lalu jalankan ulang installer."
  if docker compose exec -T postgres psql -U kenverse -d kenverse -v ON_ERROR_STOP=1 -q \
       -c "ALTER USER kenverse WITH PASSWORD '$pw';" >/dev/null 2>&1; then
    ok "Password database disamakan dengan .env (data tetap)"
  else
    svc_diag postgres
    die "Tidak bisa menyamakan password database. Lihat diagnosis di atas, lalu jalankan ulang installer."
  fi
}

start_stack() {
  # 1) konfigurasi harus valid sebelum menyentuh container
  local cfg
  if ! cfg="$(docker compose config -q 2>&1)"; then
    die "docker-compose.yml atau .env tidak valid:
$cfg"
  fi
  # 2) secret wajib terisi (mencegah postgres/redis jalan tanpa password)
  local k
  for k in POSTGRES_PASSWORD REDIS_PASSWORD AUTH_SECRET ENCRYPTION_KEY WS_JWT_SECRET; do
    [[ -n "$(envval "$k")" ]] || die "$k kosong di .env. Jalankan ulang installer agar secret dibuat otomatis."
  done
  # 3) data layer dulu; migrasi & aplikasi hanya setelah keduanya sehat
  ensure_service postgres
  ensure_service redis
  sync_db_password
  # 4) migrasi database (service sekali jalan)
  info "Menjalankan migrasi database..."
  docker compose up -d migrate || warn "docker compose up migrate mengembalikan error"
  local t=0
  while [[ "$(svc_status migrate)" == "running" ]] && (( t < 300 )); do sleep 3; t=$((t + 3)); done
  local mcid mrc
  mcid="$(docker compose ps -a -q migrate 2>/dev/null | head -n1 || true)"
  mrc="$(docker inspect -f '{{.State.ExitCode}}' "$mcid" 2>/dev/null || echo 1)"
  if [[ "$mrc" != "0" ]]; then
    svc_diag migrate
    die "Migrasi database gagal (exit $mrc). Lihat diagnosis di atas, lalu jalankan ulang installer."
  fi
  ok "Migrasi database selesai"
  # 5) sisa stack (web, gateway, caddy/tunnel)
  info "Menyalakan layanan aplikasi..."
  docker compose up -d || die "docker compose up gagal. Lihat: docker compose ps  dan  docker compose logs --tail 50"
}

deploy() {
  preflight
  info "Membangun image (5-15 menit di 2 vCPU/4 GB; berurutan agar hemat RAM)..."
  COMPOSE_PARALLEL_LIMIT=1 docker compose build \
    || die "Build gagal (lihat log di atas). Perbaiki lalu jalankan ulang script ini; aman diulang."
  # pastikan binary daemon benar-benar terbangun
  if ! docker run --rm --entrypoint sh kenverse-web -c 'test -s /app/daemon-bin/kenverse-daemon-linux-amd64 && test ! -f /app/daemon-bin/FAILED' >/dev/null 2>&1; then
    warn "Build daemon Go GAGAL. Panel tetap jalan, tetapi node belum bisa dipasang. Log build:"
    docker run --rm --entrypoint sh kenverse-web -c 'tail -n 30 /app/daemon-bin/build.log' 2>/dev/null || true
  else
    ok "Daemon Go terbangun (amd64 + arm64) dan lolos go vet/test"
  fi
  start_stack
  wait_healthy || true
  info "Mengisi lokasi & egg bawaan..."
  docker compose run --rm -T migrate node scripts/seed.mjs || warn "seed gagal (bisa diulang: kenverse restart / jalankan script ini lagi)"
  create_admin
  info "Membersihkan build cache..."
  docker builder prune -f >/dev/null 2>&1 || true
  docker image prune -f >/dev/null 2>&1 || true
}

if [[ $NO_START -eq 1 ]]; then
  warn "--no-start: build & start dilewati (jalankan: cd $ROOT && docker compose up -d --build)"
else
  deploy
fi
ADMIN_PASSWORD=""

# ═══════════════════════════ CLI ═══════════════════════════
install_cli() {
  if [[ ! "$ROOT" =~ ^[A-Za-z0-9_./-]+$ ]]; then
    warn "Path $ROOT berisi karakter khusus; CLI 'kenverse' tidak dipasang otomatis."; return 0
  fi
  local tmp; tmp="$(mktemp)"
  sed "s|@@PANEL_DIR@@|$ROOT|g" "$ROOT/apps/web/public/kenverse-cli.sh" >"$tmp"
  if [[ -w /usr/local/bin ]]; then
    install -m 755 "$tmp" /usr/local/bin/kenverse && ok "CLI terpasang: kenverse"
  elif command -v sudo >/dev/null 2>&1 && sudo install -m 755 "$tmp" /usr/local/bin/kenverse; then
    ok "CLI terpasang: kenverse"
  else
    warn "Tidak bisa menulis /usr/local/bin. Pasang manual: sudo install -m 755 $tmp /usr/local/bin/kenverse"
    return 0
  fi
  rm -f "$tmp"
}
install_cli

# ═══════════════════════════ RINGKASAN ═══════════════════════════
echo
ok "kenverse siap. Folder proyek: $ROOT"
if [[ -n "$PANEL_DOMAIN" ]]; then info "Panel: https://$PANEL_DOMAIN   (admin: $ADMIN_USER)"; fi
case "$MODE" in
  caddy) info "Caddy: arahkan DNS A/AAAA $PANEL_DOMAIN ke IP server ini dan buka port 80/443." ;;
  tunnel) print_tunnel_help ;;
  none) print_none_help ;;
esac
info "Periksa kesehatan: kenverse doctor   |   tambah node: Admin → Node → Node baru"
