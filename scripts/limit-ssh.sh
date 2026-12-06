#!/bin/bash
# Persistent SSH bandwidth accounting for MultiPortV2.
set -u

source /usr/local/lib/multiv2/common.sh
source /usr/local/lib/multiv2/ssh-mgr.sh

mkdir -p "$SSH_USAGE_DIR" "$SSH_SNAP_DIR"

while true; do
    ensure_ssh_bw_chain
    if [[ -f "$SSH_DB" ]]; then
        while read -r _ u exp multi max; do
            [[ -n "${u:-}" ]] || continue
            getent passwd "$u" >/dev/null 2>&1 || continue
            add_ssh_bw_rule "$u"
            ssh_bw_accumulate "$u"
            if ssh_db_has_limits "$u"; then
                apply_ssh_login_limits "$u" "${multi:-0}" "${max:-1}"
            fi
        done < <(grep '^### ' "$SSH_DB" 2>/dev/null || true)
    fi
    sleep 30
done
