#!/bin/bash
# Kurosaki MultiPortV2 Main Interactive Menu

source /usr/local/lib/multiv2/common.sh

count_db() {
    local f="$1" c=0
    if [[ -f "$f" ]]; then
        c=$(grep -c "^### " "$f" 2>/dev/null || true)
    fi
    echo "${c:-0}"
}

get_cpu_usage() {
    local idle
    idle=$(top -bn1 2>/dev/null | grep -oP '[0-9.]+(?=%?\s*id)' | head -n1 || true)
    if [[ -n "$idle" ]]; then
        awk -v id="$idle" 'BEGIN {printf "%.1f%%", 100 - id}'
    else
        echo "0.0%"
    fi
}

get_vnstat_usage() {
    local iface bw_line today_bw month_bw
    iface=$(ip -4 route show to default 2>/dev/null | awk '{print $5; exit}')
    iface="${iface:-eth0}"
    bw_line=$(vnstat -i "$iface" --oneline 2>/dev/null || true)
    if [[ -n "$bw_line" ]]; then
        today_bw=$(awk -F';' '{print $6}' <<<"$bw_line")
        month_bw=$(awk -F';' '{print $11}' <<<"$bw_line")
    fi
    echo "${today_bw:-0 B}|${month_bw:-0 B}"
}

