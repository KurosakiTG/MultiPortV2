#!/bin/bash
# Unified Xray quota enforcer for MultiPortV2

set -u
source /usr/local/lib/multiv2/xray-mgr.sh

PROTO="${1:-}"
case "$PROTO" in
    vmess|vless|trojan|shadowsocks) ;;
    *)
        echo "Usage: $0 {vmess|vless|trojan|shadowsocks}" >&2
        exit 1
        ;;
esac

DB_FILE=$(xray_db_file "$PROTO")
USAGE_DIR="${MULTIV2_USAGE_DIR}/${PROTO}"
mkdir -p "$USAGE_DIR"

while true; do
    sleep 30
    [[ -f "$DB_FILE" ]] || continue

    while read -r _ user exp secret quota_bytes; do
        [[ -n "${user:-}" ]] || continue
        quota_bytes="${quota_bytes:-0}"

        # Query and reset downlink + uplink stats for this user
        down=$( "$XRAY_BIN" api stats --server=127.0.0.1:10000 -name "user>>>${user}>>>traffic>>>downlink" -reset 2>/dev/null | awk -F'"' '/"value"/{print $2}' || echo 0 )
        up=$( "$XRAY_BIN" api stats --server=127.0.0.1:10000 -name "user>>>${user}>>>traffic>>>uplink" -reset 2>/dev/null | awk -F'"' '/"value"/{print $2}' || echo 0 )
        down="${down:-0}"
        up="${up:-0}"
        [[ "$down" =~ ^[0-9]+$ ]] || down=0
        [[ "$up" =~ ^[0-9]+$ ]] || up=0

        prev=0
        [[ -f "${USAGE_DIR}/${user}" ]] && prev=$(cat "${USAGE_DIR}/${user}" 2>/dev/null || echo 0)
        [[ "$prev" =~ ^[0-9]+$ ]] || prev=0

        total=$((prev + down + up))
        echo "$total" >"${USAGE_DIR}/${user}"

        if (( quota_bytes > 0 && total > quota_bytes )); then
            xray_delete_client "$PROTO" "$user" || true
            send_telegram "<b>MultiPortV2 Quota Exceeded</b>%0AProtocol: <code>${PROTO}</code>%0AUser: <code>${user}</code>%0AUsage: <code>$(bytes_to_human "$total")</code>"
        fi
    done < <(grep -E "^### " "$DB_FILE" 2>/dev/null || true)
done
