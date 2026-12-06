#!/bin/bash
# SSH Manager for MultiPortV2

source /usr/local/lib/multiv2/common.sh
source /usr/local/lib/multiv2/ssh-mgr.sh

ssh_create() {
    ui_header "Create SSH Account"
    local user pass days exp domain ip ns pub multi max ans
    while true; do
        read -rp "Username (a-zA-Z0-9_): " user
        [[ -n "$user" ]] || return 0
        if [[ ! "$user" =~ ^[a-zA-Z0-9_]+$ ]]; then
            print_err "Invalid username."
            continue
        fi
        if getent passwd "$user" >/dev/null 2>&1; then
            print_err "System user '$user' already exists."
            continue
        fi
        break
    done

    read -rp "Password: " pass
    [[ -n "$pass" ]] || { print_err "Password cannot be empty."; pause_menu; return 0; }
    read -rp "Validity (days) [30]: " days
    days="${days:-30}"
    [[ "$days" =~ ^[0-9]+$ ]] || days=30

    read -rp "Allow multiple logins? [y/N]: " ans
    case "$ans" in
        y|Y|yes|YES) multi=1 ;;
        *) multi=0 ;;
    esac
    if [[ "$multi" -eq 1 ]]; then
        read -rp "Max concurrent logins (0=unlimited, 1-15) [3]: " max
        max="${max:-3}"
        if [[ ! "$max" =~ ^[0-9]+$ ]]; then
            max=3
        elif (( max > 15 )); then
            max=15
        fi
    else
        max=1
    fi
    local multi_txt
    if [[ "$multi" -eq 1 ]]; then
        if [[ "$max" == 0 ]]; then multi_txt="yes (unlimited)"; else multi_txt="yes (max ${max})"; fi
    else
        multi_txt="no"
    fi

    exp=$(date -d "+${days} days" +"%Y-%m-%d")
    useradd -e "$exp" -s /bin/false -M "$user"
    printf '%s:%s\n' "$user" "$pass" | chpasswd
    add_ssh_bw_rule "$user"
    init_ssh_usage "$user"
    apply_ssh_login_limits "$user" "$multi" "$max"
    ssh_db_put "$user" "$exp" "$multi" "$max"

    domain=$(get_domain)
    ip=$(get_ip)
    ns=$(get_ns)
    pub=$(get_pubkey)

    cat >"/var/www/html/ssh-${user}.txt" <<EOF
====================================================================
                MultiPortV2 - SSH Account
====================================================================
Username         : ${user}
Password         : ${pass}
Expires          : ${exp}
Multi Login      : ${multi_txt}
IP Address       : ${ip}
Domain           : ${domain}
SlowDNS Host     : ${ns}
SlowDNS Key      : ${pub}

--- Ports ---
OpenSSH          : 22, 99, 169, 2269, 3369, 443
Dropbear         : 83, 109
SSH WebSocket    : 80, 8080, 2086, 8880
SSH WS SSL       : 443
BadVPN UDPGW     : 7100, 7200, 7300

--- SSH WebSocket Payload ---
GET / HTTP/1.1[crlf]Host: ${domain}[crlf]Upgrade: websocket[crlf]Connection: Upgrade[crlf]Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==[crlf]Sec-WebSocket-Version: 13[crlf][crlf]
EOF

    send_telegram "<b>MultiPortV2 SSH Created</b>%0AUser: <code>${user}</code>%0AExpires: <code>${exp}</code>%0AMulti: <code>${multi}</code>%0AMax: <code>${max}</code>"
    ui_header "SSH Account Created"
    cat "/var/www/html/ssh-${user}.txt"
    echo ""
    echo -e "Config URL: http://${domain}:81/ssh-${user}.txt"
    pause_menu
}

