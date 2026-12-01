# MultiPortV2

Clean, refactored multi-protocol VPN & proxy autoscript rebuilt from `MultiPortBeta` with **XHTTP** support and cross-distro compatibility.

## Supported Operating Systems (`x86_64`)

- Ubuntu **22.04** LTS (Jammy)
- Ubuntu **24.04** LTS (Noble)
- Debian **11** (Bullseye)
- Debian **12** (Bookworm)

## Included Protocols & Ports

| Service | Protocols / Transports | Public Ports |
|---|---|---|
| **Xray VLESS** | WebSocket (`/vless`), gRPC (`vless-grpc`), **XHTTP** (`/vless-xhttp`) | `443` (TLS), `80` (WS/XHTTP) |
| **Xray VMess** | WebSocket (`/vmess`), gRPC (`vmess-grpc`), **XHTTP** (`/vmess-xhttp`) | `443` (TLS), `80` (WS/XHTTP) |
| **Xray Trojan** | WebSocket (`/trojan-ws`), gRPC (`trojan-grpc`), **XHTTP** (`/trojan-xhttp`) | `443` (TLS) |
| **Xray Shadowsocks** | WebSocket (`/ss-ws`), gRPC (`ss-grpc`) (`aes-128-gcm`) | `443` (TLS), `80` (WS) |
| **OpenSSH** | Direct SSH, SSL-muxed SSH | `22`, `99`, `169`, `2269`, `3369`, `443` |
| **Dropbear** | Direct Dropbear | `83`, `109` |
| **SSH WebSocket** | WS & WSS (`/`, `/ssh`, `/ssh-ws`) | `80`, `8080`, `2086`, `443` |
| **OpenVPN** | TCP (`1194`, `443`), UDP (`2200`), OVPN WebSocket (`/openvpn`, `/ovpn`) | `443`, `1194`, `2200` |
| **SlowDNS (`dnstt`)** | `dnstt-server` + `dnstt-client` | UDP `53` (->`5300`), `80`, `443` / `127.0.0.1:88` |
| **Squid Proxy** | HTTP/CONNECT Proxy | `3128` |
| **BadVPN UDPGW** | UDP forwarding (`badvpn@.service`) | `127.0.0.1:7100`, `7200`, `7300` |
| **Config Server** | Nginx HTTPS download for `.ovpn` & client `.txt` | `81` |

## Quick Install

```bash
curl -fsSL https://raw.githubusercontent.com/KurosakiTG/MultiPortV2/main/install.sh -o install.sh
chmod +x install.sh
sudo bash install.sh
```

### Non-Interactive Install (Optional Env Vars)

```bash
DOMAIN=vpn.example.com \
SLOWDNS_NS=ns-vpn.example.com \
MULTIV2_NONINTERACTIVE=1 \
sudo -E bash install.sh
```

Optional environment variables:
- `XRAY_VERSION` (default `v26.11.9`, falls back to latest release)
- `CF_ID`, `CF_KEY`, `CF_ZONE_ID` (for automatic Cloudflare SlowDNS `A` & `NS` record sync)
- `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` (for account creation & quota alerts)

## Architecture Improvements over `MultiPortBeta`

- **Valid JSON Xray Config + `jq` CRUD**: Eliminates fragile `sed` marker injection and fixes broken Shadowsocks expiry/quota parsing.
- **XHTTP Support**: Adds Xray `xhttp` inbounds (`10009`–`10011`) routed over HTTP/2 (`h2c` `grpc_pass`) on port `443` and HTTP/1.1 on port `80` with prefix matching (`path_beg`) for `auto`, `packet-up`, `stream-up`, and `stream-one`.
- **Parameterized Systemd Units**: Uses `badvpn@.service` and `xray-limit@.service` + a single `limit-xray.sh` script.
- **Ubuntu 24.04 & Debian 12 Fixes**:
  - Disables socket-activated `ssh.socket` so multi-port `sshd_config` takes effect on Ubuntu 24.04.
  - Removes obsolete `dns_v4_first` from `squid.conf` (which fails on Squid 5/6).
  - Uses modern `data-ciphers` instead of deprecated `comp-lzo` in OpenVPN 2.6.
  - Falls back to `journalctl` when `/var/log/auth.log` is absent.
  - Auto-adapts Nginx `http2 on;` directive if Nginx >= `1.25.1`.

## Management CLI

Run `menu` as root (or directly invoke `vless`, `vmess`, `trojan`, `shadowsocks`, `ssh-menu`, `xp`).
