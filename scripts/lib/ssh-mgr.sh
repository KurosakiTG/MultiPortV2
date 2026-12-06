#!/bin/bash
# Shared SSH bandwidth accounting and login-limit helpers for MultiPortV2.

SSH_DB="${MULTIV2_DB_DIR}/ssh.db"
SSH_USAGE_DIR="${MULTIV2_USAGE_DIR}/ssh"
SSH_SNAP_DIR="${SSH_USAGE_DIR}/.last"
SSH_LIMITS_DIR="${SSH_LIMITS_DIR:-/etc/security/limits.d}"

_ssh_num() {
    local v="${1:-0}"
    [[ "$v" =~ ^[0-9]+$ ]] || v=0
    printf '%s' "$v"
}

_ssh_write() {
    local file="$1" value="$2"
    mkdir -p "$(dirname "$file")"
    printf '%s\n' "$value" >"${file}.tmp" && mv -f "${file}.tmp" "$file"
}

ensure_ssh_bw_chain() {
    iptables -N MULTIV2_SSH >/dev/null 2>&1 || true
    iptables -C OUTPUT -j MULTIV2_SSH >/dev/null 2>&1 \
        || iptables -I OUTPUT -j MULTIV2_SSH >/dev/null 2>&1 || true
}

add_ssh_bw_rule() {
    local u="$1"
    getent passwd "$u" >/dev/null 2>&1 || return 0
    ensure_ssh_bw_chain
    iptables -C MULTIV2_SSH -m owner --uid-owner "$u" -j RETURN >/dev/null 2>&1 \
        || iptables -A MULTIV2_SSH -m owner --uid-owner "$u" -j RETURN >/dev/null 2>&1 || true
}

del_ssh_bw_rule() {
    local u="$1"
    iptables -D MULTIV2_SSH -m owner --uid-owner "$u" -j RETURN 2>/dev/null || true
}

get_ssh_bw_bytes() {
    local u="$1" uid val
    uid=$(id -u "$u" 2>/dev/null || echo "")
    [[ -n "$uid" ]] || { echo 0; return; }
    val=$(iptables -L MULTIV2_SSH -v -n -x 2>/dev/null \
        | awk -v uid="$uid" '$0 ~ ("owner UID match " uid "$") && $2 ~ /^[0-9]+$/ {print $2; exit}')
    echo "${val:-0}"
}

ssh_usage_file() {
    printf '%s/%s' "$SSH_USAGE_DIR" "$1"
}

ssh_snap_file() {
    printf '%s/%s' "$SSH_SNAP_DIR" "$1"
}

init_ssh_usage() {
    mkdir -p "$SSH_USAGE_DIR" "$SSH_SNAP_DIR"
    [[ -f "$(ssh_usage_file "$1")" ]] || _ssh_write "$(ssh_usage_file "$1")" 0
    _ssh_write "$(ssh_snap_file "$1")" 0
}

remove_ssh_usage() {
    rm -f "$(ssh_usage_file "$1")" "$(ssh_snap_file "$1")"
}

# Persistent total: stored bytes + the part of the live counter not yet folded in.
ssh_bw_total() {
    local u="$1" total cur last
    total=$(_ssh_num "$(cat "$(ssh_usage_file "$u")" 2>/dev/null || echo 0)")
    cur=$(_ssh_num "$(get_ssh_bw_bytes "$u")")
    last=$(_ssh_num "$(cat "$(ssh_snap_file "$u")" 2>/dev/null || echo 0)")
    if (( cur >= last )); then
        echo $((total + cur - last))
    else
        echo $((total + cur))
    fi
}

# Fold the live iptables counter into the persistent total.
ssh_bw_accumulate() {
    local u="$1" total cur last delta
    total=$(_ssh_num "$(cat "$(ssh_usage_file "$u")" 2>/dev/null || echo 0)")
    cur=$(_ssh_num "$(get_ssh_bw_bytes "$u")")
    last=$(_ssh_num "$(cat "$(ssh_snap_file "$u")" 2>/dev/null || echo 0)")
    if (( cur >= last )); then
        delta=$((cur - last))
    else
        # Counter reset (reboot or rule re-created).
        delta=$cur
    fi
    _ssh_write "$(ssh_usage_file "$u")" $((total + delta))
    _ssh_write "$(ssh_snap_file "$u")" "$cur"
}

ssh_db_line() {
    grep -m1 "^### ${1} " "$SSH_DB" 2>/dev/null || true
}

ssh_db_has_limits() {
    local line
    line=$(ssh_db_line "$1")
    [[ -n "$line" ]] || return 1
    set -- $line
    (( $# >= 5 ))
}

ssh_db_put() {
    local u="$1" exp="$2" multi="$3" max="$4"
    mkdir -p "$MULTIV2_DB_DIR"
    touch "$SSH_DB"
    sed -i "/^### ${u} /d" "$SSH_DB"
    printf '### %s %s %s %s\n' "$u" "$exp" "$multi" "$max" >>"$SSH_DB"
}

# Prints: "<expiry> <multi> <max>"
ssh_db_get() {
    local u="$1" line exp multi max
    line=$(ssh_db_line "$u")
    read -r _ _ exp multi max <<<"$line"
    printf '%s %s %s\n' "${exp:-}" "$(_ssh_num "${multi:-0}")" "$(_ssh_num "${max:-1}")"
}

apply_ssh_login_limits() {
    local u="$1" multi="$2" max="$3" limit
    max=$(_ssh_num "$max")
    (( max <= 15 )) || max=15
    if [[ "$multi" == "1" ]]; then
        if (( max == 0 )); then
            # 0 means unlimited: no maxlogins restriction.
            remove_ssh_login_limits "$u"
            return 0
        fi
        limit="$max"
    else
        limit=1
    fi
    limit=$(_ssh_num "$limit")
    (( limit >= 1 )) || limit=1
    mkdir -p "$SSH_LIMITS_DIR"
    cat >"${SSH_LIMITS_DIR}/multiv2-${u}.conf" <<EOF
# Managed by MultiPortV2
${u} hard maxlogins ${limit}
EOF
}

remove_ssh_login_limits() {
    rm -f "${SSH_LIMITS_DIR}/multiv2-${1}.conf"
}