ssh_delete() {
    ui_header "Delete SSH / OpenVPN Account"
    if [[ -f "$SSH_DB" ]] && grep -q "^### " "$SSH_DB"; then
        grep "^### " "$SSH_DB" | awk '{printf "  %-18s exp: %s\n", $2, $3}'
        echo ""
    fi
    local user
    read -rp "Username to delete (blank to cancel): " user
    [[ -n "$user" ]] || return 0
    if getent passwd "$user" >/dev/null 2>&1; then
        pkill -u "$user" >/dev/null 2>&1 || true
        del_ssh_bw_rule "$user"
        remove_ssh_login_limits "$user"
        remove_ssh_usage "$user"
        userdel -f "$user" >/dev/null 2>&1 || true
        [[ -f "$SSH_DB" ]] && sed -i "/^### ${user} /d" "$SSH_DB"
        rm -f "/var/www/html/ssh-${user}.txt"
        print_ok "User '${user}' deleted."
    else
        print_err "User '${user}' does not exist."
    fi
    pause_menu
}

ssh_renew() {
    ui_header "Renew SSH / OpenVPN Account"
    if [[ -f "$SSH_DB" ]] && grep -q "^### " "$SSH_DB"; then
        grep "^### " "$SSH_DB" | awk '{printf "  %-18s exp: %s\n", $2, $3}'
        echo ""
    fi
    local user days new_exp old_exp multi max
    read -rp "Username to renew (blank to cancel): " user
    [[ -n "$user" ]] || return 0
    if ! getent passwd "$user" >/dev/null 2>&1; then
        print_err "User '${user}' does not exist."
        pause_menu
        return 0
    fi
    read -rp "Extend days [30]: " days
    days="${days:-30}"
    [[ "$days" =~ ^[0-9]+$ ]] || days=30
    new_exp=$(date -d "+${days} days" +"%Y-%m-%d")
    passwd -u "$user" >/dev/null 2>&1 || true
    usermod -e "$new_exp" "$user"
    if ssh_db_has_limits "$user"; then
        read -r old_exp multi max <<<"$(ssh_db_get "$user")"
        ssh_db_put "$user" "$new_exp" "${multi:-0}" "${max:-1}"
    else
        sed -i "s|^### ${user} .*|### ${user} ${new_exp}|" "$SSH_DB"
    fi
    print_ok "Renewed '${user}' until ${new_exp}."
    pause_menu
}

