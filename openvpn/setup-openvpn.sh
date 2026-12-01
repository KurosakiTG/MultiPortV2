#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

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

DOMAIN=$(tr -d '[:space:]' </etc/xray/domain)
if [[ -z "$DOMAIN" ]]; then
    echo "Domain missing in /etc/xray/domain" >&2
    exit 1
fi

rm -rf /etc/openvpn
mkdir -p /etc/openvpn /usr/lib/openvpn /var/www/html

tmp_zip=$(mktemp /tmp/vpn.XXXXXX.zip)
fetch_file "openvpn/vpn.zip" "$tmp_zip"
unzip -qo "$tmp_zip" -d /etc/openvpn/
rm -f "$tmp_zip"

if [[ -d /etc/openvpn/server/easy-rsa ]]; then
    chown -R root:root /etc/openvpn/server/easy-rsa
fi

# Copy certs/ipp inside /etc/openvpn/server so openvpn-server@ works cleanly across Debian 11/12 & Ubuntu 22/24
for f in ca.crt server.crt server.key dh2048.pem ipp.txt; do
    if [[ ! -f "/etc/openvpn/server/$f" && -f "/etc/openvpn/$f" ]]; then
        cp -f "/etc/openvpn/$f" "/etc/openvpn/server/$f"
    fi
done

# Locate openvpn-plugin-auth-pam.so across Debian/Ubuntu architectures
PAM_SO=$(find /usr/lib -name "openvpn-plugin-auth-pam.so" 2>/dev/null | head -n1 || true)
if [[ -n "$PAM_SO" && "$PAM_SO" != "/usr/lib/openvpn/openvpn-plugin-auth-pam.so" ]]; then
    ln -sf "$PAM_SO" /usr/lib/openvpn/openvpn-plugin-auth-pam.so
fi

fetch_file "openvpn/common-password" /etc/pam.d/common-password
chmod 644 /etc/pam.d/common-password

# Write modern OpenVPN 2.5/2.6 compatible server configs (no deprecated comp-lzo)
cat >/etc/openvpn/server/server-tcp.conf <<'EOF'
port 1194
proto tcp
dev tun
ca ca.crt
cert server.crt
key server.key
dh dh2048.pem
plugin /usr/lib/openvpn/openvpn-plugin-auth-pam.so login
verify-client-cert none
username-as-common-name
server 10.6.0.0 255.255.255.0
ifconfig-pool-persist ipp.txt
push "redirect-gateway def1 bypass-dhcp"
push "dhcp-option DNS 1.1.1.1"
push "dhcp-option DNS 8.8.8.8"
data-ciphers AES-256-GCM:AES-128-GCM:CHACHA20-POLY1305:AES-256-CBC
keepalive 10 120
persist-key
persist-tun
status /var/log/openvpn-tcp-status.log
verb 2
EOF

cat >/etc/openvpn/server/server-udp.conf <<'EOF'
port 2200
proto udp
dev tun
ca ca.crt
cert server.crt
key server.key
dh dh2048.pem
plugin /usr/lib/openvpn/openvpn-plugin-auth-pam.so login
verify-client-cert none
username-as-common-name
server 10.7.0.0 255.255.255.0
ifconfig-pool-persist ipp-udp.txt
push "redirect-gateway def1 bypass-dhcp"
push "dhcp-option DNS 1.1.1.1"
push "dhcp-option DNS 8.8.8.8"
data-ciphers AES-256-GCM:AES-128-GCM:CHACHA20-POLY1305:AES-256-CBC
keepalive 10 120
persist-key
persist-tun
status /var/log/openvpn-udp-status.log
verb 2
explicit-exit-notify 1
EOF

# Also keep /etc/openvpn/server-tcp.conf symlinks for any legacy tooling
ln -sf /etc/openvpn/server/server-tcp.conf /etc/openvpn/server-tcp.conf
ln -sf /etc/openvpn/server/server-udp.conf /etc/openvpn/server-udp.conf

write_ovpn_profile() {
    local outfile="$1"
    local proto="$2"
    local port="$3"
    cat >"$outfile" <<EOF
client
dev tun
proto ${proto}
remote ${DOMAIN} ${port}
resolv-retry infinite
nobind
persist-key
persist-tun
auth-user-pass
data-ciphers AES-256-GCM:AES-128-GCM:CHACHA20-POLY1305:AES-256-CBC
verb 1
<ca>
$(cat /etc/openvpn/server/ca.crt)
</ca>
EOF
}

write_ovpn_profile "/etc/openvpn/${DOMAIN}-tcp.ovpn" "tcp" "443"
write_ovpn_profile "/etc/openvpn/${DOMAIN}-udp.ovpn" "udp" "2200"
write_ovpn_profile "/etc/openvpn/${DOMAIN}-ws-ssl.ovpn" "tcp" "443"
write_ovpn_profile "/etc/openvpn/${DOMAIN}-ssl.ovpn" "tcp" "443"

cp -f /etc/openvpn/*.ovpn /var/www/html/

# Enable IP forwarding & NAT
echo 1 >/proc/sys/net/ipv4/ip_forward
DEFAULT_IFACE=$(ip -4 route show to default 2>/dev/null | awk '{print $5; exit}')
if [[ -n "$DEFAULT_IFACE" ]]; then
    iptables -t nat -C POSTROUTING -s 10.6.0.0/24 -o "$DEFAULT_IFACE" -j MASQUERADE 2>/dev/null || \
        iptables -t nat -I POSTROUTING -s 10.6.0.0/24 -o "$DEFAULT_IFACE" -j MASQUERADE
    iptables -t nat -C POSTROUTING -s 10.7.0.0/24 -o "$DEFAULT_IFACE" -j MASQUERADE 2>/dev/null || \
        iptables -t nat -I POSTROUTING -s 10.7.0.0/24 -o "$DEFAULT_IFACE" -j MASQUERADE
fi

if [[ -f /etc/default/openvpn ]]; then
    sed -i 's/#AUTOSTART="all"/AUTOSTART="all"/g' /etc/default/openvpn
fi

systemctl daemon-reload
systemctl enable --now openvpn-server@server-tcp >/dev/null 2>&1 || true
systemctl enable --now openvpn-server@server-udp >/dev/null 2>&1 || true
