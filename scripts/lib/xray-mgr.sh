#!/bin/bash
# Unified jq-based Xray client & config manager for MultiPortV2

source /usr/local/lib/multiv2/common.sh

xray_tags_for_proto() {
    case "$1" in
        vless)       echo "vless-ws vless-grpc vless-xhttp" ;;
        vmess)       echo "vmess-ws vmess-grpc vmess-xhttp" ;;
        trojan)      echo "trojan-ws trojan-grpc trojan-xhttp" ;;
        shadowsocks) echo "ss-ws ss-grpc" ;;
        *) return 1 ;;
    esac
}

xray_db_file() {
    echo "${MULTIV2_DB_DIR}/${1}.db"
}

xray_client_exists() {
    local proto="$1"
    local user="$2"
    local db
    db=$(xray_db_file "$proto")
    [[ -f "$db" ]] && grep -qE "^### ${user} " "$db"
}

xray_apply_config() {
    local tmp_cfg="$1"
    if ! jq empty "$tmp_cfg" >/dev/null 2>&1; then
        print_err "Generated Xray JSON is invalid; aborting update."
        rm -f "$tmp_cfg"
        return 1
    fi
    if [[ -x "$XRAY_BIN" ]] && ! "$XRAY_BIN" run -test -config "$tmp_cfg" >/dev/null 2>&1; then
        print_err "Xray config test failed; aborting update."
        rm -f "$tmp_cfg"
        return 1
    fi
    mv -f "$tmp_cfg" "$XRAY_CFG"
    chmod 644 "$XRAY_CFG"
    systemctl restart xray >/dev/null 2>&1 || true
}

