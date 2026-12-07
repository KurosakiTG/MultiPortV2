#!/bin/bash
# Unified account expiry cleaner for MultiPortV2

set -u
source /usr/local/lib/multiv2/xray-mgr.sh
source /usr/local/lib/multiv2/ssh-mgr.sh

LOG_DIR="/var/log/multiv2"
LOG_FILE="${LOG_DIR}/expiry.log"
ARCHIVE="${MULTIV2_DB_DIR}/expired.db"
mkdir -p "$LOG_DIR" "$MULTIV2_DB_DIR"

log() {
    printf '%s %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOG_FILE"
}

now_ts=$(date -d "$(date +%Y-%m-%d)" +%s)

# Returns 0 and sets expiry_ts when the date is valid and in the past
# (one full day of grace: an account expiring today stays until tomorrow).
expired() {
    local exp_date="$1" expiry_ts
    exp_date="${exp_date%% *}"
    expiry_ts=$(date -d "$exp_date" +%s 2>/dev/null || true)
    if [[ -z "$expiry_ts" || "$expiry_ts" -le 0 ]]; then
        return 1
    fi
    (( expiry_ts + 86400 <= now_ts ))
}

# 1. Xray accounts (vless, vmess, trojan, shadowsocks)
for proto in vless vmess trojan shadowsocks; do
    db=$(xray_db_file "$proto")
    [[ -f "$db" ]] || continue

    while read -r line; do
        read -r _ user exp _ _ <<<"$line"
        [[ -n "${user:-}" && -n "${exp:-}" ]] || continue
        if expired "$exp"; then
            printf '%s %s %s\n' "$(date '+%F %T')" "$proto" "$line" >>"$ARCHIVE"
            xray_delete_client "$proto" "$user" || true
            log "Expired ${proto}: ${user} (${exp})"
        fi
    done < <(grep -E "^### " "$db" 2>/dev/null || true)
done

# 2. SSH / OpenVPN system accounts (including multi-login accounts)
if [[ -f "$SSH_DB" ]]; then
    while read -r line; do
        read -r _ user exp multi max <<<"$line"
        [[ -n "${user:-}" && -n "${exp:-}" ]] || continue
        if expired "$exp"; then
            printf '%s ssh %s\n' "$(date '+%F %T')" "$line" >>"$ARCHIVE"
            pkill -u "$user" >/dev/null 2>&1 || true
            del_ssh_bw_rule "$user"
            remove_ssh_login_limits "$user"
            remove_ssh_usage "$user"
            if getent passwd "$user" >/dev/null 2>&1; then
                userdel -f "$user" >/dev/null 2>&1 || true
            fi
            sed -i "/^### ${user} /d" "$SSH_DB"
            rm -f "/var/www/html/ssh-${user}.txt"
            log "Expired ssh: ${user} (${exp}) multi=${multi:-0} max=${max:-1}"
        fi
    done < <(grep -E "^### " "$SSH_DB" 2>/dev/null || true)
fi
