#!/bin/bash
# MultiPortV2 Main Interactive Menu

source /usr/local/lib/multiv2/common.sh

count_db() {
    local f="$1"
    if [[ -f "$f" ]]; then
        grep -c "^### " "$f" 2>/dev/null || echo 0
    else
        echo 0
    fi
}

while true; do
    clear
    os_name=$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release 2>/dev/null || uname -s)
    ram_used=$(free -m | awk 'NR==2{print $3}')
    ram_total=$(free -m | awk 'NR==2{print $2}')
    cores=$(nproc 2>/dev/null || echo 1)
    uptime_str=$(uptime -p 2>/dev/null | sed 's/^up //')
    domain=$(get_domain)
    ns=$(get_ns)
    ip=$(get_ip)

    c_ssh=$(count_db "${MULTIV2_DB_DIR}/ssh.db")
    c_vmess=$(count_db "${MULTIV2_DB_DIR}/vmess.db")
    c_vless=$(count_db "${MULTIV2_DB_DIR}/vless.db")
    c_trojan=$(count_db "${MULTIV2_DB_DIR}/trojan.db")
    c_ss=$(count_db "${MULTIV2_DB_DIR}/shadowsocks.db")

    ui_line
    echo -e "       ${GREEN}Kurosaki MultiPortV2 Tunnel & Xray Manager${NC}"
    ui_line
    printf "  %-14s : %s\n" "OS" "$os_name"
    printf "  %-14s : %s\n" "Kernel" "$(uname -r)"
    printf "  %-14s : %s\n" "CPU Cores" "${cores}"
    printf "  %-14s : %s MB / %s MB\n" "Memory" "$ram_used" "$ram_total"
    printf "  %-14s : %s\n" "Uptime" "$uptime_str"
    printf "  %-14s : %s\n" "Public IP" "$ip"
    printf "  %-14s : %s\n" "Domain" "$domain"
    printf "  %-14s : %s\n" "SlowDNS NS" "$ns"
    ui_line
    printf "  ${BLUE}Accounts:${NC} SSH:%s | VMess:%s | VLESS:%s | Trojan:%s | SS:%s\n" \
        "$c_ssh" "$c_vmess" "$c_vless" "$c_trojan" "$c_ss"
    ui_line
    echo -e "  ${GREEN} 1.${NC} SSH / OpenVPN Manager    ${GREEN} 6.${NC} Change Domain / SSL"
    echo -e "  ${GREEN} 2.${NC} Xray Panel (VLESS/VMess) ${GREEN} 7.${NC} Configure SlowDNS"
    echo -e "  ${GREEN} 3.${NC} Running Services Status  ${GREEN} 8.${NC} Update Xray Core"
    echo -e "  ${GREEN} 4.${NC} Port & Protocol Info     ${GREEN} 9.${NC} Enable TCP BBR"
    echo -e "  ${GREEN} 5.${NC} Restart All Services     ${GREEN}10.${NC} Speedtest"
    echo -e "  ${GREEN}11.${NC} Clean Logs & Expire      ${GREEN}12.${NC} Backup Data"
    echo -e "  ${GREEN}13.${NC} Restore Data             ${GREEN}14.${NC} Reboot Server"
    echo -e "  ${GREEN} 0.${NC} Exit"
    ui_line
    read -rp "Select option [0-14]: " choice
    case "$choice" in
        1) /usr/local/lib/multiv2/menu-ssh.sh ;;
        2)
            while true; do
                ui_header "XRAY PANEL"
                echo -e "  ${GREEN}1.${NC} VLESS Manager (WS / gRPC / XHTTP)"
                echo -e "  ${GREEN}2.${NC} VMess Manager (WS / gRPC / XHTTP)"
                echo -e "  ${GREEN}3.${NC} Trojan Manager (WS / gRPC / XHTTP)"
                echo -e "  ${GREEN}4.${NC} Shadowsocks Manager (WS / gRPC)"
                echo -e "  ${GREEN}0.${NC} Back to Main Menu"
                ui_line
                read -rp "Select option [0-4]: " xopt
                case "$xopt" in
                    1) /usr/local/lib/multiv2/menu-xray.sh vless ;;
                    2) /usr/local/lib/multiv2/menu-xray.sh vmess ;;
                    3) /usr/local/lib/multiv2/menu-xray.sh trojan ;;
                    4) /usr/local/lib/multiv2/menu-xray.sh shadowsocks ;;
                    0|"") break ;;
                    *) print_warn "Invalid option."; sleep 1 ;;
                esac
            done
            ;;
        3) /usr/local/lib/multiv2/menu-system.sh status ;;
        4) /usr/local/lib/multiv2/menu-system.sh ports ;;
        5) /usr/local/lib/multiv2/menu-system.sh restart ;;
        6) /usr/local/lib/multiv2/menu-system.sh domain ;;
        7) /usr/local/lib/multiv2/menu-system.sh slowdns ;;
        8) /usr/local/lib/multiv2/menu-system.sh xrayver ;;
        9) /usr/local/lib/multiv2/menu-system.sh bbr ;;
        10) /usr/local/lib/multiv2/menu-system.sh speedtest ;;
        11) /usr/local/lib/multiv2/menu-system.sh clean ;;
        12) /usr/local/lib/multiv2/menu-system.sh backup ;;
        13) /usr/local/lib/multiv2/menu-system.sh restore ;;
        14) /usr/local/lib/multiv2/menu-system.sh reboot ;;
        0) clear; exit 0 ;;
        *) print_warn "Invalid option."; sleep 1 ;;
    esac
done