xray_add_to_json() {
    local proto="$1"
    local user="$2"
    local secret="$3"
    local tmp_cfg tags_json client_obj

    tmp_cfg=$(mktemp /tmp/xray-cfg.XXXXXX.json)
    tags_json=$(printf '%s\n' $(xray_tags_for_proto "$proto") | jq -R . | jq -s .)

    case "$proto" in
        vless)
            client_obj=$(jq -nc --arg id "$secret" --arg email "$user" '{id:$id, email:$email}')
            ;;
        vmess)
            client_obj=$(jq -nc --arg id "$secret" --arg email "$user" '{id:$id, alterId:0, email:$email}')
            ;;
        trojan)
            client_obj=$(jq -nc --arg pw "$secret" --arg email "$user" '{password:$pw, email:$email}')
            ;;
        shadowsocks)
            client_obj=$(jq -nc --arg pw "$secret" --arg email "$user" '{method:"aes-128-gcm", password:$pw, email:$email}')
            ;;
        *) return 1 ;;
    esac

    jq --argjson tags "$tags_json" --argjson client "$client_obj" '
        .inbounds |= map(
            if (.tag as $t | $tags | index($t)) then
                .settings.clients = ((.settings.clients // []) | map(select(.email != $client.email)) + [$client])
            else . end
        )
    ' "$XRAY_CFG" >"$tmp_cfg"

    xray_apply_config "$tmp_cfg"
}

xray_remove_from_json() {
    local proto="$1"
    local user="$2"
    local tmp_cfg tags_json

    tmp_cfg=$(mktemp /tmp/xray-cfg.XXXXXX.json)
    tags_json=$(printf '%s\n' $(xray_tags_for_proto "$proto") | jq -R . | jq -s .)

    jq --argjson tags "$tags_json" --arg email "$user" '
        .inbounds |= map(
            if (.tag as $t | $tags | index($t)) then
                .settings.clients = ((.settings.clients // []) | map(select(.email != $email)))
            else . end
        )
    ' "$XRAY_CFG" >"$tmp_cfg"

    xray_apply_config "$tmp_cfg"
}

xray_write_client_file() {
    local proto="$1"
    local user="$2"
    local exp="$3"
    local secret="$4"
    local quota_bytes="$5"

    local domain ns pubkey quota_human out_file
    domain=$(get_domain)
    ns=$(get_ns)
    pubkey=$(get_pubkey)
    quota_human=$(bytes_to_human "$quota_bytes")
    out_file="/var/www/html/${proto}-${user}.txt"
    mkdir -p /var/www/html

    case "$proto" in
        vless)
            local l_ws_tls="vless://${secret}@${domain}:443?encryption=none&security=tls&sni=${domain}&type=ws&host=${domain}&path=%2Fvless#${user}"
            local l_ws_ntls="vless://${secret}@${domain}:80?encryption=none&security=none&type=ws&host=${domain}&path=%2Fvless#${user}"
            local l_grpc="vless://${secret}@${domain}:443?encryption=none&security=tls&sni=${domain}&type=grpc&serviceName=vless-grpc&mode=gun#${user}"
            local l_xhttp_tls="vless://${secret}@${domain}:443?encryption=none&security=tls&sni=${domain}&type=xhttp&mode=auto&path=%2Fvless-xhttp#${user}"
            local l_xhttp_ntls="vless://${secret}@${domain}:80?encryption=none&security=none&type=xhttp&mode=auto&host=${domain}&path=%2Fvless-xhttp#${user}"
            cat >"$out_file" <<EOF
====================================================================
                  MultiPortV2 - VLESS Account
====================================================================
Username     : ${user}
Domain       : ${domain}
UUID         : ${secret}
Quota        : ${quota_human}
Expires      : ${exp}
SlowDNS Host : ${ns}
SlowDNS Key  : ${pubkey}

--- Share Links ---
WS TLS       : ${l_ws_tls}
WS Non-TLS   : ${l_ws_ntls}
gRPC TLS     : ${l_grpc}
XHTTP TLS    : ${l_xhttp_tls}
XHTTP NonTLS : ${l_xhttp_ntls}

--- Clash / Mihomo YAML ---
- name: VLESS-WS-${user}
  type: vless
  server: ${domain}
  port: 443
  uuid: ${secret}
  tls: true
  skip-cert-verify: true
  servername: ${domain}
  network: ws
  udp: true
  ws-opts:
    path: /vless
    headers:
      Host: ${domain}

- name: VLESS-gRPC-${user}
  type: vless
  server: ${domain}
  port: 443
  uuid: ${secret}
  tls: true
  skip-cert-verify: true
  servername: ${domain}
  network: grpc
  udp: true
  grpc-opts:
    grpc-service-name: vless-grpc

- name: VLESS-XHTTP-${user}
  type: vless
  server: ${domain}
  port: 443
  uuid: ${secret}
  tls: true
  skip-cert-verify: true
  servername: ${domain}
  network: xhttp
  xhttp-opts:
    path: /vless-xhttp
    mode: auto
EOF
            ;;
        vmess)
            local j_ws_tls j_ws_ntls j_grpc j_xhttp_tls j_xhttp_ntls
            j_ws_tls=$(jq -nc --arg ps "${user}" --arg add "${domain}" --arg id "${secret}" '{v:"2",ps:$ps,add:$add,port:"443",id:$id,aid:"0",net:"ws",path:"/vmess",type:"none",host:$add,tls:"tls",sni:$add}' | base64 -w 0)
            j_ws_ntls=$(jq -nc --arg ps "${user}" --arg add "${domain}" --arg id "${secret}" '{v:"2",ps:$ps,add:$add,port:"80",id:$id,aid:"0",net:"ws",path:"/vmess",type:"none",host:$add,tls:"none"}' | base64 -w 0)
            j_grpc=$(jq -nc --arg ps "${user}" --arg add "${domain}" --arg id "${secret}" '{v:"2",ps:$ps,add:$add,port:"443",id:$id,aid:"0",net:"grpc",path:"vmess-grpc",type:"gun",host:$add,tls:"tls",sni:$add}' | base64 -w 0)
            j_xhttp_tls=$(jq -nc --arg ps "${user}" --arg add "${domain}" --arg id "${secret}" '{v:"2",ps:$ps,add:$add,port:"443",id:$id,aid:"0",net:"xhttp",path:"/vmess-xhttp",type:"auto",host:$add,tls:"tls",sni:$add}' | base64 -w 0)
            j_xhttp_ntls=$(jq -nc --arg ps "${user}" --arg add "${domain}" --arg id "${secret}" '{v:"2",ps:$ps,add:$add,port:"80",id:$id,aid:"0",net:"xhttp",path:"/vmess-xhttp",type:"auto",host:$add,tls:"none"}' | base64 -w 0)
            cat >"$out_file" <<EOF
====================================================================
                  MultiPortV2 - VMess Account
====================================================================
Username     : ${user}
Domain       : ${domain}
UUID         : ${secret}
AlterID      : 0
Security     : auto
Quota        : ${quota_human}
Expires      : ${exp}
SlowDNS Host : ${ns}
SlowDNS Key  : ${pubkey}

--- Share Links ---
WS TLS       : vmess://${j_ws_tls}
WS Non-TLS   : vmess://${j_ws_ntls}
gRPC TLS     : vmess://${j_grpc}
XHTTP TLS    : vmess://${j_xhttp_tls}
XHTTP NonTLS : vmess://${j_xhttp_ntls}

--- Clash / Mihomo YAML ---
- name: VMess-WS-${user}
  type: vmess
  server: ${domain}
  port: 443
  uuid: ${secret}
  alterId: 0
  cipher: auto
  udp: true
  tls: true
  skip-cert-verify: true
  servername: ${domain}
  network: ws
  ws-opts:
    path: /vmess
    headers:
      Host: ${domain}

- name: VMess-gRPC-${user}
  type: vmess
  server: ${domain}
  port: 443
  uuid: ${secret}
  alterId: 0
  cipher: auto
  udp: true
  tls: true
  skip-cert-verify: true
  servername: ${domain}
  network: grpc
  grpc-opts:
    grpc-service-name: vmess-grpc
EOF
            ;;
        trojan)
            local l_ws="trojan://${secret}@${domain}:443?security=tls&sni=${domain}&type=ws&host=${domain}&path=%2Ftrojan-ws#${user}"
            local l_grpc="trojan://${secret}@${domain}:443?security=tls&sni=${domain}&type=grpc&serviceName=trojan-grpc&mode=gun#${user}"
            local l_xhttp="trojan://${secret}@${domain}:443?security=tls&sni=${domain}&type=xhttp&mode=auto&path=%2Ftrojan-xhttp#${user}"
            cat >"$out_file" <<EOF
====================================================================
                  MultiPortV2 - Trojan Account
====================================================================
Username     : ${user}
Domain       : ${domain}
Password     : ${secret}
Quota        : ${quota_human}
Expires      : ${exp}
SlowDNS Host : ${ns}
SlowDNS Key  : ${pubkey}

--- Share Links ---
WS TLS       : ${l_ws}
gRPC TLS     : ${l_grpc}
XHTTP TLS    : ${l_xhttp}

--- Clash / Mihomo YAML ---
- name: Trojan-WS-${user}
  type: trojan
  server: ${domain}
  port: 443
  password: ${secret}
  sni: ${domain}
  skip-cert-verify: true
  udp: true
  network: ws
  ws-opts:
    path: /trojan-ws
    headers:
      Host: ${domain}

- name: Trojan-gRPC-${user}
  type: trojan
  server: ${domain}
  port: 443
  password: ${secret}
  sni: ${domain}
  skip-cert-verify: true
  udp: true
  network: grpc
  grpc-opts:
    grpc-service-name: trojan-grpc
EOF
            ;;
        shadowsocks)
            local cipher="aes-128-gcm"
            local b64 l_ws l_grpc
            b64=$(printf '%s:%s' "$cipher" "$secret" | base64 -w 0)
            l_ws="ss://${b64}@${domain}:443?plugin=xray-plugin%3Bmux%3D0%3Bpath%3D%2Fss-ws%3Bhost%3D${domain}%3Btls#${user}"
            l_grpc="ss://${b64}@${domain}:443?plugin=xray-plugin%3Bmux%3D0%3BserviceName%3Dss-grpc%3Bhost%3D${domain}%3Btls#${user}"
            cat >"$out_file" <<EOF
