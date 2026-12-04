#!/bin/bash
# System & Service Tools for MultiPortV2

source /usr/local/lib/multiv2/common.sh

show_running_services() {
    ui_header "RUNNING SERVICES STATUS"
    printf "  %-24s : %b\n" "OpenSSH" "$(svc_badge ssh)"
    printf "  %-24s : %b\n" "Dropbear" "$(svc_badge dropbear)"
    printf "  %-24s : %b\n" "WebSocket Bridge" "$(svc_badge ws)"
    printf "  %-24s : %b\n" "Python3 WS (8880)" "$(svc_badge ws-py)"
    printf "  %-24s : %b\n" "Nginx Webserver" "$(svc_badge nginx)"
    printf "  %-24s : %b\n" "HAProxy Loadbalancer" "$(svc_badge haproxy)"
    printf "  %-24s : %b\n" "Xray Core" "$(svc_badge xray)"
    printf "  %-24s : %b\n" "SlowDNS Server (5300)" "$(svc_badge server)"
    printf "  %-24s : %b\n" "SlowDNS Server (80)" "$(svc_badge server80)"
    printf "  %-24s : %b\n" "SlowDNS Server (443)" "$(svc_badge server443)"
    printf "  %-24s : %b\n" "SlowDNS Client" "$(svc_badge client)"
    printf "  %-24s : %b\n" "BadVPN 7100" "$(svc_badge badvpn@7100)"
    printf "  %-24s : %b\n" "BadVPN 7200" "$(svc_badge badvpn@7200)"
    printf "  %-24s : %b\n" "BadVPN 7300" "$(svc_badge badvpn@7300)"
    printf "  %-24s : %b\n" "Fail2ban" "$(svc_badge fail2ban)"
    printf "  %-24s : %b\n" "Netfilter Persistent" "$(svc_badge netfilter-persistent)"
    ui_line
    pause_menu
}

show_ports_info() {
    ui_header "SERVICE & PORT INFO"
    cat <<'EOF'
  OpenSSH                   : 22, 99, 169, 2269, 3369, 443
  Dropbear                  : 83, 109
  SSH WebSocket (WS / WSS)  : 80, 8080, 2086, 443
  OpenVPN TCP / UDP         : 443, 1194 (TCP) | 2200 (UDP)
  OpenVPN WebSocket SSL     : 443 (/openvpn, /ovpn)
  HAProxy Mux               : 80, 8080, 2086, 443
  Nginx Internal / Download : 18020, 18021, 10030, 10040 | 81 (HTTPS)
  SlowDNS (dnstt)           : 53 (->5300), 80, 443 (UDP) | 88 (client)
  Xray VLESS (WS/gRPC/XHTTP): 443 (TLS), 80 (WS/XHTTP)
  Xray VMess (WS/gRPC/XHTTP): 443 (TLS), 80 (WS/XHTTP)
  Xray Trojan(WS/gRPC/XHTTP): 443 (TLS)
  Xray Shadowsocks (WS/gRPC): 443 (TLS), 80 (WS)
  Squid Proxy               : 3128
  BadVPN UDPGW              : 7100, 7200, 7300
EOF
    ui_line
    pause_menu
}

restart_all_services() {
    ui_header "RESTARTING ALL SERVICES"
    systemctl daemon-reload
    local services=(
        ssh dropbear ws ws-py
        nginx haproxy xray server server80 server443 client
        badvpn@7100 badvpn@7200 badvpn@7300
        xray-limit@vless xray-limit@vmess xray-limit@trojan xray-limit@shadowsocks
        fail2ban cron
    )
    for svc in "${services[@]}"; do
        if systemctl list-unit-files "${svc}.service" >/dev/null 2>&1 || systemctl status "$svc" >/dev/null 2>&1; then
            systemctl restart "$svc" >/dev/null 2>&1 && print_ok "Restarted $svc" || print_warn "Skipped/failed $svc"
        fi
    done
    pause_menu
}

