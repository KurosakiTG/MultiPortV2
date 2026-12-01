#!/bin/bash
# Shared helpers for MultiPortV2

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

GREEN="\033[1;92m"
RED="\033[1;31m"
YELLOW="\033[1;33m"
BLUE="\033[1;36m"
GRAY="\033[1;30m"
WHITE="\033[1;37m"
GREENBG="\033[42;30m"
NC="\033[0m"

MULTIV2_DIR="/etc/multiv2"
MULTIV2_DB_DIR="${MULTIV2_DIR}/db"
MULTIV2_USAGE_DIR="${MULTIV2_DIR}/usage"
MULTIV2_LOG_DIR="/var/log/multiv2"
XRAY_BIN="/usr/local/sbin/xray"
XRAY_CFG="/etc/xray/config.json"

[[ -f "${MULTIV2_DIR}/telegram.env" ]] && source "${MULTIV2_DIR}/telegram.env" || true

ui_line() {
    echo -e "${YELLOW}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

ui_header() {
    clear
    ui_line
    echo -e "  ${GREEN}$1${NC}"
    ui_line
}

print_ok() {
    echo -e "${GREEN}[OK]${NC} $1"
}

print_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

print_err() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

pause_menu() {
    echo ""
    read -n 1 -s -r -p "Press any key to continue..."
    echo ""
}

get_domain() {
    tr -d '[:space:]' </etc/xray/domain 2>/dev/null || tr -d '[:space:]' </root/domain 2>/dev/null || echo "unknown"
}

get_ns() {
    tr -d '[:space:]' </etc/xray/dns 2>/dev/null || tr -d '[:space:]' </etc/slowdns/nameserver 2>/dev/null || echo "-"
}

get_pubkey() {
    tr -d '[:space:]' </etc/slowdns/server.pub 2>/dev/null || echo "-"
}

get_city() {
    cat /etc/xray/city 2>/dev/null | head -n1 || echo "-"
}

get_isp() {
    cat /etc/xray/isp 2>/dev/null | head -n1 || echo "-"
}

get_ip() {
    if [[ -s /etc/multiv2/public_ip ]]; then
        tr -d '[:space:]' </etc/multiv2/public_ip
        return 0
    fi
    local ip
    ip=$(curl -fsSL --max-time 4 https://api.ipify.org 2>/dev/null || \
         curl -fsSL --max-time 4 https://ipv4.icanhazip.com 2>/dev/null || \
         hostname -I 2>/dev/null | awk '{print $1}')
    printf '%s' "${ip:-0.0.0.0}" | tr -d '[:space:]'
}

svc_active() {
    systemctl is-active --quiet "$1" 2>/dev/null
}

svc_badge() {
    if svc_active "$1"; then
        echo -e "${GREEN}Online${NC}"
    else
        echo -e "${RED}Offline${NC}"
    fi
}

send_telegram() {
    local text="$1"
    local token="${TELEGRAM_BOT_TOKEN:-}"
    local chat_id="${TELEGRAM_CHAT_ID:-}"
    if [[ -n "$token" && -n "$chat_id" ]]; then
        curl -fsSL --max-time 10 \
            -d "chat_id=${chat_id}" \
            -d "disable_web_page_preview=1" \
            -d "parse_mode=html" \
            --data-urlencode "text=${text}" \
            "https://api.telegram.org/bot${token}/sendMessage" >/dev/null 2>&1 || true
    fi
}

bytes_to_human() {
    local b="${1:-0}"
    if [[ "$b" -le 0 ]]; then
        echo "Unlimited"
        return
    fi
    awk -v b="$b" 'BEGIN {
        if (b >= 1073741824) printf "%.2f GB", b/1073741824;
        else if (b >= 1048576) printf "%.2f MB", b/1048576;
        else printf "%.2f KB", b/1024;
    }'
}
