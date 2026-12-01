#!/bin/bash
set -euo pipefail

REPO="${MULTIV2_REPO:-https://raw.githubusercontent.com/KurosakiTG/MultiPortV2/main/}"
LOCAL_SRC="${MULTIV2_SRC:-}"

fetch_file() {
    local rel="$1"
    local dest="$2"
    if [[ -n "$LOCAL_SRC" && -f "${LOCAL_SRC}/${rel}" ]]; then
        cp -f "${LOCAL_SRC}/${rel}" "$dest"
    else
        curl -fsSL "${REPO}${rel}" -o "$dest"
    fi
}

DOMAIN=""
if [[ -s /etc/xray/domain ]]; then
    DOMAIN=$(tr -d '[:space:]' </etc/xray/domain)
elif [[ -s /root/domain ]]; then
    DOMAIN=$(tr -d '[:space:]' </root/domain)
fi

if [[ -z "$DOMAIN" ]]; then
    echo "No domain found in /etc/xray/domain or /root/domain" >&2
    exit 1
fi

PUBLIC_IP=$(curl -fsSL --max-time 10 https://api.ipify.org 2>/dev/null || \
            curl -fsSL --max-time 10 https://ipv4.icanhazip.com 2>/dev/null || true)
PUBLIC_IP=$(printf '%s' "$PUBLIC_IP" | tr -d '[:space:]')

DEFAULT_NS="ns-${DOMAIN}"
NS_INPUT="${SLOWDNS_NS:-}"
if [[ -z "$NS_INPUT" && -t 0 ]]; then
    read -rp "SlowDNS nameserver [${DEFAULT_NS}]: " NS_INPUT || NS_INPUT=""
fi
NS_INPUT="${NS_INPUT:-$DEFAULT_NS}"
NS_INPUT="${NS_INPUT%.}"
if [[ "$NS_INPUT" != *.* ]]; then
    NS_INPUT="${NS_INPUT}.${DOMAIN}"
fi
NS_DOMAIN="$NS_INPUT"
if [[ ! "$NS_DOMAIN" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]]; then
    echo "Invalid SlowDNS nameserver: ${NS_DOMAIN}" >&2
    exit 1
fi

DEFAULT_TARGET="${DOMAIN}"
NS_TARGET_INPUT="${SLOWDNS_TARGET:-}"
if [[ -z "$NS_TARGET_INPUT" && -t 0 ]]; then
    read -rp "SlowDNS nameserver target [${DEFAULT_TARGET}]: " NS_TARGET_INPUT || NS_TARGET_INPUT=""
fi
NS_TARGET="${NS_TARGET_INPUT:-$DEFAULT_TARGET}"
NS_TARGET="${NS_TARGET%.}"
if [[ "$NS_TARGET" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    PUBLIC_IP="$NS_TARGET"
    NS_TARGET="$NS_DOMAIN"
fi
if [[ "$NS_TARGET" != *.* ]]; then
    NS_TARGET="${NS_TARGET}.${DOMAIN}"
fi

mkdir -p /etc/slowdns /etc/xray
printf '%s\n' "$NS_DOMAIN" >/etc/xray/dns
printf '%s\n' "$NS_DOMAIN" >/etc/slowdns/nameserver
printf '%s\n' "$NS_TARGET" >/etc/slowdns/target
if [[ -n "$PUBLIC_IP" ]]; then
    printf '%s\n' "$PUBLIC_IP" >/etc/slowdns/public-ip
fi

systemctl stop client server server80 server443 >/dev/null 2>&1 || true

fetch_file "bin/dnstt-server" /etc/slowdns/dnstt-server.tmp
fetch_file "bin/dnstt-client" /etc/slowdns/dnstt-client.tmp
install -m 755 /etc/slowdns/dnstt-server.tmp /etc/slowdns/dnstt-server
install -m 755 /etc/slowdns/dnstt-client.tmp /etc/slowdns/dnstt-client
rm -f /etc/slowdns/dnstt-server.tmp /etc/slowdns/dnstt-client.tmp

if [[ -n "${SLOWDNS_PRIVKEY:-}" && -n "${SLOWDNS_PUBKEY:-}" ]]; then
    printf '%s\n' "$SLOWDNS_PRIVKEY" >/etc/slowdns/server.key
    printf '%s\n' "$SLOWDNS_PUBKEY" >/etc/slowdns/server.pub
elif [[ -t 0 && "${MULTIV2_NONINTERACTIVE:-0}" != "1" ]]; then
    read -rp "Use custom SlowDNS private/public key? [y/N]: " use_custom_key || use_custom_key="n"
    if [[ "$use_custom_key" =~ ^[Yy]$ ]]; then
        read -rp "Enter SlowDNS Private Key (hex): " custom_priv
        read -rp "Enter SlowDNS Public Key (hex): " custom_pub
        if [[ -n "$custom_priv" && -n "$custom_pub" ]]; then
            printf '%s\n' "$custom_priv" >/etc/slowdns/server.key
            printf '%s\n' "$custom_pub" >/etc/slowdns/server.pub
        fi
    fi
fi

if [[ ! -s /etc/slowdns/server.key || ! -s /etc/slowdns/server.pub ]]; then
    /etc/slowdns/dnstt-server -gen-key \
        -privkey-file /etc/slowdns/server.key \
        -pubkey-file /etc/slowdns/server.pub
fi
chmod 600 /etc/slowdns/server.key
chmod 644 /etc/slowdns/server.pub

for unit in client server server80 server443; do
    fetch_file "slowdns/${unit}.service" "/etc/systemd/system/${unit}.service"
    sed -i "s/__NS_DOMAIN__/${NS_DOMAIN}/g" "/etc/systemd/system/${unit}.service"
    chmod 644 "/etc/systemd/system/${unit}.service"
done

for port in 5300 80 443; do
    iptables -C INPUT -p udp --dport "$port" -j ACCEPT 2>/dev/null || \
        iptables -I INPUT -p udp --dport "$port" -j ACCEPT 2>/dev/null || true
done
iptables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null || \
    iptables -t nat -I PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null || true

systemctl daemon-reload
systemctl enable --now client server server80 server443 >/dev/null 2>&1 || true

echo "SlowDNS installed for ${NS_DOMAIN}"
echo "Public key: $(cat /etc/slowdns/server.pub)"

CF_ID="${CF_ID:-${CLOUDFLARE_EMAIL:-}}"
CF_KEY="${CF_KEY:-${CLOUDFLARE_API_KEY:-}}"
CF_ZONE_ID="${CF_ZONE_ID:-${CLOUDFLARE_ZONE_ID:-}}"

if [[ -z "$CF_ID" || -z "$CF_KEY" ]]; then
    if [[ -t 0 && "${MULTIV2_NONINTERACTIVE:-0}" != "1" ]]; then
        read -rp "Cloudflare email for NS record sync (blank to skip): " CF_ID || CF_ID=""
        if [[ -n "$CF_ID" ]]; then
            read -rsp "Cloudflare Global API key: " CF_KEY || CF_KEY=""
            echo
        fi
    fi
fi

if [[ -z "$CF_ID" || -z "$CF_KEY" ]]; then
    echo "Skipped Cloudflare DNS sync (no credentials supplied)."
    exit 0
fi

CF_API="https://api.cloudflare.com/client/v4"
CF_HEADERS=(-H "X-Auth-Email: ${CF_ID}" -H "X-Auth-Key: ${CF_KEY}" -H "Content-Type: application/json")

find_zone() {
    if [[ -n "$CF_ZONE_ID" ]]; then
        printf '%s' "$CF_ZONE_ID"
        return 0
    fi
    local candidate="$NS_DOMAIN" zone
    while [[ "$candidate" == *.* ]]; do
        zone=$(curl -fsSL "${CF_API}/zones?name=${candidate}&status=active&per_page=50" "${CF_HEADERS[@]}" 2>/dev/null | \
               jq -r '.result[0].id // empty' 2>/dev/null || true)
        if [[ -n "$zone" && "$zone" != "null" ]]; then
            printf '%s' "$zone"
            return 0
        fi
        candidate="${candidate#*.}"
    done
    return 1
}

upsert_record() {
    local zone="$1" type="$2" name="$3" content="$4" payload record_id
    payload=$(jq -nc --arg type "$type" --arg name "$name" --arg content "$content" \
        '{type:$type, name:$name, content:$content, proxied:false, ttl:1}')
    record_id=$(curl -fsSL "${CF_API}/zones/${zone}/dns_records?type=${type}&name=${name}&per_page=50" "${CF_HEADERS[@]}" 2>/dev/null | \
                jq -r '.result[0].id // empty' 2>/dev/null || true)
    if [[ -n "$record_id" && "$record_id" != "null" ]]; then
        curl -fsSLX PUT "${CF_API}/zones/${zone}/dns_records/${record_id}" "${CF_HEADERS[@]}" --data "$payload" | jq -e '.success == true' >/dev/null
    else
        curl -fsSLX POST "${CF_API}/zones/${zone}/dns_records" "${CF_HEADERS[@]}" --data "$payload" | jq -e '.success == true' >/dev/null
    fi
}

if zone=$(find_zone); then
    [[ -n "$PUBLIC_IP" ]] && upsert_record "$zone" A "$NS_DOMAIN" "$PUBLIC_IP" || true
    upsert_record "$zone" NS "$NS_DOMAIN" "$NS_TARGET"
    echo "Cloudflare DNS updated: ${NS_DOMAIN} -> ${NS_TARGET}"
else
    echo "WARNING: Cloudflare zone not found for ${NS_DOMAIN}" >&2
fi
