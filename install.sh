#!/bin/bash
# MultiPortV2 Automated Installer
# Target OS: Ubuntu 22.04, Ubuntu 24.04, Debian 11, Debian 12 (x86_64)

set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

REPO="${MULTIV2_REPO:-https://raw.githubusercontent.com/KurosakiTG/MultiPortV2/main/}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || echo "")"
if [[ -n "$SCRIPT_DIR" && -f "${SCRIPT_DIR}/config/xray-config.json" ]]; then
    export MULTIV2_SRC="$SCRIPT_DIR"
else
    export MULTIV2_SRC=""
fi

GREEN="\033[1;92m"
RED="\033[1;31m"
YELLOW="\033[1;33m"
BLUE="\033[1;36m"
NC="\033[0m"

log_step() { echo -e "${YELLOW}==> ${BLUE}$1${NC}"; }
log_ok()   { echo -e "${GREEN}[OK]${NC} $1"; }
log_err()  { echo -e "${RED}[ERROR]${NC} $1" >&2; }

fetch_file() {
    local rel="$1"
    local dest="$2"
    mkdir -p "$(dirname "$dest")"
    if [[ -n "$MULTIV2_SRC" && -f "${MULTIV2_SRC}/${rel}" ]]; then
        cp -f "${MULTIV2_SRC}/${rel}" "$dest"
    else
        curl -fsSL "${REPO}${rel}" -o "$dest"
    fi
}

check_environment() {
    if [[ "$EUID" -ne 0 ]]; then
        log_err "Run this installer as root."
        exit 1
    fi

    if [[ "$(uname -m)" != "x86_64" ]]; then
        log_err "Unsupported architecture: $(uname -m). x86_64 is required for prebuilt binaries."
        exit 1
    fi

    if [[ -f /etc/os-release ]]; then
        source /etc/os-release
        case "${ID:-}:${VERSION_ID:-}" in
            ubuntu:22.04|ubuntu:24.04|debian:11|debian:12)
                log_ok "Detected supported OS: ${PRETTY_NAME:-$ID $VERSION_ID}"
                ;;
            *)
                if [[ "${FORCE_OS:-0}" != "1" ]]; then
                    log_err "Unsupported OS: ${PRETTY_NAME:-unknown}. Supported: Ubuntu 22.04/24.04, Debian 11/12 (set FORCE_OS=1 to override)."
                    exit 1
                fi
                ;;
        esac
    fi
}

setup_domain() {
    log_step "Configuring server domain"
    local dom="${DOMAIN:-}"
    if [[ -z "$dom" && -s /etc/xray/domain ]]; then
        dom=$(tr -d '[:space:]' </etc/xray/domain)
    fi
    if [[ -z "$dom" ]]; then
        read -rp "Enter domain pointing to this VPS IP: " dom
    fi
    dom=$(printf '%s' "$dom" | tr -d '[:space:]')
    if [[ -z "$dom" ]]; then
        log_err "Domain cannot be empty."
        exit 1
    fi
    mkdir -p /etc/xray /etc/multiv2/db /etc/multiv2/usage /var/log/xray /var/log/multiv2 /var/www/html /etc/websocket
    echo "$dom" >/root/domain
    echo "$dom" >/etc/xray/domain
    export DOMAIN="$dom"
    log_ok "Domain set to ${DOMAIN}"
}

install_packages() {
    log_step "Installing required packages"
    apt-get autoremove -y apache2 ufw firewalld exim4 >/dev/null 2>&1 || true

    echo "iptables-persistent iptables-persistent/autosave_v4 boolean true" | debconf-set-selections
    echo "iptables-persistent iptables-persistent/autosave_v6 boolean true" | debconf-set-selections

    apt-get update -y
    apt-get install -y \
        curl wget jq unzip zip p7zip-full openssl socat cron lsof \
        net-tools dnsutils netcat-openbsd iptables iptables-persistent \
        netfilter-persistent conntrack fail2ban tuned nginx haproxy \
        dropbear ca-certificates vnstat python3

    ln -sf /usr/bin/python3 /usr/bin/python

    # Save Geo/IP metadata
    mkdir -p /etc/xray /etc/multiv2
    curl -fsSL --max-time 6 https://api.ipify.org >/etc/multiv2/public_ip 2>/dev/null || true
    curl -fsSL --max-time 6 https://ipinfo.io/city >/etc/xray/city 2>/dev/null || echo "Unknown" >/etc/xray/city
    curl -fsSL --max-time 6 https://ipinfo.io/org 2>/dev/null | cut -d' ' -f2- >/etc/xray/isp || echo "Unknown" >/etc/xray/isp

    log_ok "Base packages installed"
}