ssh_check_logins() {
    ui_header "SSH & OpenVPN Active Users"
    local auth_logs
    if [[ -f /var/log/auth.log ]]; then
        auth_logs=$(tail -n 2000 /var/log/auth.log 2>/dev/null)
    elif [[ -f /var/log/secure ]]; then
        auth_logs=$(tail -n 2000 /var/log/secure 2>/dev/null)
    else
        auth_logs=$(journalctl -u ssh -u sshd -u dropbear --no-pager -n 1000 2>/dev/null || true)
    fi

    declare -A counts=()
    local pid line u

    # Dropbear active PIDs
    while read -r pid; do
        [[ -n "$pid" ]] || continue
        line=$(grep -E "dropbear\[${pid}\].*Password auth succeeded for" <<<"$auth_logs" | tail -n1 || true)
        u=$(sed -n "s/.*Password auth succeeded for '\([^']*\)'.*/\1/p" <<<"$line")
        [[ -n "$u" ]] && counts["$u"]=$(( ${counts["$u"]:-0} + 1 ))
    done < <(pgrep -x dropbear 2>/dev/null || true)

    # OpenSSH active [priv] PIDs
    while read -r pid; do
        [[ -n "$pid" ]] || continue
        line=$(grep -E "sshd\[${pid}\].*Accepted " <<<"$auth_logs" | tail -n1 || true)
        u=$(awk '{for(i=1;i<=NF;i++) if($i=="for"){print $(i+1); exit}}' <<<"$line")
        [[ -n "$u" ]] && counts["$u"]=$(( ${counts["$u"]:-0} + 1 ))
    done < <(pgrep -f "sshd: .* \[priv\]" 2>/dev/null || true)

    # OpenVPN TCP & UDP active clients
    for status_log in /var/log/openvpn-tcp-status.log /var/log/openvpn-udp-status.log; do
        if [[ -f "$status_log" ]]; then
            while read -r u; do
                [[ -n "$u" ]] && counts["$u"]=$(( ${counts["$u"]:-0} + 1 ))
            done < <(grep "^CLIENT_LIST," "$status_log" 2>/dev/null | cut -d',' -f2 || true)
        fi
    done

    if [[ ${#counts[@]} -eq 0 ]]; then
        echo "  No users currently online."
    else
        printf "  %-24s %s\n" "USERNAME" "CONNECTIONS"
        ui_line
        for u in "${!counts[@]}"; do
            printf "  %-24s %s\n" "$u" "${counts[$u]}"
        done | sort
    fi
    pause_menu
}

ssh_list() {
    ui_header "SSH User List & Bandwidth"
    if [[ -f "$SSH_DB" ]] && grep -q "^### " "$SSH_DB"; then
        printf "  %-16s %-12s %-6s %-6s %s\n" "USERNAME" "EXPIRES" "MULTI" "MAX" "USED"
        ui_line
        while read -r _ u exp multi max; do
            [[ -n "${u:-}" ]] || continue
            if ssh_db_has_limits "$u"; then
                multi="${multi:-0}"
                max="${max:-1}"
                [[ "$max" == "0" ]] && max="unlim"
            else
                multi="-"
                max="-"
            fi
            add_ssh_bw_rule "$u"
            local b mb
            b=$(ssh_bw_total "$u")
            mb=$(awk -v b="${b:-0}" 'BEGIN {printf "%.2f MB", b / 1048576}')
            printf "  %-16s %-12s %-6s %-6s %s\n" "$u" "$exp" "$multi" "$max" "$mb"
        done < <(grep "^### " "$SSH_DB")
    else
        echo "No managed SSH accounts found."
    fi
    pause_menu
}

ssh_limits() {
    ui_header "SSH Login Limits"
    if [[ -f "$SSH_DB" ]] && grep -q "^### " "$SSH_DB"; then
        grep "^### " "$SSH_DB" | awk '{m=($5==""?"1":$5); if(m=="0")m="unlimited"; printf "  %-18s multi: %s max: %s\n", $2, ($4==""?"0":$4), m}'
        echo ""
    else
        echo "No managed SSH accounts found."
        pause_menu
        return 0
    fi

    local user exp multi max ans newmax
    read -rp "Username (blank to cancel): " user
    [[ -n "$user" ]] || return 0
    if ! getent passwd "$user" >/dev/null 2>&1; then
        print_err "User '${user}' does not exist."
        pause_menu
        return 0
    fi

    read -r exp multi max <<<"$(ssh_db_get "$user")"
    read -rp "Allow multiple logins? [y/N] (now: $([[ "$multi" == "1" ]] && echo yes || echo no)): " ans
    case "$ans" in
        y|Y|yes|YES) multi=1 ;;
        n|N|no|NO) multi=0 ;;
        *) ;;
    esac
    if [[ "$multi" -eq 1 ]]; then
        read -rp "Max concurrent logins (0=unlimited, 1-15) [${max:-3}]: " newmax
        max="${newmax:-${max:-3}}"
        if [[ ! "$max" =~ ^[0-9]+$ ]]; then
            max=3
        elif (( max > 15 )); then
            max=15
        fi
    else
        max=1
    fi

    ssh_db_put "$user" "$exp" "$multi" "$max"
    apply_ssh_login_limits "$user" "$multi" "$max"
    print_ok "Login limits for '${user}': multi=${multi} max=${max}"
    pause_menu
}

while true; do
    ui_header "SSH MANAGER"
    echo -e "  ${GREEN}1.${NC} Create SSH Account"
    echo -e "  ${GREEN}2.${NC} Delete SSH Account"
    echo -e "  ${GREEN}3.${NC} Renew SSH Account"
    echo -e "  ${GREEN}4.${NC} Check Active SSH Logins"
    echo -e "  ${GREEN}5.${NC} List SSH Accounts"
    echo -e "  ${GREEN}6.${NC} Set Multi Login / Max Logins"
    echo -e "  ${GREEN}0.${NC} Back to Main Menu"
    ui_line
    read -rp "Select option [0-6]: " opt
    case "$opt" in
        1) ssh_create ;;
        2) ssh_delete ;;
        3) ssh_renew ;;
        4) ssh_check_logins ;;
        5) ssh_list ;;
        6) ssh_limits ;;
        0|"") break ;;
        *) print_warn "Invalid selection."; sleep 1 ;;
    esac
done