====================================================================
                MultiPortV2 - Shadowsocks Account
====================================================================
Username     : ${user}
Domain       : ${domain}
Cipher       : ${cipher}
Password     : ${secret}
Quota        : ${quota_human}
Expires      : ${exp}
SlowDNS Host : ${ns}
SlowDNS Key  : ${pubkey}

--- Share Links ---
WS TLS       : ${l_ws}
gRPC TLS     : ${l_grpc}
EOF
            ;;
    esac
}

xray_create_client() {
    local proto="$1"
    local user="$2"
    local days="$3"
    local quota_gb="$4"

    local secret exp quota_bytes db
    secret=$(cat /proc/sys/kernel/random/uuid)
    exp=$(date -d "+${days} days" +"%Y-%m-%d")
    quota_gb=$(echo "${quota_gb:-0}" | tr -dc '0-9')
    quota_gb="${quota_gb:-0}"
    quota_bytes=$((quota_gb * 1024 * 1024 * 1024))

    mkdir -p "$MULTIV2_DB_DIR" "$MULTIV2_USAGE_DIR/${proto}"
    db=$(xray_db_file "$proto")
    touch "$db"

    xray_add_to_json "$proto" "$user" "$secret" || return 1
    sed -i "/^### ${user} /d" "$db"
    echo "### ${user} ${exp} ${secret} ${quota_bytes}" >>"$db"
    echo "0" >"${MULTIV2_USAGE_DIR}/${proto}/${user}"

    xray_write_client_file "$proto" "$user" "$exp" "$secret" "$quota_bytes"
    send_telegram "<b>MultiPortV2 ${proto^^} Created</b>%0AUser: <code>${user}</code>%0AExpires: <code>${exp}</code>%0AQuota: <code>${quota_gb} GB</code>"
}