setup_sysctl() {
    log_step "Applying kernel network & conntrack tuning"
    cat >/etc/sysctl.d/99-multiv2.conf <<'EOF'
net.ipv4.ip_forward = 1
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.netfilter.nf_conntrack_max = 262144
net.netfilter.nf_conntrack_tcp_timeout_established = 86400
net.netfilter.nf_conntrack_tcp_timeout_time_wait = 30
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
EOF
    modprobe nf_conntrack >/dev/null 2>&1 || true
    sysctl --system >/dev/null 2>&1 || true
    log_ok "Kernel sysctl applied"
}

install_ssl() {
    log_step "Issuing TLS certificate via acme.sh for ${DOMAIN}"
    if [[ "${FORCE_SSL:-0}" != "1" && -s /etc/xray/xray.crt && -s /etc/xray/xray.key ]] && \
       openssl x509 -in /etc/xray/xray.crt -noout -checkend 604800 >/dev/null 2>&1 && \
       openssl x509 -in /etc/xray/xray.crt -noout -text 2>/dev/null | grep -q "DNS:${DOMAIN}"; then
        mkdir -p /etc/haproxy
        cat /etc/xray/xray.crt /etc/xray/xray.key >/etc/haproxy/xray.pem
        chmod 600 /etc/haproxy/xray.pem
        log_ok "Existing valid TLS certificate reused for ${DOMAIN}"
        return 0
    fi

    systemctl stop nginx >/dev/null 2>&1 || true
    systemctl stop haproxy >/dev/null 2>&1 || true

    local blocker
    blocker=$(lsof -ti tcp:80 2>/dev/null | head -n1 || true)
    [[ -n "$blocker" ]] && kill "$blocker" >/dev/null 2>&1 || true

    rm -rf /root/.acme.sh
    mkdir -p /root/.acme.sh
    fetch_file "bin/acme.sh" /root/.acme.sh/acme.sh
    chmod +x /root/.acme.sh/acme.sh

    /root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
    /root/.acme.sh/acme.sh --register-account -m "admin@${DOMAIN}" >/dev/null 2>&1 || true
    if /root/.acme.sh/acme.sh --issue -d "$DOMAIN" --standalone -k ec-256 && \
       /root/.acme.sh/acme.sh --installcert -d "$DOMAIN" \
           --fullchainpath /etc/xray/xray.crt \
           --keypath /etc/xray/xray.key \
           --ecc; then
        log_ok "SSL certificate installed"
    else
        echo -e "${YELLOW}[WARN]${NC} Let's Encrypt SSL failed for ${DOMAIN}; generating self-signed fallback certificate."
        echo -e "${YELLOW}[WARN]${NC} You can issue a real SSL cert later via: menu -> Change Domain / SSL"
        openssl req -x509 -nodes -days 365 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
            -subj "/CN=${DOMAIN}" \
            -keyout /etc/xray/xray.key \
            -out /etc/xray/xray.crt >/dev/null 2>&1
    fi

    chmod 644 /etc/xray/xray.crt
    chmod 644 /etc/xray/xray.key
    mkdir -p /etc/haproxy
    cat /etc/xray/xray.crt /etc/xray/xray.key >/etc/haproxy/xray.pem
    chmod 600 /etc/haproxy/xray.pem
}