while true; do
    clear
    os_name=$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release 2>/dev/null || uname -s)
    ram_used=$(free -m | awk 'NR==2{print $3}')
    ram_total=$(free -m | awk 'NR==2{print $2}')
    cores=$(nproc 2>/dev/null || echo 1)
    cpu_pct=$(get_cpu_usage)
    uptime_str=$(uptime -p 2>/dev/null | sed 's/^up //')
    domain=$(get_domain)
    ns=$(get_ns)
    ip=$(get_ip)

    IFS='|' read -r bw_today bw_month <<<"$(get_vnstat_usage)"

    c_ssh=$(count_db "${MULTIV2_DB_DIR}/ssh.db")
    c_vmess=$(count_db "${MULTIV2_DB_DIR}/vmess.db")
    c_vless=$(count_db "${MULTIV2_DB_DIR}/vless.db")
    c_trojan=$(count_db "${MULTIV2_DB_DIR}/trojan.db")
    c_ss=$(count_db "${MULTIV2_DB_DIR}/shadowsocks.db")

    echo -e "${BLUE}┌──────────────────────────────────────────────────────────────┐${NC}"
    echo -e "${BLUE}│${NC}        ${GREEN}Kurosaki MultiPortV2${NC} ${WHITE}•${NC} ${YELLOW}Tunnel & Xray Manager${NC}          ${BLUE}│${NC}"
    echo -e "${BLUE}└──────────────────────────────────────────────────────────────┘${NC}"

    echo -e "  ${YELLOW}SYSTEM${NC}"
    printf "    ${GRAY}%-12s${NC} : %s\n" "OS" "${os_name}"
    printf "    ${GRAY}%-12s${NC} : %s\n" "Kernel" "$(uname -r)"
    printf "    ${GRAY}%-12s${NC} : %s Cores (%s)\n" "CPU" "${cores}" "${cpu_pct}"
    printf "    ${GRAY}%-12s${NC} : %s / %s MB\n" "Memory" "${ram_used}" "${ram_total}"
    printf "    ${GRAY}%-12s${NC} : %s\n" "Uptime" "${uptime_str}"

    echo ""
    echo -e "  ${YELLOW}NETWORK${NC}"
    printf "    ${GRAY}%-12s${NC} : %s\n" "Public IP" "$ip"
    printf "    ${GRAY}%-12s${NC} : %s\n" "Domain" "$domain"
    printf "    ${GRAY}%-12s${NC} : %s\n" "SlowDNS NS" "$ns"
    printf "    ${GRAY}%-12s${NC} : %s / %s (Today / Month)\n" "Bandwidth" "$bw_today" "$bw_month"

    echo ""
    echo -e "  ${YELLOW}ACCOUNTS${NC}"
    printf "    SSH: ${GREEN}%-3s${NC}  VMess: ${GREEN}%-3s${NC}  VLESS: ${GREEN}%-3s${NC}  Trojan: ${GREEN}%-3s${NC}  SS: ${GREEN}%-3s${NC}\n" \
        "$c_ssh" "$c_vmess" "$c_vless" "$c_trojan" "$c_ss"

    echo ""
    echo -e "  ${YELLOW}TUNNEL & XRAY${NC}"
    echo -e "    ${GREEN}[01]${NC} SSH / OpenVPN Manager      ${GREEN}[02]${NC} Xray Panel (V2Ray/XHTTP)"

    echo ""
    echo -e "  ${YELLOW}SERVER & TOOLS${NC}"
    echo -e "    ${GREEN}[03]${NC} Services Status            ${GREEN}[09]${NC} Enable TCP BBR"
    echo -e "    ${GREEN}[04]${NC} Ports & Protocols          ${GREEN}[10]${NC} Speedtest"
    echo -e "    ${GREEN}[05]${NC} Restart All Services       ${GREEN}[11]${NC} Clean Logs & Expire"
    echo -e "    ${GREEN}[06]${NC} Change Domain / SSL        ${GREEN}[12]${NC} Backup Data"
    echo -e "    ${GREEN}[07]${NC} SlowDNS Manager            ${GREEN}[13]${NC} Restore Data"
    echo -e "    ${GREEN}[08]${NC} Update Xray Core           ${GREEN}[14]${NC} Reboot Server"
    echo -e "    ${RED}[00]${NC} Exit"
    echo -e "${BLUE}────────────────────────────────────────────────────────────────${NC}"
    read -rp "  Select option [0-14]: " choice
    case "$choice" in
        1|01) /usr/local/lib/multiv2/menu-ssh.sh ;;
        2|02)
            while true; do
                ui_header "XRAY PANEL"
                echo -e "  ${GREEN}[01]${NC} VLESS Manager (WS / gRPC / XHTTP)"
                echo -e "  ${GREEN}[02]${NC} VMess Manager (WS / gRPC / XHTTP)"
                echo -e "  ${GREEN}[03]${NC} Trojan Manager (WS / gRPC / XHTTP)"
                echo -e "  ${GREEN}[04]${NC} Shadowsocks Manager (WS / gRPC)"
                echo -e "  ${RED}[00]${NC} Back to Main Menu"
                ui_line
                read -rp "  Select option [0-4]: " xopt
                case "$xopt" in
                    1|01) /usr/local/lib/multiv2/menu-xray.sh vless ;;
                    2|02) /usr/local/lib/multiv2/menu-xray.sh vmess ;;
                    3|03) /usr/local/lib/multiv2/menu-xray.sh trojan ;;
                    4|04) /usr/local/lib/multiv2/menu-xray.sh shadowsocks ;;
                    0|00|"") break ;;
                    *) print_warn "Invalid option."; sleep 1 ;;
                esac
            done
            ;;
        3|03) /usr/local/lib/multiv2/menu-system.sh status ;;
        4|04) /usr/local/lib/multiv2/menu-system.sh ports ;;
        5|05) /usr/local/lib/multiv2/menu-system.sh restart ;;
        6|06) /usr/local/lib/multiv2/menu-system.sh domain ;;
        7|07) /usr/local/lib/multiv2/menu-system.sh slowdns ;;
        8|08) /usr/local/lib/multiv2/menu-system.sh xrayver ;;
        9|09) /usr/local/lib/multiv2/menu-system.sh bbr ;;
        10)   /usr/local/lib/multiv2/menu-system.sh speedtest ;;
        11)   /usr/local/lib/multiv2/menu-system.sh clean ;;
        12)   /usr/local/lib/multiv2/menu-system.sh backup ;;
        13)   /usr/local/lib/multiv2/menu-system.sh restore ;;
        14)   /usr/local/lib/multiv2/menu-system.sh reboot ;;
        0|00) clear; exit 0 ;;
        *) print_warn "Invalid option."; sleep 1 ;;
    esac
done
