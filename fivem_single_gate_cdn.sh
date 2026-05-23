#!/bin/bash

# ==============================================================================
# FIVEM SINGLE GATE + CDN INSTALLER
# - Single target only
# - Optional Gate TCP/UDP: PUBLIC_IP:GATE_PORT -> BACKEND_IP:BACKEND_PORT
# - Optional CDN cache: http://PUBLIC_IP/GATE_PORT/files -> BACKEND_IP:BACKEND_PORT/files
# - Ubuntu/Debian focused
# ==============================================================================

set -o pipefail

APP_NAME="fivem-single-gate-cdn"
CONFIG_DIR="/etc/${APP_NAME}"
CONFIG_FILE="${CONFIG_DIR}/config.conf"
BACKUP_DIR="/root/${APP_NAME}-backups"

NGINX_CONF="/etc/nginx/nginx.conf"
NGINX_STREAM_DIR="/etc/nginx/stream.d"
GATE_CONF="${NGINX_STREAM_DIR}/fivem_single_gate.conf"
CDN_CONF="/etc/nginx/conf.d/fivem_single_cdn.conf"
NGINX_LIMITS_DIR="/etc/systemd/system/nginx.service.d"
NGINX_LIMITS_CONF="${NGINX_LIMITS_DIR}/limits.conf"
SYSCTL_CONF="/etc/sysctl.d/99-fivem-single-gate-cdn.conf"

DEFAULT_BACKEND_PORT="30120"
DEFAULT_GATE_PORT="2208"
DEFAULT_CACHE_SIZE="80g"

PUBLIC_IP=""
BACKEND_IP=""
BACKEND_PORT="$DEFAULT_BACKEND_PORT"
GATE_PORT="$DEFAULT_GATE_PORT"
ENABLE_GATE="yes"
ENABLE_CDN="yes"
CACHE_SIZE="$DEFAULT_CACHE_SIZE"

print_info() { echo -e "\e[34m[INFO]\e[0m $1"; }
print_success() { echo -e "\e[32m[SUKSES]\e[0m $1"; }
print_warn() { echo -e "\e[33m[WARN]\e[0m $1"; }
print_error() { echo -e "\e[31m[ERROR]\e[0m $1"; }
print_fatal() { echo -e "\e[31m[FATAL]\e[0m $1"; exit 1; }

pause_enter() {
    echo ""
    read -r -p "Tekan ENTER untuk lanjut..."
}

require_root() {
    [ "$(id -u)" = "0" ] || print_fatal "Script harus dijalankan sebagai root."
}

