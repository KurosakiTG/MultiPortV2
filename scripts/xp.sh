#!/bin/bash
# Unified account expiry cleaner for MultiPortV2

set -u
source /usr/local/lib/multiv2/xray-mgr.sh

now_ts=$(date -d "$(date +%Y-%m-%d)" +%s)

# 1. Xray accounts (vless, vmess, trojan, shadowsocks)
for proto in vless vmess trojan shadowsocks; do
    db=$(xray_db_file "$proto")
    [[ -f "$db" ]] || continue

    while read -r _ user exp _ _; do
        [[ -n "${user:-}" && -n "${exp:-}" ]] || continue
        exp_ts=$(date -d "$exp" +%s 2>/dev/null || echo 0)
        if (( exp_ts <= now_ts )); then
            xray_delete_client "$proto" "$user" || true
            echo "Expired ${proto}: ${user} (${exp})"
        fi
    done < <(grep -E "^### " "$db" 2>/dev/null || true)
done

# 2. SSH / OpenVPN system accounts
ssh_db="${MULTIV2_DB_DIR}/ssh.db"
if [[ -f "$ssh_db" ]]; then
    while read -r _ user exp; do
        [[ -n "${user:-}" && -n "${exp:-}" ]] || continue
        exp_ts=$(date -d "$exp" +%s 2>/dev/null || echo 0)
        if (( exp_ts <= now_ts )); then
            if getent passwd "$user" >/dev/null 2>&1; then
                userdel -f "$user" >/dev/null 2>&1 || true
            fi
            sed -i "/^### ${user} /d" "$ssh_db"
            rm -f "/var/www/html/ssh-${user}.txt"
            echo "Expired ssh: ${user} (${exp})"
        fi
    done < <(grep -E "^### " "$ssh_db" 2>/dev/null || true)
fi
