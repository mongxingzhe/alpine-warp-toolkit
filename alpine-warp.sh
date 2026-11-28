#!/bin/sh
# alpine-warp-toolkit - Alpine Linux / OpenRC / sing-box userspace WireGuard + WARP + Hysteria2
# Public repository: https://github.com/mongxingzhe/alpine-warp-toolkit
set -eu

VERSION="0.1.0"
REPO="mongxingzhe/alpine-warp-toolkit"
BASE="/etc/sing-box"
WARP_DIR="$BASE/warp"
CONFIG="$BASE/config.json"
SERVICE="/etc/init.d/sing-box"
BIN="/usr/local/bin/sing-box"
WGCF="/usr/local/bin/wgcf"
BACKUP_DIR="/root"
HY2_PORT="${HY2_PORT:-23456}"
SOCKS_PORT="2080"
LOG="/var/log/sing-box.log"

say() { printf '%s\n' "$*"; }
die() { say "错误：$*" >&2; exit 1; }
need_root() { [ "$(id -u)" -eq 0 ] || die "请使用 root 用户运行。"; }
have() { command -v "$1" >/dev/null 2>&1; }
random_hex() { od -An -N "$1" -tx1 /dev/urandom | tr -d ' \n'; }

check_os() {
    [ -r /etc/alpine-release ] || die "此脚本仅支持 Alpine Linux。"
    [ "$(uname -m)" = "x86_64" ] || die "当前架构为 $(uname -m)，本版本只支持 x86_64。"
    [ -d /run/openrc ] || [ -x /sbin/openrc ] || die "未检测到 OpenRC。"
}

install_packages() {
    say "[1/6] 安装基础依赖..."
    apk add --no-cache ca-certificates curl jq openssl tar gzip
    update-ca-certificates >/dev/null 2>&1 || true
}

latest_singbox_url() {
    curl -fsSL https://api.github.com/repos/SagerNet/sing-box/releases/latest |
        jq -er '.assets[] | select(.name | test("linux-amd64\\.tar\\.gz$")) | .browser_download_url' |
        head -n 1
}

install_binaries() {
    say "[2/6] 下载 sing-box 和 wgcf..."
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT INT TERM
    url="$(latest_singbox_url)" || die "无法取得 sing-box 最新版本下载地址。"
    curl -fL --retry 3 "$url" -o "$tmp/sing-box.tar.gz"
    tar -xzf "$tmp/sing-box.tar.gz" -C "$tmp"
    sb="$(find "$tmp" -type f -name sing-box | head -n 1)"
    [ -n "$sb" ] || die "sing-box 压缩包内未找到可执行文件。"
    install -m 0755 "$sb" "$BIN"

    # wgcf 2.3.1 release; upstream publishes standalone Linux amd64 binary.
    curl -fL --retry 3 \
      https://github.com/ViRb3/wgcf/releases/download/v2.3.1/wgcf_2.3.1_linux_amd64 \
      -o "$tmp/wgcf"
    install -m 0755 "$tmp/wgcf" "$WGCF"
    "$BIN" version || true
    "$WGCF" --version || true
    rm -rf "$tmp"
    trap - EXIT INT TERM
}

