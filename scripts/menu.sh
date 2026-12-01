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
    top -bn1 2>/dev/null | awk '/Cpu/{for(i=1;i<=NF;i++) if($i ~ /^id/){printf "%.1f%%", 100 - $(i-1); exit}}' || echo "0.0%"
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

    echo -e "${YELLOW}╔══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${YELLOW}║${NC}         ${GREEN}Kurosaki MultiPortV2 Tunnel & Xray Manager${NC}           ${YELLOW}║${NC}"
    echo -e "${YELLOW}╠══════════════════════════════════════════════════════════════╣${NC}"
    printf "${YELLOW}║${NC}  ${BLUE}%-13s${NC} : %-44s ${YELLOW}║${NC}\n" "System OS" "${os_name:0:44}"
    printf "${YELLOW}║${NC}  ${BLUE}%-13s${NC} : %-44s ${YELLOW}║${NC}\n" "Kernel" "$(uname -r)"
    printf "${YELLOW}║${NC}  ${BLUE}%-13s${NC} : %-44s ${YELLOW}║${NC}\n" "CPU" "${cores} Cores (${cpu_pct} used)"
    printf "${YELLOW}║${NC}  ${BLUE}%-13s${NC} : %-44s ${YELLOW}║${NC}\n" "Memory" "${ram_used} MB / ${ram_total} MB"
    printf "${YELLOW}║${NC}  ${BLUE}%-13s${NC} : %-44s ${YELLOW}║${NC}\n" "Uptime" "${uptime_str:0:44}"
    echo -e "${YELLOW}╠══════════════════════════════════════════════════════════════╣${NC}"
    printf "${YELLOW}║${NC}  ${BLUE}%-13s${NC} : %-44s ${YELLOW}║${NC}\n" "Public IP" "$ip"
    printf "${YELLOW}║${NC}  ${BLUE}%-13s${NC} : %-44s ${YELLOW}║${NC}\n" "Domain" "${domain:0:44}"
    printf "${YELLOW}║${NC}  ${BLUE}%-13s${NC} : %-44s ${YELLOW}║${NC}\n" "SlowDNS NS" "${ns:0:44}"
    printf "${YELLOW}║${NC}  ${BLUE}%-13s${NC} : %-44s ${YELLOW}║${NC}\n" "Bandwidth" "Today: ${bw_today} | Month: ${bw_month}"
    echo -e "${YELLOW}╠══════════════════════════════════════════════════════════════╣${NC}"
    printf "${YELLOW}║${NC}  ${GREEN}Accounts${NC} : SSH:%-3s  VMess:%-3s  VLESS:%-3s  Trojan:%-3s  SS:%-3s   ${YELLOW}║${NC}\n" \
        "$c_ssh" "$c_vmess" "$c_vless" "$c_trojan" "$c_ss"
    echo -e "${YELLOW}╠══════════════════════════════════════════════════════════════╣${NC}"
    echo -e "${YELLOW}║${NC}  ${GREEN}[01]${NC} SSH / OpenVPN Manager     ${GREEN}[08]${NC} Update Xray Core         ${YELLOW}║${NC}"
    echo -e "${YELLOW}║${NC}  ${GREEN}[02]${NC} Xray Panel (V2Ray/XHTTP)  ${GREEN}[09]${NC} Enable TCP BBR           ${YELLOW}║${NC}"
    echo -e "${YELLOW}║${NC}  ${GREEN}[03]${NC} Running Services Status   ${GREEN}[10]${NC} Speedtest                ${YELLOW}║${NC}"
    echo -e "${YELLOW}║${NC}  ${GREEN}[04]${NC} Port & Protocol Info      ${GREEN}[11]${NC} Clean Logs & Expire      ${YELLOW}║${NC}"
    echo -e "${YELLOW}║${NC}  ${GREEN}[05]${NC} Restart All Services      ${GREEN}[12]${NC} Backup Data              ${YELLOW}║${NC}"
    echo -e "${YELLOW}║${NC}  ${GREEN}[06]${NC} Change Domain / SSL       ${GREEN}[13]${NC} Restore Data             ${YELLOW}║${NC}"
    echo -e "${YELLOW}║${NC}  ${GREEN}[07]${NC} Configure SlowDNS         ${GREEN}[14]${NC} Reboot Server            ${YELLOW}║${NC}"
    echo -e "${YELLOW}║${NC}  ${RED}[00]${NC} Exit                                                  ${YELLOW}║${NC}"
    echo -e "${YELLOW}╚══════════════════════════════════════════════════════════════╝${NC}"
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