install_xray() {
    log_step "Installing Xray-core and Xray config"
    local xray_ver="${XRAY_VERSION:-v26.11.9}"
    local tmp_dir url
    tmp_dir=$(mktemp -d /tmp/xray.XXXXXX)
    url="https://github.com/XTLS/Xray-core/releases/download/${xray_ver}/Xray-linux-64.zip"

    if ! curl -fsSL "$url" -o "${tmp_dir}/xray.zip"; then
        xray_ver=$(curl -fsSL https://api.github.com/repos/XTLS/Xray-core/releases/latest | jq -r '.tag_name')
        url="https://github.com/XTLS/Xray-core/releases/download/${xray_ver}/Xray-linux-64.zip"
        curl -fsSL "$url" -o "${tmp_dir}/xray.zip"
    fi

    unzip -qo "${tmp_dir}/xray.zip" -d "$tmp_dir"
    install -m 755 "${tmp_dir}/xray" /usr/local/sbin/xray
    mkdir -p /usr/local/share/xray
    install -m 644 "${tmp_dir}/geoip.dat" /usr/local/share/xray/geoip.dat
    install -m 644 "${tmp_dir}/geosite.dat" /usr/local/share/xray/geosite.dat
    rm -rf "$tmp_dir"

    touch /var/log/xray/access.log /var/log/xray/error.log
    chown -R www-data:www-data /var/log/xray
    chmod 664 /var/log/xray/*.log

    fetch_file "config/xray-config.json" /etc/xray/config.json
    chmod 644 /etc/xray/config.json
    /usr/local/sbin/xray run -test -config /etc/xray/config.json

    fetch_file "systemd/xray.service" /etc/systemd/system/xray.service
    fetch_file "systemd/xray-limit@.service" /etc/systemd/system/xray-limit@.service
    fetch_file "systemd/ssh-limit.service" /etc/systemd/system/ssh-limit.service
    log_ok "Xray-core (${xray_ver}) configured"
}

install_ssh_dropbear_ws_badvpn() {
    log_step "Configuring OpenSSH, Dropbear, WebSocket Bridge, and BadVPN"
    grep -qxF "/bin/false" /etc/shells || echo "/bin/false" >>/etc/shells
    grep -qxF "/usr/sbin/nologin" /etc/shells || echo "/usr/sbin/nologin" >>/etc/shells

    fetch_file "config/banner" /etc/banner
    chmod 644 /etc/banner

    fetch_file "config/sshd_config" /etc/ssh/sshd_config
    chmod 644 /etc/ssh/sshd_config

    # Ubuntu 24.04 uses socket-activated ssh.socket which ignores extra Port lines in sshd_config
    if systemctl list-unit-files ssh.socket >/dev/null 2>&1; then
        systemctl disable --now ssh.socket >/dev/null 2>&1 || true
    fi
    systemctl enable --now ssh >/dev/null 2>&1 || systemctl enable --now sshd >/dev/null 2>&1 || true
    systemctl restart ssh >/dev/null 2>&1 || systemctl restart sshd >/dev/null 2>&1 || true

    fetch_file "config/dropbear" /etc/default/dropbear
    chmod 644 /etc/default/dropbear
    if [[ -d /etc/dropbear ]]; then
        cp -f /etc/default/dropbear /etc/dropbear/dropbear.conf
    fi
    systemctl enable --now dropbear >/dev/null 2>&1 || true
    systemctl restart dropbear >/dev/null 2>&1 || true

    fetch_file "bin/ws" /usr/local/sbin/ws
    chmod 755 /usr/local/sbin/ws
    fetch_file "config/tun.conf" /etc/websocket/tun.conf
    chmod 644 /etc/websocket/tun.conf
    fetch_file "systemd/ws.service" /etc/systemd/system/ws.service
    fetch_file "scripts/ws-py.py" /usr/local/lib/multiv2/ws-py.py
    chmod 755 /usr/local/lib/multiv2/ws-py.py
    fetch_file "systemd/ws-py.service" /etc/systemd/system/ws-py.service

    fetch_file "bin/badvpn" /usr/local/sbin/badvpn
    chmod 755 /usr/local/sbin/badvpn
    fetch_file "systemd/badvpn@.service" /etc/systemd/system/badvpn@.service
    log_ok "SSH, Dropbear, WS Bridge, and BadVPN configured"
}

install_proxies() {
    log_step "Configuring HAProxy, Nginx, and Squid"
    fetch_file "config/haproxy.cfg" /etc/haproxy/haproxy.cfg
    haproxy -c -f /etc/haproxy/haproxy.cfg

    fetch_file "config/nginx.conf" /etc/nginx/nginx.conf
    fetch_file "config/xray-nginx.conf" /etc/nginx/conf.d/xray.conf
    sed -i "s/__DOMAIN__/${DOMAIN}/g" /etc/nginx/conf.d/xray.conf
    rm -f /etc/nginx/sites-enabled/default /etc/nginx/conf.d/default.conf

    # Adapt http2 directive automatically if Nginx >= 1.25.1
    local ng_ver
    ng_ver=$(nginx -v 2>&1 | sed -n 's/.*nginx\/\([0-9.]*\).*/\1/p')
    if [[ -n "$ng_ver" ]] && dpkg --compare-versions "$ng_ver" ge "1.25.1"; then
        sed -i -E 's/listen (.*) http2(.*);/listen \1\2;\n    http2 on;/g' /etc/nginx/conf.d/xray.conf
    fi
    nginx -t

    fetch_file "config/index.html" /var/www/html/index.html
    log_ok "HAProxy and Nginx configured"
}

install_slowdns() {
    mkdir -p /usr/local/lib/multiv2

    log_step "Configuring SlowDNS (dnstt)"
    local tmp_dns
    tmp_dns=$(mktemp /tmp/setup-dns.XXXXXX.sh)
    fetch_file "slowdns/setup-slowdns.sh" "$tmp_dns"
    cp -f "$tmp_dns" /usr/local/lib/multiv2/setup-slowdns.sh
    chmod 755 /usr/local/lib/multiv2/setup-slowdns.sh
    bash "$tmp_dns"
    rm -f "$tmp_dns"
    log_ok "SlowDNS configured"
}

install_scripts_and_cron() {
    log_step "Installing MultiPortV2 management CLI & cron jobs"
    mkdir -p /usr/local/lib/multiv2 /etc/multiv2/db /etc/multiv2/usage

    fetch_file "bin/speedtest" /usr/local/sbin/speedtest
    chmod 755 /usr/local/sbin/speedtest

    fetch_file "scripts/lib/common.sh" /usr/local/lib/multiv2/common.sh
    fetch_file "scripts/lib/xray-mgr.sh" /usr/local/lib/multiv2/xray-mgr.sh
    fetch_file "scripts/lib/ssh-mgr.sh" /usr/local/lib/multiv2/ssh-mgr.sh
    fetch_file "scripts/limit-ssh.sh" /usr/local/lib/multiv2/limit-ssh.sh
    fetch_file "scripts/limit-xray.sh" /usr/local/lib/multiv2/limit-xray.sh
    fetch_file "scripts/menu-ssh.sh" /usr/local/lib/multiv2/menu-ssh.sh
    fetch_file "scripts/menu-xray.sh" /usr/local/lib/multiv2/menu-xray.sh
    fetch_file "scripts/menu-system.sh" /usr/local/lib/multiv2/menu-system.sh
    fetch_file "scripts/menu.sh" /usr/local/sbin/menu
    fetch_file "scripts/xp.sh" /usr/local/sbin/xp

    chmod 755 /usr/local/lib/multiv2/*.sh /usr/local/sbin/menu /usr/local/sbin/xp

    for f in ssh vless vmess trojan shadowsocks; do
        touch "/etc/multiv2/db/${f}.db"
    done

    # Convenient CLI shortcuts
    ln -sf /usr/local/lib/multiv2/menu-ssh.sh /usr/local/sbin/ssh-menu
    for p in vless vmess trojan shadowsocks; do
        printf '#!/bin/bash\nexec /usr/local/lib/multiv2/menu-xray.sh %s\n' "$p" >"/usr/local/sbin/${p}"
        chmod 755 "/usr/local/sbin/${p}"
    done

    cat >/etc/cron.d/multiv2 <<'EOF'
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
2 0 * * * root /usr/local/sbin/xp >/dev/null 2>&1
*/5 * * * * root : > /var/log/nginx/access.log && : > /var/log/xray/access.log
EOF
    chmod 644 /etc/cron.d/multiv2

    if ! grep -q "menu" /root/.profile 2>/dev/null; then
        cat >>/root/.profile <<'EOF'

# Launch MultiPortV2 dashboard on interactive root login
if [[ -t 0 && -x /usr/local/sbin/menu ]]; then
    /usr/local/sbin/menu
fi
EOF
    fi
    log_ok "Management CLI & cron jobs installed"
}

harden_firewall_and_swap() {
    log_step "Applying firewall hardening and swap"
    mkdir -p /etc/fail2ban
    if [[ ! -f /etc/fail2ban/jail.local ]]; then
        cat >/etc/fail2ban/jail.local <<'EOF'
[DEFAULT]
ignoreip = 127.0.0.1/8 ::1
EOF
    fi

    # Allow external service ports
    for port in 22 80 81 83 99 109 169 443 2086 2269 3369 8080 8880; do
        iptables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p tcp --dport "$port" -j ACCEPT
    done
    for port in 80 443 5300; do
        iptables -C INPUT -p udp --dport "$port" -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p udp --dport "$port" -j ACCEPT
    done

    # Block non-loopback access to internal-only backends
    for port in 10000 10001 10002 10003 10004 10005 10006 10007 10008 10009 10010 10011 10012 10015 10030 10040 18020 18021; do
        iptables -C INPUT -p tcp --dport "$port" ! -s 127.0.0.1 -j DROP 2>/dev/null || \
            iptables -I INPUT -p tcp --dport "$port" ! -s 127.0.0.1 -j DROP
    done

    # Block BitTorrent forwarding on OpenVPN NAT
    for sig in "BitTorrent" "peer_id=" ".torrent" "info_hash"; do
        iptables -C FORWARD -m string --algo bm --string "$sig" -j DROP 2>/dev/null || \
            iptables -A FORWARD -m string --algo bm --string "$sig" -j DROP
    done

    netfilter-persistent save >/dev/null 2>&1 || true

    # Create 1GB swap if none exists
    if [[ "$(free -m | awk '/Swap:/{print $2}')" -lt 512 && ! -f /swapfile ]]; then
        dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none
        chmod 600 /swapfile
        mkswap /swapfile >/dev/null
        swapon /swapfile
        grep -q "^/swapfile " /etc/fstab || echo "/swapfile none swap sw 0 0" >>/etc/fstab
    fi

    tuned-adm profile network-latency >/dev/null 2>&1 || true
    log_ok "Firewall and swap configured"
}

enable_all_services() {
    log_step "Enabling and starting all services"
    systemctl daemon-reload
    local services=(
        netfilter-persistent cron fail2ban
        nginx haproxy xray ws ws-py
        badvpn@7100 badvpn@7200 badvpn@7300
        xray-limit@vless xray-limit@vmess xray-limit@trojan xray-limit@shadowsocks
        ssh-limit
        server server80 server443 client
    )
    for svc in "${services[@]}"; do
        systemctl enable --now "$svc" >/dev/null 2>&1 || true
        systemctl restart "$svc" >/dev/null 2>&1 || true
    done
    log_ok "All services enabled and started"
}

main() {
    local start_ts
    start_ts=$(date +%s)

    check_environment
    install_packages
    setup_domain
    setup_sysctl
    install_ssl
    install_xray
    install_ssh_dropbear_ws_badvpn
    install_proxies
    install_slowdns
    install_scripts_and_cron
    harden_firewall_and_swap
    enable_all_services

    local elapsed=$(( $(date +%s) - start_ts ))
    echo ""
    echo -e "${GREEN}============================================================${NC}"
    echo -e "${GREEN}  MultiPortV2 Installation Complete (${elapsed}s)${NC}"
    echo -e "${GREEN}============================================================${NC}"
    echo -e "  Domain     : ${DOMAIN}"
    echo -e "  SlowDNS NS : $(cat /etc/xray/dns 2>/dev/null || echo '-')"
    echo -e "  SlowDNS Key: $(cat /etc/slowdns/server.pub 2>/dev/null || echo '-')"
    echo -e "  Run 'menu' to manage SSH, OpenVPN, VLESS, VMess, Trojan, Shadowsocks."
    echo -e "${GREEN}============================================================${NC}"
}

main "$@"