profile_value() {
    # Read a key from a WireGuard INI section, tolerating whitespace and CRLF.
    section="$1"; key="$2"; file="$3"
    awk -v s="[$section]" -v k="$key" '
      BEGIN { insec=0 }
      /^\[/ { insec=($0==s); next }
      insec && $0 ~ "^[[:space:]]*" k "[[:space:]]*=" {
        sub(/^[^=]*=[[:space:]]*/, ""); gsub(/\r/, ""); print; exit
      }' "$file"
}

create_warp_profile() {
    mkdir -p "$WARP_DIR"
    chmod 700 "$BASE" "$WARP_DIR"
    cd "$WARP_DIR"
    if [ ! -s wgcf-account.toml ]; then
        say "正在注册免费的 Cloudflare WARP 账户（首次运行需要联网）..."
        # wgcf may ask to accept the upstream terms interactively.
        "$WGCF" register
    fi
    "$WGCF" generate --keepalive=25
    [ -s wgcf-profile.conf ] || die "wgcf 未生成 wgcf-profile.conf。"

    WG_PRIVATE="$(profile_value Interface PrivateKey wgcf-profile.conf)"
    WG_ADDRESS="$(profile_value Interface Address wgcf-profile.conf)"
    WG_PEER="$(profile_value Peer PublicKey wgcf-profile.conf)"
    WG_ENDPOINT="$(profile_value Peer Endpoint wgcf-profile.conf)"
    WG_RESERVED="$(profile_value Peer Reserved wgcf-profile.conf)"
    [ -n "$WG_PRIVATE" ] && [ -n "$WG_ADDRESS" ] && [ -n "$WG_PEER" ] && [ -n "$WG_ENDPOINT" ] ||
        die "无法解析 WARP 配置；请检查 wgcf-profile.conf 格式。"

    WG_IP4="$(printf '%s' "$WG_ADDRESS" | tr ',' '\n' | sed 's/[[:space:]]//g' | grep -m1 ':*' || true)"
    WG_IP4="$(printf '%s' "$WG_ADDRESS" | tr ',' '\n' | sed 's/[[:space:]]//g' | grep -E '^[0-9]+\.' | head -n1 || true)"
    WG_IP6="$(printf '%s' "$WG_ADDRESS" | tr ',' '\n' | sed 's/[[:space:]]//g' | grep -E '^[0-9a-fA-F:]+/' | head -n1 || true)"
    [ -n "$WG_IP4" ] || die "WARP 配置中缺少 IPv4 地址。"
    [ -n "$WG_IP6" ] || die "WARP 配置中缺少 IPv6 地址。"

    WG_HOST="${WG_ENDPOINT%:*}"
    WG_PORT="${WG_ENDPOINT##*:}"
    [ -n "$WG_HOST" ] && [ -n "$WG_PORT" ] || die "WARP Peer Endpoint 格式不正确。"
    [ -n "$WG_RESERVED" ] || WG_RESERVED="0,0,0"
    chmod 600 wgcf-account.toml wgcf-profile.conf
}

create_credentials() {
    if [ -s "$BASE/hy2.env" ]; then
        # shellcheck disable=SC1091
        . "$BASE/hy2.env"
    else
        HY2_PASSWORD="$(random_hex 24)"
        printf 'HY2_PASSWORD=%s\nHY2_PORT=%s\n' "$HY2_PASSWORD" "$HY2_PORT" > "$BASE/hy2.env"
    fi
    [ -n "${HY2_PASSWORD:-}" ] || die "HY2 密码为空。"
    chmod 600 "$BASE/hy2.env"
    if [ ! -s "$BASE/server.crt" ] || [ ! -s "$BASE/server.key" ]; then
        openssl req -x509 -newkey rsa:2048 -nodes -keyout "$BASE/server.key" \
          -out "$BASE/server.crt" -days 3650 -subj "/CN=alpine-warp-toolkit" >/dev/null 2>&1
        chmod 600 "$BASE/server.key"
        chmod 644 "$BASE/server.crt"
    fi
}

write_config() {
    # WARP reserved is normally three integers. Reject unexpected values rather than silently corrupt JSON.
    case "$WG_RESERVED" in
      '' ) WG_RESERVED="0,0,0" ;;
    esac
    printf '%s' "$WG_RESERVED" | grep -Eq '^[0-9]+,[0-9]+,[0-9]+$' || WG_RESERVED="0,0,0"
    RES_JSON="$(printf '%s' "$WG_RESERVED" | awk -F, '{printf "[%d,%d,%d]",$1,$2,$3}')"

    jq -n \
      --arg priv "$WG_PRIVATE" \
      --arg ip4 "$WG_IP4" \
      --arg ip6 "$WG_IP6" \
      --arg peer "$WG_PEER" \
      --arg host "$WG_HOST" \
      --argjson port "$WG_PORT" \
      --argjson reserved "$RES_JSON" \
      --arg password "$HY2_PASSWORD" \
      --argjson hy2port "$HY2_PORT" \
      --arg cert "$BASE/server.crt" \
      --arg key "$BASE/server.key" \
      --argjson socksport "$SOCKS_PORT" '
      {
        log: { level: "warn", timestamp: true },
        endpoints: [{
          type: "wireguard",
          tag: "warp-ep",
          system: false,
          mtu: 1280,
          address: [$ip4, $ip6],
          private_key: $priv,
          peers: [{
            address: $host,
            port: $port,
            public_key: $peer,
            allowed_ips: ["0.0.0.0/0", "::/0"],
            persistent_keepalive_interval: 25,
            reserved: $reserved
          }],
          workers: 1
        }],
        inbounds: [
          {
            type: "hysteria2",
            tag: "hy2-in",
            listen: "::",
            listen_port: $hy2port,
            users: [{ name: "phone", password: $password }],
            tls: { enabled: true, certificate_path: $cert, key_path: $key }
          },
          {
            type: "socks",
            tag: "local-socks",
            listen: "127.0.0.1",
            listen_port: $socksport
          }
        ],
        route: {
          auto_detect_interface: true,
          final: "warp-ep"
        }
      }' > "$CONFIG"
    chmod 600 "$CONFIG"
    "$BIN" check -c "$CONFIG" || die "sing-box 配置检查失败；服务未启动。"
}