change_domain_ssl() {
    ui_header "CHANGE DOMAIN & RENEW SSL"
    local old_domain new_domain
    old_domain=$(get_domain)
    echo "Current domain: ${old_domain}"
    read -rp "New domain (blank to cancel): " new_domain
    [[ -n "$new_domain" ]] || return 0

    echo "$new_domain" >/root/domain
    echo "$new_domain" >/etc/xray/domain

    systemctl stop nginx haproxy >/dev/null 2>&1 || true
    /root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
    /root/.acme.sh/acme.sh --issue -d "$new_domain" --standalone -k ec-256 --force
    /root/.acme.sh/acme.sh --installcert -d "$new_domain" \
        --fullchainpath /etc/xray/xray.crt --keypath /etc/xray/xray.key --ecc
    chmod 644 /etc/xray/xray.crt /etc/xray/xray.key
    cat /etc/xray/xray.crt /etc/xray/xray.key >/etc/haproxy/xray.pem
    chmod 600 /etc/haproxy/xray.pem

    sed -i "s/${old_domain}/${new_domain}/g" /etc/nginx/conf.d/xray.conf 2>/dev/null || true
    systemctl start haproxy nginx xray >/dev/null 2>&1 || true
    print_ok "Domain updated to ${new_domain} and SSL renewed."
    pause_menu
}

configure_slowdns() {
    while true; do
        ui_header "SLOWDNS MANAGER"
        echo "  Nameserver : $(get_ns)"
        echo "  Public Key : $(get_pubkey)"
        ui_line
        echo -e "  ${GREEN}1.${NC} Reconfigure SlowDNS (NS / Cloudflare / Keys)"
        echo -e "  ${GREEN}2.${NC} Set Custom SlowDNS Keys (Private & Public)"
        echo -e "  ${GREEN}0.${NC} Back"
        ui_line
        read -rp "Select option [0-2]: " sopt
        case "$sopt" in
            1)
                bash /usr/local/lib/multiv2/setup-slowdns.sh
                pause_menu
                ;;
            2)
                local priv pub
                read -rp "Enter SlowDNS Private Key (hex): " priv
                read -rp "Enter SlowDNS Public Key (hex): " pub
                if [[ -z "$priv" || -z "$pub" ]]; then
                    print_err "Both private and public keys are required."
                else
                    mkdir -p /etc/slowdns
                    printf '%s\n' "$priv" >/etc/slowdns/server.key
                    printf '%s\n' "$pub" >/etc/slowdns/server.pub
                    chmod 600 /etc/slowdns/server.key
                    chmod 644 /etc/slowdns/server.pub
                    systemctl restart client server server80 server443 >/dev/null 2>&1 || true
                    print_ok "Custom SlowDNS keys saved and SlowDNS services restarted."
                fi
                pause_menu
                ;;
            0|"") break ;;
            *) print_warn "Invalid option."; sleep 1 ;;
        esac
    done
}

