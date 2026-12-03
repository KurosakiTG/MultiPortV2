#!/bin/bash
# Kurosaki MultiPortV2 Main Interactive Menu

source /usr/local/lib/multiv2/common.sh

CYAN="\033[1;36m"
MAGENTA="\033[1;35m"
DIM="\033[0;90m"
BOLD="\033[1;37m"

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

    cpu_str="${cores} Cores (${cpu_pct})"
    mem_str="${ram_used} / ${ram_total} MB"
    bw_str="${bw_today} / ${bw_month}"

    echo -e "${CYAN}╭──────────────────────────────────────────────────────────────╮${NC}"
    echo -e "${CYAN}│${NC}   ${BOLD}KUROSAKI MULTIPORT V2${NC}  ${DIM}•${NC}  ${MAGENTA}TUNNEL & XRAY MANAGER${NC}            ${CYAN}│${NC}"
    echo -e "${CYAN}├──────────────────────────────────────────────────────────────┤${NC}"
    echo -e "${CYAN}│${NC}  ${MAGENTA}▸ SYSTEM${NC}                                                    ${CYAN}│${NC}"
    printf "${CYAN}│${NC}    ${DIM}%-11s${NC} ${BOLD}%-47s${NC} ${CYAN}│${NC}\n" "OS" "${os_name:0:47}"
    printf "${CYAN}│${NC}    ${DIM}%-11s${NC} %-47s ${CYAN}│${NC}\n" "Kernel" "$(uname -r)"
    printf "${CYAN}│${NC}    ${DIM}%-11s${NC} ${GREEN}%-47s${NC} ${CYAN}│${NC}\n" "CPU" "${cpu_str:0:47}"
    printf "${CYAN}│${NC}    ${DIM}%-11s${NC} ${YELLOW}%-47s${NC} ${CYAN}│${NC}\n" "Memory" "${mem_str:0:47}"
    printf "${CYAN}│${NC}    ${DIM}%-11s${NC} %-47s ${CYAN}│${NC}\n" "Uptime" "${uptime_str:0:47}"
    echo -e "${CYAN}├──────────────────────────────────────────────────────────────┤${NC}"
    echo -e "${CYAN}│${NC}  ${MAGENTA}▸ NETWORK${NC}                                                   ${CYAN}│${NC}"
    printf "${CYAN}│${NC}    ${DIM}%-11s${NC} ${CYAN}%-47s${NC} ${CYAN}│${NC}\n" "Public IP" "${ip:0:47}"
    printf "${CYAN}│${NC}    ${DIM}%-11s${NC} ${BOLD}%-47s${NC} ${CYAN}│${NC}\n" "Domain" "${domain:0:47}"
    printf "${CYAN}│${NC}    ${DIM}%-11s${NC} %-47s ${CYAN}│${NC}\n" "SlowDNS NS" "${ns:0:47}"
    printf "${CYAN}│${NC}    ${DIM}%-11s${NC} ${GREEN}%-47s${NC} ${CYAN}│${NC}\n" "Bandwidth" "${bw_str:0:47}"
    echo -e "${CYAN}├──────────────────────────────────────────────────────────────┤${NC}"
    echo -e "${CYAN}│${NC}  ${MAGENTA}▸ ACCOUNTS${NC}                                                  ${CYAN}│${NC}"
    printf "${CYAN}│${NC}    ${DIM}SSH${NC} ${GREEN}%-3s${NC} ${DIM}│${NC} ${DIM}VMess${NC} ${GREEN}%-3s${NC} ${DIM}│${NC} ${DIM}VLESS${NC} ${GREEN}%-3s${NC} ${DIM}│${NC} ${DIM}Trojan${NC} ${GREEN}%-3s${NC} ${DIM}│${NC} ${DIM}SS${NC} ${GREEN}%-3s${NC}     ${CYAN}│${NC}\n" \
        "$c_ssh" "$c_vmess" "$c_vless" "$c_trojan" "$c_ss"
    echo -e "${CYAN}├──────────────────────────────────────────────────────────────┤${NC}"
    echo -e "${CYAN}│${NC}  ${MAGENTA}▸ TUNNEL & XRAY${NC}                                             ${CYAN}│${NC}"
    echo -e "${CYAN}│${NC}    ${CYAN}[01]${NC} ${BOLD}SSH / OpenVPN Manager${NC}    ${CYAN}[02]${NC} ${BOLD}Xray Panel${NC} ${DIM}(V2Ray/XHTTP)${NC} ${CYAN}│${NC}"
    echo -e "${CYAN}├──────────────────────────────────────────────────────────────┤${NC}"
    echo -e "${CYAN}│${NC}  ${MAGENTA}▸ SERVER & TOOLS${NC}                                            ${CYAN}│${NC}"
    echo -e "${CYAN}│${NC}    ${CYAN}[03]${NC} Services Status            ${CYAN}[09]${NC} Enable TCP BBR          ${CYAN}│${NC}"
    echo -e "${CYAN}│${NC}    ${CYAN}[04]${NC} Ports & Protocols          ${CYAN}[10]${NC} Speedtest               ${CYAN}│${NC}"
    echo -e "${CYAN}│${NC}    ${CYAN}[05]${NC} Restart All Services       ${CYAN}[11]${NC} Clean Logs & Expire     ${CYAN}│${NC}"
    echo -e "${CYAN}│${NC}    ${CYAN}[06]${NC} Change Domain / SSL        ${CYAN}[12]${NC} Backup Data             ${CYAN}│${NC}"
    echo -e "${CYAN}│${NC}    ${CYAN}[07]${NC} SlowDNS Manager            ${CYAN}[13]${NC} Restore Data            ${CYAN}│${NC}"
    echo -e "${CYAN}│${NC}    ${CYAN}[08]${NC} Update Xray Core           ${CYAN}[14]${NC} Reboot Server           ${CYAN}│${NC}"
    echo -e "${CYAN}│${NC}    ${RED}[00]${NC} Exit                                                  ${CYAN}│${NC}"
    echo -e "${CYAN}╰──────────────────────────────────────────────────────────────╯${NC}"
    read -rp "  Select option [0-14]: " choice
    case "$choice" in
        1|01) /usr/local/lib/multiv2/menu-ssh.sh ;;
        2|02)
            while true; do
                ui_header "XRAY PANEL"
                echo -e "  ${CYAN}[01]${NC} VLESS Manager ${DIM}(WS / gRPC / XHTTP)${NC}"
                echo -e "  ${CYAN}[02]${NC} VMess Manager ${DIM}(WS / gRPC / XHTTP)${NC}"
                echo -e "  ${CYAN}[03]${NC} Trojan Manager ${DIM}(WS / gRPC / XHTTP)${NC}"
                echo -e "  ${CYAN}[04]${NC} Shadowsocks Manager ${DIM}(WS / gRPC)${NC}"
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