write_openrc_service() {
    cat > "$SERVICE" <<'EOF'
#!/sbin/openrc-run
name="sing-box WARP + Hysteria2"
description="sing-box userspace WireGuard WARP and Hysteria2"
command="/usr/local/bin/sing-box"
command_args="run -c /etc/sing-box/config.json"
command_background="yes"
pidfile="/run/sing-box.pid"
output_log="/var/log/sing-box.log"
error_log="/var/log/sing-box.log"

depend() {
    need net
    after firewall
}
EOF
    chmod 755 "$SERVICE"
    rc-update add sing-box default >/dev/null 2>&1 || true
}

show_connection() {
    addr="$(curl -6fsS --max-time 5 https://api64.ipify.org 2>/dev/null || true)"
    [ -n "$addr" ] || addr="$(curl -4fsS --max-time 5 https://api.ipify.org 2>/dev/null || true)"
    say ""
    say "安装完成。"
    say "Hysteria2 UDP 端口：$HY2_PORT"
    say "认证密码：$HY2_PASSWORD"
    if [ -n "$addr" ]; then
        case "$addr" in *:*) host="[$addr]" ;; *) host="$addr" ;; esac
        say "客户端地址：hysteria2://$HY2_PASSWORD@$host:$HY2_PORT/?insecure=1"
    else
        say "未能自动识别公网地址，请使用 VPS 公网 IPv4/IPv6 替换服务器地址。"
    fi
    say "注意：NAT VPS 还需在商家面板映射 UDP $HY2_PORT；映射端口不同时请同步修改服务配置。"
    say "本机 SOCKS5 测试入口：127.0.0.1:$SOCKS_PORT（仅本机监听）"
    say "备份命令：sh alpine-warp.sh backup"
}

do_install() {
    need_root
    check_os
    if [ -s "$CONFIG" ]; then
        say "检测到已有配置，为避免覆盖 WARP 身份或 HY2 密码，本次不重新生成配置。"
        rc-service sing-box restart || rc-service sing-box start || true
        rc-update add sing-box default >/dev/null 2>&1 || true
        do_diagnose
        return
    fi
    install_packages
    install_binaries
    mkdir -p "$BASE" "$WARP_DIR"
    chmod 700 "$BASE" "$WARP_DIR"
    create_warp_profile
    create_credentials
    write_config
    write_openrc_service
    rc-service sing-box restart || rc-service sing-box start
    sleep 2
    rc-service sing-box status || true
    show_connection
}

do_backup() {
    need_root
    [ -d "$BASE" ] || die "未找到 $BASE，当前没有可备份的配置。"
    stamp="$(date -u +%Y%m%d-%H%M%S)"
    out="$BACKUP_DIR/alpine-warp-backup-$stamp.tar.gz"
    tmp="$(mktemp -d)"
    mkdir -p "$tmp/etc"
    cp -a "$BASE" "$tmp/etc/"
    [ ! -f "$SERVICE" ] || { mkdir -p "$tmp/etc/init.d"; cp -a "$SERVICE" "$tmp/etc/init.d/sing-box"; }
    tar -czf "$out" -C "$tmp" .
    rm -rf "$tmp"
    chmod 600 "$out"
    say "备份完成：$out"
    say "此文件包含 WARP 私钥、账户资料和 HY2 密码，切勿上传到公开 GitHub。"
}