change_xray_version() {
    ui_header "UPDATE / SWITCH XRAY CORE"
    local cur_ver target_ver tmp_dir url
    cur_ver=$("$XRAY_BIN" version 2>/dev/null | head -n1 || echo "unknown")
    echo "Installed: ${cur_ver}"
    read -rp "Target tag (e.g. v26.11.9 or 'latest') [latest]: " target_ver
    target_ver="${target_ver:-latest}"
    if [[ "$target_ver" == "latest" ]]; then
        target_ver=$(curl -fsSL https://api.github.com/repos/XTLS/Xray-core/releases/latest | jq -r '.tag_name')
    fi
    tmp_dir=$(mktemp -d /tmp/xray-upd.XXXXXX)
    url="https://github.com/XTLS/Xray-core/releases/download/${target_ver}/Xray-linux-64.zip"
    if curl -fsSL "$url" -o "${tmp_dir}/xray.zip"; then
        unzip -qo "${tmp_dir}/xray.zip" -d "$tmp_dir"
        install -m 755 "${tmp_dir}/xray" "$XRAY_BIN"
        install -m 644 "${tmp_dir}/geoip.dat" /usr/local/share/xray/geoip.dat
        install -m 644 "${tmp_dir}/geosite.dat" /usr/local/share/xray/geosite.dat
        systemctl restart xray
        print_ok "Updated Xray to ${target_ver}."
    else
        print_err "Failed to download Xray ${target_ver}."
    fi
    rm -rf "$tmp_dir"
    pause_menu
}

enable_bbr() {
    ui_header "ENABLE BBR CONGESTION CONTROL"
    cat >/etc/sysctl.d/98-bbr.conf <<'EOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
EOF
    sysctl --system >/dev/null 2>&1 || true
    echo "Current congestion control: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo unknown)"
    pause_menu
}

clean_logs() {
    ui_header "CLEAN LOGS & RUN EXPIRY CHECK"
    : >/var/log/xray/access.log
    : >/var/log/xray/error.log
    : >/var/log/nginx/access.log
    : >/var/log/nginx/error.log
    /usr/local/sbin/xp || true
    print_ok "Logs truncated and expired accounts cleaned."
    pause_menu
}

backup_data() {
    ui_header "BACKUP MULTIV2 DATA"
    local ts out
    ts=$(date +%Y%m%d-%H%M%S)
    out="/root/multiv2-backup-${ts}.tar.gz"
    tar -czf "$out" /etc/xray/config.json /etc/xray/domain /etc/multiv2 /etc/slowdns /etc/passwd /etc/shadow /etc/group /var/www/html 2>/dev/null
    print_ok "Backup saved to: ${out}"
    pause_menu
}

restore_data() {
    ui_header "RESTORE MULTIV2 DATA"
    local path
    read -rp "Path to backup .tar.gz file: " path
    if [[ -f "$path" ]]; then
        tar -xzf "$path" -C /
        systemctl restart xray nginx haproxy >/dev/null 2>&1 || true
        print_ok "Restore completed."
    else
        print_err "File not found: $path"
    fi
    pause_menu
}

update_script() {
    ui_header "UPDATE MULTIPORTV2 SCRIPTS"
    local repo="${MULTIV2_REPO:-https://raw.githubusercontent.com/KurosakiTG/MultiPortV2/main/}"
    local files=(
        "scripts/lib/common.sh:/usr/local/lib/multiv2/common.sh"
        "scripts/lib/xray-mgr.sh:/usr/local/lib/multiv2/xray-mgr.sh"
        "scripts/limit-xray.sh:/usr/local/lib/multiv2/limit-xray.sh"
        "scripts/menu-ssh.sh:/usr/local/lib/multiv2/menu-ssh.sh"
        "scripts/menu-xray.sh:/usr/local/lib/multiv2/menu-xray.sh"
        "scripts/menu-system.sh:/usr/local/lib/multiv2/menu-system.sh"
        "scripts/ws-py.py:/usr/local/lib/multiv2/ws-py.py"
        "slowdns/setup-slowdns.sh:/usr/local/lib/multiv2/setup-slowdns.sh"
        "scripts/menu.sh:/usr/local/sbin/menu"
        "scripts/xp.sh:/usr/local/sbin/xp"
    )
    local item rel dest tmp
    for item in "${files[@]}"; do
        rel="${item%%:*}"
        dest="${item##*:}"
        tmp=$(mktemp /tmp/mv2-upd.XXXXXX)
        if curl -fsSL "${repo}${rel}" -o "$tmp"; then
            mv -f "$tmp" "$dest"
            chmod 755 "$dest"
            print_ok "Updated ${rel}"
        else
            rm -f "$tmp"
            print_warn "Failed to fetch ${rel}"
        fi
    done
    systemctl restart ws-py >/dev/null 2>&1 || true
    print_ok "MultiPortV2 scripts updated to latest."
    pause_menu
}

case "${1:-}" in
    status) show_running_services ;;
    ports) show_ports_info ;;
    restart) restart_all_services ;;
    domain) change_domain_ssl ;;
    slowdns) configure_slowdns ;;
    xrayver) change_xray_version ;;
    bbr) enable_bbr ;;
    clean) clean_logs ;;
    backup) backup_data ;;
    restore) restore_data ;;
    update) update_script ;;
    speedtest)
        ui_header "SPEEDTEST (Cloudflare Edge)"
        ping_ms=$(curl -s -o /dev/null -w "%{time_connect}" https://speed.cloudflare.com/__down?bytes=0 | awk '{printf "%.1f", $1 * 1000}')
        echo "  Ping     : ${ping_ms} ms"
        dl_bps=$(curl -s -o /dev/null -w "%{speed_download}" https://speed.cloudflare.com/__down?bytes=25000000)
        dl_mbps=$(awk -v b="$dl_bps" 'BEGIN {printf "%.2f", (b * 8) / 1000000}')
        echo "  Download : ${dl_mbps} Mbps"
        ul_bps=$(dd if=/dev/zero bs=1M count=10 status=none | curl -s -o /dev/null -w "%{speed_upload}" -X POST --data-binary @- https://speed.cloudflare.com/__up)
        ul_mbps=$(awk -v b="$ul_bps" 'BEGIN {printf "%.2f", (b * 8) / 1000000}')
        echo "  Upload   : ${ul_mbps} Mbps"
        pause_menu
        ;;
    reboot) read -rp "Reboot server now? [y/N]: " ans; [[ "$ans" =~ ^[Yy]$ ]] && reboot ;;
    *) echo "Usage: $0 {status|ports|restart|domain|slowdns|xrayver|bbr|clean|backup|restore|speedtest|reboot}" ;;
esac
