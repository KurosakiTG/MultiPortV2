#!/bin/bash
# MultiPortV2 Licensed Loader
set -euo pipefail

LICENSE_API="${LICENSE_API:-https://work.lunafreiya.my.id/check}"
BUNDLE_URL="${BUNDLE_URL:-https://raw.githubusercontent.com/KurosakiTG/MultiPortV2/main/multiv2-bundle.tar.gz.enc}"

if [[ "$EUID" -ne 0 ]]; then
    echo "Run as root." >&2
    exit 1
fi

command -v curl >/dev/null 2>&1 || { apt-get update -y >/dev/null && apt-get install -y curl jq openssl >/dev/null; }
command -v jq >/dev/null 2>&1 || apt-get install -y jq openssl >/dev/null

MY_IP=$(curl -fsSL --max-time 8 https://api.ipify.org || curl -fsSL --max-time 8 https://ipv4.icanhazip.com)
MY_IP=$(printf '%s' "$MY_IP" | tr -d '[:space:]')

RESP=$(curl -fsSL --max-time 10 "${LICENSE_API}?ip=${MY_IP}" 2>/dev/null || true)
VALID=$(jq -r '.valid // false' <<<"$RESP" 2>/dev/null || echo "false")

if [[ "$VALID" != "true" ]]; then
    ERR=$(jq -r '.error // "Unauthorized IP"' <<<"$RESP" 2>/dev/null || echo "Unauthorized IP")
    echo "[ERROR] License check failed for ${MY_IP}: ${ERR}" >&2
    exit 1
fi

BUNDLE_KEY=$(jq -r '.key // empty' <<<"$RESP")
if [[ -z "$BUNDLE_KEY" ]]; then
    echo "[ERROR] Missing decryption key from license server." >&2
    exit 1
fi

WORK_DIR=$(mktemp -d /tmp/.mv2.XXXXXX)
trap 'rm -rf "$WORK_DIR"' EXIT

curl -fsSL "$BUNDLE_URL" -o "${WORK_DIR}/bundle.enc"
BUNDLE_KEY="$BUNDLE_KEY" openssl enc -d -aes-256-cbc -pbkdf2 \
    -in "${WORK_DIR}/bundle.enc" \
    -out "${WORK_DIR}/bundle.tar.gz" \
    -pass env:BUNDLE_KEY

tar -xzf "${WORK_DIR}/bundle.tar.gz" -C "$WORK_DIR"
rm -f "${WORK_DIR}/bundle.enc" "${WORK_DIR}/bundle.tar.gz"

bash "${WORK_DIR}/install.sh"

mkdir -p /etc/multiv2
jq -nc --arg ip "$MY_IP" \
    --arg name "$(jq -r '.name // "default"' <<<"$RESP")" \
    --arg exp "$(jq -r '.exp // "-"' <<<"$RESP")" \
    '{ip:$ip, name:$name, exp:$exp}' >/etc/multiv2/license.json
chmod 644 /etc/multiv2/license.json