do_restore() {
    need_root
    archive="${2:-}"
    if [ -z "$archive" ]; then
        archive="$(ls -1t "$BACKUP_DIR"/alpine-warp-backup-*.tar.gz 2>/dev/null | head -n1 || true)"
    fi
    [ -n "$archive" ] && [ -s "$archive" ] || die "找不到备份文件。请先把备份上传到 /root，再执行 restore /root/备份文件.tar.gz"
    tar -tzf "$archive" >/dev/null || die "备份文件损坏或不是有效 tar.gz。"
    if [ -d "$BASE" ]; then
        say "恢复前先备份当前配置..."
        do_backup
    fi
    rc-service sing-box stop >/dev/null 2>&1 || true
    mkdir -p /
    tar -xzf "$archive" -C /
    chmod 700 "$BASE" "$WARP_DIR" 2>/dev/null || true
    chmod 600 "$BASE/config.json" "$BASE/hy2.env" "$WARP_DIR/wgcf-account.toml" "$WARP_DIR/wgcf-profile.conf" 2>/dev/null || true
    if [ -x "$BIN" ] && [ -s "$CONFIG" ]; then
        "$BIN" check -c "$CONFIG" || die "恢复后的配置检查失败。"
    else
        die "备份已解压，但未找到 sing-box 程序或配置。请先执行 install 安装程序，再执行 restore。"
    fi
    [ -x "$SERVICE" ] || write_openrc_service
    rc-update add sing-box default >/dev/null 2>&1 || true
    rc-service sing-box restart
    say "恢复完成。请检查 NAT UDP 端口映射是否与备份中的端口一致。"
    do_diagnose
}

do_diagnose() {
    say "========== Alpine WARP Toolkit 诊断 =========="
    [ -r /etc/alpine-release ] && say "Alpine: $(cat /etc/alpine-release)" || say "Alpine: 未检测到"
    say "架构: $(uname -m)"
    say "内存: $(awk '/MemTotal/ {print $2 " kB"}' /proc/meminfo 2>/dev/null || echo unknown)"
    say "Swap: $(awk '/SwapTotal/ {print $2 " kB"}' /proc/meminfo 2>/dev/null || echo unknown)"
    if [ -x "$BIN" ]; then "$BIN" version 2>&1 | head -n1; else say "sing-box: 未安装"; fi
    if [ -x "$SERVICE" ]; then rc-service sing-box status 2>&1 || true; else say "OpenRC 服务: 未安装"; fi
    if [ -s "$CONFIG" ]; then "$BIN" check -c "$CONFIG" 2>&1 || true; else say "配置文件: 缺失"; fi
    if have ss; then ss -lun 2>/dev/null | grep -E "(:$HY2_PORT|:$SOCKS_PORT)" || true; fi
    say "--- 网络出口（本机，不代表 WARP 出口） ---"
    curl -4fsS --max-time 8 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep -E '^(ip|loc|warp)=' || say "IPv4 trace 失败"
    curl -6fsS --max-time 8 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep -E '^(ip|loc|warp)=' || say "IPv6 trace 失败"
    if have curl && [ -x "$BIN" ] && [ -s "$CONFIG" ]; then
        say "--- 经本机 SOCKS5（WARP 路由）的出口 ---"
        curl --socks5-hostname 127.0.0.1:"$SOCKS_PORT" -fsS --max-time 15 \
          https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null |
          grep -E '^(ip|loc|warp)=' || say "WARP SOCKS 测试失败：检查服务、WARP 注册及 VPS UDP 出站。"
    fi
    say "--- 最近日志 ---"
    [ ! -s "$LOG" ] || tail -n 30 "$LOG"
    say "=============================================="
}

usage() {
    cat <<EOF
Alpine WARP Toolkit $VERSION
用法：
  sh alpine-warp.sh install
  sh alpine-warp.sh backup
  sh alpine-warp.sh restore [备份文件.tar.gz]
  sh alpine-warp.sh diagnose
EOF
}

cmd="${1:-}"
case "$cmd" in
  install) do_install ;;
  backup) do_backup ;;
  restore) do_restore "$@" ;;
  diagnose) do_diagnose ;;
  -h|--help|help|"") usage ;;
  *) usage; die "未知命令：$cmd" ;;
esac