is_valid_ipv4() {
    [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS='.'
    local a b c d oct
    read -r a b c d <<< "$1"
    for oct in "$a" "$b" "$c" "$d"; do
        [[ "$oct" =~ ^[0-9]+$ ]] || return 1
        [ "$oct" -ge 0 ] && [ "$oct" -le 255 ] || return 1
    done
}

is_valid_port() {
    [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

is_yes() {
    case "$1" in
        y|Y|yes|YES|Yes) return 0 ;;
        *) return 1 ;;
    esac
}

is_valid_size() {
    [[ "$1" =~ ^[0-9]+[kKmMgG]$ ]]
}

safe_id() {
    printf '%s' "$GATE_PORT" | tr -cd '0-9'
}

cache_dir() {
    echo "/srv/fivem-cache/$(safe_id)"
}

ensure_dirs() {
    mkdir -p "$CONFIG_DIR" "$BACKUP_DIR" "$NGINX_STREAM_DIR" "/etc/nginx/conf.d" "$NGINX_LIMITS_DIR"
}

backup_file() {
    local f="$1"
    local ts
    ts=$(date +%Y%m%d-%H%M%S)
    [ -e "$f" ] || return 0
    mkdir -p "$BACKUP_DIR"
    cp -a "$f" "${BACKUP_DIR}/$(basename "$f").${ts}.bak"
}

load_config() {
    if [ -f "$CONFIG_FILE" ]; then
        # shellcheck disable=SC1090
        source "$CONFIG_FILE"
    fi

    BACKEND_PORT=${BACKEND_PORT:-$DEFAULT_BACKEND_PORT}
    GATE_PORT=${GATE_PORT:-$DEFAULT_GATE_PORT}
    ENABLE_GATE=${ENABLE_GATE:-yes}
    ENABLE_CDN=${ENABLE_CDN:-yes}
    CACHE_SIZE=${CACHE_SIZE:-$DEFAULT_CACHE_SIZE}
}

save_config() {
    ensure_dirs
    cat > "$CONFIG_FILE" <<EOF
PUBLIC_IP="${PUBLIC_IP}"
BACKEND_IP="${BACKEND_IP}"
BACKEND_PORT="${BACKEND_PORT}"
GATE_PORT="${GATE_PORT}"
ENABLE_GATE="${ENABLE_GATE}"
ENABLE_CDN="${ENABLE_CDN}"
CACHE_SIZE="${CACHE_SIZE}"
EOF
    chmod 600 "$CONFIG_FILE"
}

detect_public_ip() {
    local ip
    ip=$(curl -4 -fsS --max-time 8 https://api.ipify.org 2>/dev/null || true)
    if is_valid_ipv4 "$ip"; then
        echo "$ip"
        return 0
    fi

    ip=$(curl -4 -fsS --max-time 8 https://ifconfig.me/ip 2>/dev/null || true)
    if is_valid_ipv4 "$ip"; then
        echo "$ip"
        return 0
    fi

    hostname -I 2>/dev/null | awk '{print $1}'
}

prompt_default() {
    local prompt="$1"
    local default="$2"
    local value
    read -r -p "${prompt} [${default}]: " value
    echo "${value:-$default}"
}

prompt_yes_no() {
    local prompt="$1"
    local default="$2"
    local value
    read -r -p "${prompt} [${default}]: " value
    value=${value:-$default}
    if is_yes "$value"; then
        echo "yes"
    else
        echo "no"
    fi
}

collect_install_inputs() {
    local detected
    load_config
    detected=$(detect_public_ip)
    PUBLIC_IP=$(prompt_default "Public IP VPS" "${PUBLIC_IP:-$detected}")
    BACKEND_IP=$(prompt_default "Backend FiveM IP" "${BACKEND_IP:-}")
    BACKEND_PORT=$(prompt_default "Backend FiveM Port" "${BACKEND_PORT:-$DEFAULT_BACKEND_PORT}")
    GATE_PORT=$(prompt_default "Gate Port / CDN ID" "${GATE_PORT:-$DEFAULT_GATE_PORT}")
    ENABLE_GATE=$(prompt_yes_no "Aktifkan Gate TCP/UDP?" "${ENABLE_GATE:-yes}")
    ENABLE_CDN=$(prompt_yes_no "Aktifkan CDN cache?" "${ENABLE_CDN:-yes}")
    if [ "$ENABLE_CDN" = "yes" ]; then
        CACHE_SIZE=$(prompt_default "Ukuran cache CDN" "${CACHE_SIZE:-$DEFAULT_CACHE_SIZE}")
    else
        CACHE_SIZE=${CACHE_SIZE:-$DEFAULT_CACHE_SIZE}
    fi

    validate_current_config
}

validate_current_config() {
    is_valid_ipv4 "$PUBLIC_IP" || { print_error "Public IP tidak valid."; return 1; }
    is_valid_ipv4 "$BACKEND_IP" || { print_error "Backend IP tidak valid."; return 1; }
    is_valid_port "$BACKEND_PORT" || { print_error "Backend port tidak valid."; return 1; }
    is_valid_port "$GATE_PORT" || { print_error "Gate port/CDN ID tidak valid."; return 1; }
    if [ "$ENABLE_GATE" != "yes" ] && [ "$ENABLE_CDN" != "yes" ]; then
        print_error "Minimal aktifkan Gate atau CDN."
        return 1
    fi
    if [ "$ENABLE_CDN" = "yes" ] && ! is_valid_size "$CACHE_SIZE"; then
        print_error "Cache size tidak valid. Contoh valid: 20g, 80g, 500m."
        return 1
    fi
}

install_packages() {
    print_info "Install dependency Nginx, stream module, curl, ufw..."
    apt-get update >/dev/null
    DEBIAN_FRONTEND=noninteractive apt-get install -y nginx libnginx-mod-stream curl ufw ca-certificates >/dev/null
    systemctl enable nginx >/dev/null 2>&1 || true
}

tune_nginx_conf() {
    print_info "Menyiapkan konfigurasi dasar Nginx..."
    ensure_dirs
    backup_file "$NGINX_CONF"

    if [ ! -f "$NGINX_CONF" ]; then
        cat > "$NGINX_CONF" <<'EOF'
user www-data;
worker_processes auto;
worker_rlimit_nofile 200000;
pid /run/nginx.pid;
include /etc/nginx/modules-enabled/*.conf;

events {
    worker_connections 65535;
    multi_accept on;
}

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;
    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 65;
    include /etc/nginx/conf.d/*.conf;
    include /etc/nginx/sites-enabled/*;
}

stream {
    include /etc/nginx/stream.d/*.conf;
}
EOF
        return
    fi

    if grep -qE '^worker_processes[[:space:]]+' "$NGINX_CONF"; then
        sed -i -E 's/^worker_processes[[:space:]]+[^;]+;/worker_processes auto;/' "$NGINX_CONF"
    fi

    if grep -qE '^worker_rlimit_nofile[[:space:]]+' "$NGINX_CONF"; then
        sed -i -E 's/^worker_rlimit_nofile[[:space:]]+[^;]+;/worker_rlimit_nofile 200000;/' "$NGINX_CONF"
    else
        awk 'NR==1{print; print "worker_rlimit_nofile 200000;"; next} {print}' "$NGINX_CONF" > "${NGINX_CONF}.tmp"
        mv "${NGINX_CONF}.tmp" "$NGINX_CONF"
    fi

    if grep -qE 'worker_connections[[:space:]]+[0-9]+;' "$NGINX_CONF"; then
        sed -i -E 's/worker_connections[[:space:]]+[0-9]+;/worker_connections 65535;/' "$NGINX_CONF"
    fi

    if grep -q '^[[:space:]]*# multi_accept on;' "$NGINX_CONF"; then
        sed -i 's/^[[:space:]]*# multi_accept on;/    multi_accept on;/' "$NGINX_CONF"
    elif ! grep -q 'multi_accept on;' "$NGINX_CONF"; then
        sed -i '/events[[:space:]]*{/a\    multi_accept on;' "$NGINX_CONF" || true
    fi

    if ! grep -qE '^[[:space:]]*stream[[:space:]]*\{' "$NGINX_CONF"; then
        cat >> "$NGINX_CONF" <<'EOF'

stream {
    include /etc/nginx/stream.d/*.conf;
}
EOF
    fi
}

tune_system() {
    print_info "Menerapkan tuning ringan..."
    mkdir -p "$NGINX_LIMITS_DIR"
    cat > "$NGINX_LIMITS_CONF" <<'EOF'
[Service]
LimitNOFILE=200000
EOF

    cat > "$SYSCTL_CONF" <<'EOF'
net.core.somaxconn = 65535
net.core.netdev_max_backlog = 250000
net.ipv4.ip_local_port_range = 1024 65535
net.ipv4.tcp_max_syn_backlog = 65535
net.ipv4.tcp_fin_timeout = 15
net.ipv4.udp_rmem_min = 8192
net.ipv4.udp_wmem_min = 8192
net.core.rmem_max = 134217728
net.core.wmem_max = 134217728
EOF

    systemctl daemon-reload
    sysctl --system >/dev/null 2>&1 || true
}

disable_default_site_if_needed() {
    if [ "$ENABLE_CDN" = "yes" ] && [ -L /etc/nginx/sites-enabled/default ]; then
        backup_file /etc/nginx/sites-available/default
        rm -f /etc/nginx/sites-enabled/default
    fi
}

write_gate_conf() {
    backup_file "$GATE_CONF"
    if [ "$ENABLE_GATE" != "yes" ]; then
        rm -f "$GATE_CONF"
        return
    fi

    cat > "$GATE_CONF" <<EOF
# Managed by ${APP_NAME}
# Gate: ${PUBLIC_IP}:${GATE_PORT} -> ${BACKEND_IP}:${BACKEND_PORT}

upstream fivem_single_backend {
    server ${BACKEND_IP}:${BACKEND_PORT} max_fails=3 fail_timeout=10s;
}

server {
    listen ${GATE_PORT};
    proxy_pass fivem_single_backend;
    proxy_connect_timeout 3s;
    proxy_timeout 1h;
    proxy_socket_keepalive on;
}

server {
    listen ${GATE_PORT} udp reuseport;
    proxy_pass fivem_single_backend;
    proxy_timeout 1m;
}
EOF
}

write_cdn_conf() {
    backup_file "$CDN_CONF"
    if [ "$ENABLE_CDN" != "yes" ]; then
        rm -f "$CDN_CONF"
        return
    fi

    local cid cdir
    cid=$(safe_id)
    cdir=$(cache_dir)
    mkdir -p "$cdir"

    cat > "$CDN_CONF" <<EOF
# Managed by ${APP_NAME}
# CDN: http://${PUBLIC_IP}/${cid}/files -> http://${BACKEND_IP}:${BACKEND_PORT}/files

proxy_cache_path ${cdir}
    levels=1:2
    keys_zone=fivem_single_cdn:100m
    max_size=${CACHE_SIZE}
    inactive=7d
    use_temp_path=off;

server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;

    access_log /var/log/nginx/fivem_single_cdn_access.log;
    error_log /var/log/nginx/fivem_single_cdn_error.log warn;

    client_max_body_size 0;

    location = / {
        add_header Content-Type text/plain;
        return 200 "FiveM CDN active. Use /${cid}/files/\\n";
    }

    location = /${cid}/files {
        return 301 /${cid}/files/;
    }

    location ^~ /${cid}/files/ {
        proxy_pass http://${BACKEND_IP}:${BACKEND_PORT}/files/;
        proxy_http_version 1.1;
        proxy_set_header Host ${BACKEND_IP}:${BACKEND_PORT};
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Connection "";

        proxy_cache fivem_single_cdn;
        proxy_cache_key "${cid}|\$uri|\$is_args\$args";
        proxy_cache_methods GET HEAD;
        proxy_cache_valid 200 206 301 302 7d;
        proxy_cache_valid 404 1m;
        proxy_cache_lock on;
        proxy_cache_lock_timeout 30s;
        proxy_cache_revalidate on;
        proxy_cache_use_stale error timeout updating http_500 http_502 http_503 http_504;

        proxy_ignore_headers Set-Cookie;
        proxy_hide_header Set-Cookie;
        proxy_buffering on;
        proxy_buffers 32 64k;
        proxy_busy_buffers_size 256k;
        proxy_max_temp_file_size 0;
        proxy_read_timeout 10m;
        proxy_send_timeout 10m;
        proxy_connect_timeout 5s;

        add_header X-FiveM-CDN "${cid}" always;
        add_header X-Cache-Status \$upstream_cache_status always;
        add_header Access-Control-Allow-Origin "*" always;
    }
}
EOF
}

setup_firewall() {
    print_info "Menyiapkan firewall..."
    ufw allow 22/tcp >/dev/null 2>&1 || true
    if [ "$ENABLE_GATE" = "yes" ]; then
        ufw allow "${GATE_PORT}/tcp" >/dev/null 2>&1 || true
        ufw allow "${GATE_PORT}/udp" >/dev/null 2>&1 || true
    fi
    if [ "$ENABLE_CDN" = "yes" ]; then
        ufw allow 80/tcp >/dev/null 2>&1 || true
    fi
    ufw --force enable >/dev/null 2>&1 || true
}

apply_nginx() {
    print_info "Validasi konfigurasi Nginx..."
    if ! nginx -t; then
        print_error "Konfigurasi Nginx tidak valid. File backup ada di ${BACKUP_DIR}."
        return 1
    fi

    print_info "Reload Nginx..."
    if systemctl reload nginx >/dev/null 2>&1; then
        print_success "Nginx berhasil direload."
    else
        systemctl restart nginx
        print_success "Nginx berhasil direstart."
    fi
}

install_or_reconfigure() {
    collect_install_inputs || return 1

    echo ""
    print_info "Ringkasan:"
    echo "Public IP    : $PUBLIC_IP"
    echo "Backend      : ${BACKEND_IP}:${BACKEND_PORT}"
    echo "Gate         : ${ENABLE_GATE} (${PUBLIC_IP}:${GATE_PORT})"
    echo "CDN          : ${ENABLE_CDN} (http://${PUBLIC_IP}/${GATE_PORT}/files)"
    echo "Cache Size   : ${CACHE_SIZE}"
    echo ""
    read -r -p "Lanjut install/reconfigure? [Y/n]: " ok
    ok=${ok:-Y}
    is_yes "$ok" || { print_warn "Dibatalkan."; return 0; }

    install_packages
    tune_nginx_conf
    tune_system
    disable_default_site_if_needed
    write_gate_conf
    write_cdn_conf
    setup_firewall
    save_config
    apply_nginx || return 1
    show_result
}

change_target() {
    load_config
    [ -n "$BACKEND_IP" ] || { print_error "Belum ada config. Jalankan Install / Reconfigure dulu."; return 1; }

    echo ""
    print_info "Target sekarang: ${BACKEND_IP}:${BACKEND_PORT}"
    BACKEND_IP=$(prompt_default "Backend FiveM IP baru" "$BACKEND_IP")
    BACKEND_PORT=$(prompt_default "Backend FiveM Port baru" "$BACKEND_PORT")
    validate_current_config || return 1

    write_gate_conf
    write_cdn_conf
    save_config
    apply_nginx || return 1

    if [ "$ENABLE_CDN" = "yes" ]; then
        read -r -p "Target berubah. Clear cache CDN sekarang? [Y/n]: " clear_now
        clear_now=${clear_now:-Y}
        is_yes "$clear_now" && clear_cache
    fi
    show_result
}

change_gate_port() {
    load_config
    [ -n "$BACKEND_IP" ] || { print_error "Belum ada config. Jalankan Install / Reconfigure dulu."; return 1; }

    local old_port old_cache
    old_port="$GATE_PORT"
    old_cache=$(cache_dir)
    echo ""
    print_info "Gate Port / CDN ID sekarang: ${GATE_PORT}"
    GATE_PORT=$(prompt_default "Gate Port / CDN ID baru" "$GATE_PORT")
    validate_current_config || return 1

    if [ "$old_port" != "$GATE_PORT" ] && [ "$ENABLE_CDN" = "yes" ]; then
        print_warn "CDN URL berubah dari /${old_port}/files ke /${GATE_PORT}/files."
        print_warn "Ingat update fileserver_add di server.cfg."
        [ -d "$old_cache" ] && print_warn "Cache lama masih ada di ${old_cache}; bisa dihapus manual jika tidak dipakai."
    fi

    write_gate_conf
    write_cdn_conf
    setup_firewall
    save_config
    apply_nginx || return 1
    show_result
}

clear_cache() {
    load_config
    local cdir
    cdir=$(cache_dir)
    if [ ! -d "$cdir" ]; then
        print_warn "Folder cache belum ada: ${cdir}"
        return 0
    fi
    print_info "Membersihkan cache: ${cdir}"
    find "$cdir" -mindepth 1 -maxdepth 3 -exec rm -rf {} + 2>/dev/null || rm -rf "${cdir:?}/"*
    mkdir -p "$cdir"
    print_success "Cache CDN dibersihkan."
}

remove_config() {
    load_config
    echo ""
    print_warn "Ini akan menghapus config gate/CDN single target dari Nginx."
    read -r -p "Lanjut hapus config? [y/N]: " ok
    is_yes "$ok" || { print_warn "Dibatalkan."; return 0; }

    backup_file "$GATE_CONF"
    backup_file "$CDN_CONF"
    rm -f "$GATE_CONF" "$CDN_CONF"
    apply_nginx || return 1
    print_success "Config gate/CDN dihapus. Cache tidak dihapus otomatis."
}

show_server_cfg() {
    load_config
    [ -n "$PUBLIC_IP" ] || PUBLIC_IP=$(detect_public_ip)
    echo ""
    echo "--- Tambahkan ke server.cfg FiveM target ---"
    echo "set adhesive_cdnKey \"${GATE_PORT}\""
    echo "fileserver_add \".*\" \"http://${PUBLIC_IP}/${GATE_PORT}/files\""
    echo "-------------------------------------------"
}

show_result() {
    echo ""
    echo "=============================================="
    echo "        HASIL FIVEM SINGLE GATE + CDN"
    echo "=============================================="
    if [ "$ENABLE_GATE" = "yes" ]; then
        echo "Gate aktif : ${PUBLIC_IP}:${GATE_PORT} -> ${BACKEND_IP}:${BACKEND_PORT}"
    else
        echo "Gate       : nonaktif"
    fi
    if [ "$ENABLE_CDN" = "yes" ]; then
        echo "CDN aktif  : http://${PUBLIC_IP}/${GATE_PORT}/files"
        echo "Origin CDN : http://${BACKEND_IP}:${BACKEND_PORT}/files"
        echo "Cache      : $(cache_dir) (${CACHE_SIZE})"
        show_server_cfg
    else
        echo "CDN        : nonaktif"
    fi
    echo "=============================================="
}

show_status() {
    load_config
    echo ""
    echo "=============================================="
    echo "        STATUS FIVEM SINGLE GATE + CDN"
    echo "=============================================="
    echo "Config file : $CONFIG_FILE"
    echo "Nginx       : $(systemctl is-active nginx 2>/dev/null || echo unknown)"
    echo "Nginx test  : $(nginx -t >/dev/null 2>&1 && echo OK || echo FAIL)"
    echo "Public IP   : ${PUBLIC_IP:-unknown}"
    echo "Backend     : ${BACKEND_IP:-unset}:${BACKEND_PORT:-unset}"
    echo "Gate        : ${ENABLE_GATE:-no} port ${GATE_PORT:-unset}"
    echo "CDN         : ${ENABLE_CDN:-no} http://${PUBLIC_IP:-PUBLIC_IP}/${GATE_PORT:-ID}/files"
    echo "Cache dir   : $(cache_dir)"
    echo "Disk        : $(df -h / 2>/dev/null | awk 'NR==2{print $4 " free of " $2}')"
    echo ""

    if [ "${ENABLE_GATE:-no}" = "yes" ] && is_valid_port "$GATE_PORT"; then
        echo "--- Listening gate port ---"
        ss -lntu | grep -E ":${GATE_PORT}\b" || echo "(belum listening)"
    fi

    if [ "${ENABLE_CDN:-no}" = "yes" ]; then
        echo ""
        echo "--- CDN local check ---"
        curl -I -m 8 "http://127.0.0.1/${GATE_PORT}/files/" 2>/dev/null | sed -n '1,8p' || echo "(curl gagal)"
    fi

    if [ -n "${BACKEND_IP:-}" ] && is_valid_port "${BACKEND_PORT:-0}"; then
        echo ""
        echo "--- Backend TCP check ---"
        if timeout 5 bash -lc "</dev/tcp/${BACKEND_IP}/${BACKEND_PORT}" 2>/dev/null; then
            echo "Backend TCP OK"
        else
            echo "Backend TCP gagal/tidak merespons TCP"
        fi
    fi
    echo "=============================================="
}

main_menu() {
    while true; do
        load_config
        echo ""
        echo "=============================================="
        echo "      FIVEM SINGLE GATE + CDN INSTALLER"
        echo "=============================================="
        echo "1. Install / Reconfigure Gate + CDN"
        echo "2. Ubah Target Server"
        echo "3. Ubah Gate Port / CDN ID"
        echo "4. Show Status"
        echo "5. Show server.cfg Lines"
        echo "6. Clear CDN Cache"
        echo "7. Remove Gate/CDN Config"
        echo "0. Exit"
        echo "=============================================="
        read -r -p "Pilih menu: " choice

        case "$choice" in
            1) install_or_reconfigure; pause_enter ;;
            2) change_target; pause_enter ;;
            3) change_gate_port; pause_enter ;;
            4) show_status; pause_enter ;;
            5) show_server_cfg; pause_enter ;;
            6) clear_cache; pause_enter ;;
            7) remove_config; pause_enter ;;
            0) exit 0 ;;
            *) print_error "Pilihan tidak valid."; pause_enter ;;
        esac
    done
}

require_root
ensure_dirs
main_menu

