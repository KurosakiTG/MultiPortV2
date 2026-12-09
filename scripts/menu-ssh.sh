#!/bin/bash
# SSH Manager for MultiPortV2

source /usr/local/lib/multiv2/common.sh

SSH_DB="${MULTIV2_DB_DIR}/ssh.db"

ensure_ssh_bw_chain() {
    iptables -N MULTIV2_SSH >/dev/null 2>&1 || true
    iptables -C OUTPUT -j MULTIV2_SSH >/dev/null 2>&1 || iptables -I OUTPUT -j MULTIV2_SSH >/dev/null 2>&1 || true
}

add_ssh_bw_rule() {
    local u="$1"
    ensure_ssh_bw_chain
    iptables -C MULTIV2_SSH -m owner --uid-owner "$u" -j RETURN >/dev/null 2>&1 || \
        iptables -A MULTIV2_SSH -m owner --uid-owner "$u" -j RETURN >/dev/null 2>&1 || true
}

del_ssh_bw_rule() {
    local u="$1"
    iptables -D MULTIV2_SSH -m owner --uid-owner "$u" -j RETURN 2>/dev/null || true
}

get_ssh_bw_bytes() {
    local u="$1" uid val
    uid=$(id -u "$u" 2>/dev/null || echo "")
    [[ -n "$uid" ]] || { echo 0; return; }
    val=$(iptables -L MULTIV2_SSH -v -n -x 2>/dev/null | awk -v uid="$uid" '$0 ~ ("owner UID match " uid "$") && $2 ~ /^[0-9]+$/ {print $2; exit}')
    echo "${val:-0}"
}

ssh_create() {
    ui_header "Create SSH Account"
    local user pass days exp domain ip ns pub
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

    local max_conn
    read -rp "Max Connections (0 = unlimited, 1-15) [0]: " max_conn
    max_conn="${max_conn:-0}"
    if [[ ! "$max_conn" =~ ^[0-9]+$ ]] || (( max_conn > 15 )); then
        max_conn=0
    fi

    exp=$(date -d "+${days} days" +"%Y-%m-%d")
    useradd -e "$exp" -s /bin/false -M "$user"
    printf '%s:%s\n' "$user" "$pass" | chpasswd
    add_ssh_bw_rule "$user"
    if (( max_conn > 0 )); then
        printf '%s hard maxlogins %s\n' "$user" "$max_conn" >"/etc/security/limits.d/multiv2-${user}.conf"
    else
        rm -f "/etc/security/limits.d/multiv2-${user}.conf"
    fi

    mkdir -p "$MULTIV2_DB_DIR" /var/www/html
    touch "$SSH_DB"
    sed -i "/^### ${user} /d" "$SSH_DB"
    echo "### ${user} ${exp} ${max_conn}" >>"$SSH_DB"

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

    send_telegram "<b>MultiPortV2 SSH Created</b>%0AUser: <code>${user}</code>%0AExpires: <code>${exp}</code>"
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
        rm -f "/etc/security/limits.d/multiv2-${user}.conf"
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
    local user days new_exp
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
    mkdir -p "$MULTIV2_DB_DIR"
    touch "$SSH_DB"
    sed -i "/^### ${user} /d" "$SSH_DB"
    echo "### ${user} ${new_exp}" >>"$SSH_DB"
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

    # OpenSSH active [priv] sessions (filtered to managed SSH users in ssh.db)
    while read -r u; do
        [[ -n "$u" && "$u" != "unknown" ]] || continue
        [[ -f "$SSH_DB" ]] && grep -qE "^### ${u} " "$SSH_DB" || continue
        counts["$u"]=$(( ${counts["$u"]:-0} + 1 ))
    done < <(ps -eo args 2>/dev/null | awk '/^sshd: .* \[priv\]/{print $2}')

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
        printf "  %-18s %-12s %s\n" "USERNAME" "EXPIRES" "USED"
        ui_line
        while read -r _ u exp _; do
            [[ -n "${u:-}" ]] || continue
            add_ssh_bw_rule "$u"
            local b mb
            if [[ -f "${MULTIV2_USAGE_DIR}/ssh/${u}" ]]; then
                b=$(cat "${MULTIV2_USAGE_DIR}/ssh/${u}" 2>/dev/null || echo 0)
            else
                b=$(get_ssh_bw_bytes "$u")
            fi
            mb=$(awk -v b="${b:-0}" 'BEGIN {printf "%.2f MB", b / 1048576}')
            printf "  %-18s %-12s %s\n" "$u" "$exp" "$mb"
        done < <(grep "^### " "$SSH_DB")
    else
        echo "No managed SSH accounts found."
    fi
    pause_menu
}

    while true; do
        ui_header "SSH MANAGER"
        echo -e "  ${GREEN}1.${NC} Create SSH Account"
        echo -e "  ${GREEN}2.${NC} Delete SSH Account"
        echo -e "  ${GREEN}3.${NC} Renew SSH Account"
        echo -e "  ${GREEN}4.${NC} Check Active SSH Logins"
        echo -e "  ${GREEN}5.${NC} List SSH Accounts"
    echo -e "  ${GREEN}6.${NC} Set Max Connections (0=unlimited, 1-15)"
    echo -e "  ${GREEN}0.${NC} Back to Main Menu"
    ui_line
    read -rp "Select option [0-6]: " opt
    case "$opt" in
        1) ssh_create ;;
        2) ssh_delete ;;
        3) ssh_renew ;;
        4) ssh_check_logins ;;
        5) ssh_list ;;
        6)
            ui_header "Set Max Connections"
            read -rp "Username (blank to cancel): " u
            [[ -n "$u" ]] || continue
            if ! getent passwd "$u" >/dev/null 2>&1; then
                print_err "User '$u' does not exist."
                pause_menu
                continue
            fi
            read -rp "Max Connections (0 = unlimited, 1-15) [0]: " mc
            mc="${mc:-0}"
            if [[ ! "$mc" =~ ^[0-9]+$ ]] || (( mc > 15 )); then
                print_err "Enter a number between 0 and 15."
                pause_menu
                continue
            fi
            if (( mc > 0 )); then
                printf '%s hard maxlogins %s\n' "$u" "$mc" >"/etc/security/limits.d/multiv2-${u}.conf"
                print_ok "Set max connections for '${u}' to ${mc}."
            else
                rm -f "/etc/security/limits.d/multiv2-${u}.conf"
                print_ok "Set max connections for '${u}' to unlimited."
            fi
            pause_menu
            ;;
        0|"") break ;;
        *) print_warn "Invalid selection."; sleep 1 ;;
    esac
done