xray_delete_client() {
    local proto="$1"
    local user="$2"
    local db
    db=$(xray_db_file "$proto")

    xray_remove_from_json "$proto" "$user" || return 1
    [[ -f "$db" ]] && sed -i "/^### ${user} /d" "$db"
    rm -f "${MULTIV2_USAGE_DIR}/${proto}/${user}" "/var/www/html/${proto}-${user}.txt"
}

xray_renew_client() {
    local proto="$1"
    local user="$2"
    local add_days="$3"
    local db line cur_exp secret quota_bytes cur_ts now_ts base_ts new_exp

    db=$(xray_db_file "$proto")
    line=$(grep -E "^### ${user} " "$db" 2>/dev/null | head -n1 || true)
    if [[ -z "$line" ]]; then
        return 1
    fi

    cur_exp=$(awk '{print $3}' <<<"$line")
    secret=$(awk '{print $4}' <<<"$line")
    quota_bytes=$(awk '{print $5}' <<<"$line")
    quota_bytes="${quota_bytes:-0}"

    cur_ts=$(date -d "$cur_exp" +%s 2>/dev/null || date +%s)
    now_ts=$(date +%s)
    if (( cur_ts > now_ts )); then
        base_ts="$cur_ts"
    else
        base_ts="$now_ts"
    fi
    new_exp=$(date -d "@$((base_ts + add_days * 86400))" +"%Y-%m-%d")

    sed -i "/^### ${user} /d" "$db"
    echo "### ${user} ${new_exp} ${secret} ${quota_bytes}" >>"$db"
    xray_write_client_file "$proto" "$user" "$new_exp" "$secret" "$quota_bytes"
    echo "$new_exp"
}
