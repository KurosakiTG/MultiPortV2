#!/bin/bash
# Unified Xray Protocol Manager for MultiPortV2

source /usr/local/lib/multiv2/xray-mgr.sh

PROTO="${1:-}"
case "$PROTO" in
    vless|vmess|trojan|shadowsocks) ;;
    *)
        echo "Usage: $0 {vless|vmess|trojan|shadowsocks}" >&2
        exit 1
        ;;
esac

PROTO_TITLE="${PROTO^^}"

xray_user_taken() {
    local u="$1" p db
    for p in vless vmess trojan shadowsocks; do
        db=$(xray_db_file "$p")
        if [[ -f "$db" ]] && grep -qE "^### ${u} " "$db"; then
            return 0
        fi
    done
    return 1
}

action_create() {
    ui_header "Create ${PROTO_TITLE} Account"
    local user days quota
    while true; do
        read -rp "Username (a-zA-Z0-9_): " user
        if [[ -z "$user" ]]; then
            return 0
        fi
        if [[ ! "$user" =~ ^[a-zA-Z0-9_]+$ ]]; then
            print_err "Invalid username. Use letters, numbers, and underscores only."
            continue
        fi
        if xray_user_taken "$user"; then
            print_err "Username '$user' already exists."
            continue
        fi
        break
    done

    read -rp "Validity (days) [30]: " days
    days="${days:-30}"
    [[ "$days" =~ ^[0-9]+$ ]] || days=30

    read -rp "Quota limit in GB (0 = unlimited) [0]: " quota
    quota="${quota:-0}"
    [[ "$quota" =~ ^[0-9]+$ ]] || quota=0

    if xray_create_client "$PROTO" "$user" "$days" "$quota"; then
        ui_header "${PROTO_TITLE} Account Created"
        cat "/var/www/html/${PROTO}-${user}.txt"
        echo ""
        echo -e "Config URL: http://$(get_domain):81/${PROTO}-${user}.txt"
    else
        print_err "Failed to create ${PROTO_TITLE} account."
    fi
    pause_menu
}

select_client_from_db() {
    local db
    db=$(xray_db_file "$PROTO")
    if [[ ! -f "$db" ]] || ! grep -q "^### " "$db"; then
        echo "No ${PROTO_TITLE} accounts found."
        pause_menu
        return 1
    fi
    grep "^### " "$db" | awk '{printf "  %-18s exp: %s\n", $2, $3}' | nl -w2 -s') '
    echo ""
    read -rp "Enter username (blank to cancel): " SELECTED_USER
    [[ -n "$SELECTED_USER" ]] || return 1
    if ! xray_client_exists "$PROTO" "$SELECTED_USER"; then
        print_err "User '${SELECTED_USER}' not found in ${PROTO_TITLE}."
        pause_menu
        return 1
    fi
    return 0
}

action_delete() {
    ui_header "Delete ${PROTO_TITLE} Account"
    SELECTED_USER=""
    select_client_from_db || return 0
    if xray_delete_client "$PROTO" "$SELECTED_USER"; then
        print_ok "Deleted ${PROTO_TITLE} user '${SELECTED_USER}'."
    else
        print_err "Failed to delete '${SELECTED_USER}'."
    fi
    pause_menu
}

action_renew() {
    ui_header "Renew ${PROTO_TITLE} Account"
    SELECTED_USER=""
    select_client_from_db || return 0
    local days new_exp
    read -rp "Add days [30]: " days
    days="${days:-30}"
    [[ "$days" =~ ^[0-9]+$ ]] || days=30
    if new_exp=$(xray_renew_client "$PROTO" "$SELECTED_USER" "$days"); then
        print_ok "Renewed '${SELECTED_USER}' until ${new_exp}."
    else
        print_err "Failed to renew '${SELECTED_USER}'."
    fi
    pause_menu
}

action_check_logins() {
    ui_header "${PROTO_TITLE} User Bandwidth Usage"
    local db
    db=$(xray_db_file "$PROTO")
    if [[ ! -f "$db" ]] || ! grep -q "^### " "$db"; then
        echo "No ${PROTO_TITLE} accounts found."
        pause_menu
        return 0
    fi
    printf "  %-18s %-12s %-14s %s\n" "USERNAME" "EXPIRES" "USED" "QUOTA"
    ui_line
    while read -r _ user exp _ quota_bytes; do
        [[ -n "${user:-}" ]] || continue
        local usage_b="0" mb
        [[ -f "${MULTIV2_USAGE_DIR}/${PROTO}/${user}" ]] && usage_b=$(cat "${MULTIV2_USAGE_DIR}/${PROTO}/${user}")
        mb=$(awk -v b="${usage_b:-0}" 'BEGIN {printf "%.2f MB", b / 1048576}')
        printf "  %-18s %-12s %-14s %s\n" "$user" "$exp" "$mb" "$(bytes_to_human "${quota_bytes:-0}")"
    done < <(grep "^### " "$db")
    pause_menu
}

action_show_config() {
    ui_header "${PROTO_TITLE} Account Config"
    SELECTED_USER=""
    select_client_from_db || return 0
    if [[ -f "/var/www/html/${PROTO}-${SELECTED_USER}.txt" ]]; then
        cat "/var/www/html/${PROTO}-${SELECTED_USER}.txt"
        echo ""
        echo -e "Config URL: http://$(get_domain):81/${PROTO}-${SELECTED_USER}.txt"
    else
        print_err "Config file not found for '${SELECTED_USER}'."
    fi
    pause_menu
}

while true; do
    ui_header "${PROTO_TITLE} MANAGER"
    echo -e "  ${GREEN}1.${NC} Create ${PROTO_TITLE} Account"
    echo -e "  ${GREEN}2.${NC} Delete ${PROTO_TITLE} Account"
    echo -e "  ${GREEN}3.${NC} Renew ${PROTO_TITLE} Account"
    echo -e "  ${GREEN}4.${NC} Check ${PROTO_TITLE} Active Logins & Usage"
    echo -e "  ${GREEN}5.${NC} Show ${PROTO_TITLE} Config & Share Links"
    echo -e "  ${GREEN}0.${NC} Back to Main Menu"
    ui_line
    read -rp "Select option [0-5]: " opt
    case "$opt" in
        1) action_create ;;
        2) action_delete ;;
        3) action_renew ;;
        4) action_check_logins ;;
        5) action_show_config ;;
        0|"") break ;;
        *) print_warn "Invalid selection."; sleep 1 ;;
    esac
done
