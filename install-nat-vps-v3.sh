#!/bin/sh
# Alpine x86_64 NAT VPS: WARP + sing-box
# VLESS Reality -> WARP; Hysteria2 -> direct
# V3: HY2 Salamander is configured on both server and client link.
# Run as root: sh /root/install-nat-vps-v3.sh
set -eu

WARP_URL="https://raw.githubusercontent.com/zhangweixy666/warp-/main/install-warp-alpine.sh"
WORKDIR="/root/nat-vps-install"
BACKUP="/root/nat-vps-backups"
INFO="/etc/sing-box/nat-node-info"
CONFIG="/etc/sing-box/config.json"
INSTALLER="$WORKDIR/install-warp-alpine.sh"

PUBLIC_IP="${PUBLIC_IP:-}"
VLESS_PORT="${VLESS_PORT:-18446}"
HY2_PORT="${HY2_PORT:-18445}"
REALITY_SNI="${REALITY_SNI:-www.apple.com}"
HY2_SNI="${HY2_SNI:-www.microsoft.com}"

say() { printf '\n[NAT VPS] %s\n' "$*"; }
die() { echo "[错误] $*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "请使用 root 用户。"
[ -f /etc/alpine-release ] || die "仅支持 Alpine Linux。"
[ "$(uname -m)" = x86_64 ] || die "仅支持 x86_64。"

case "$VLESS_PORT:$HY2_PORT" in
  *[!0-9:]* ) die "端口必须是数字。" ;;
esac
[ "$VLESS_PORT" -ge 1 ] && [ "$VLESS_PORT" -le 65535 ] || die "VLESS 端口无效。"
[ "$HY2_PORT" -ge 1 ] && [ "$HY2_PORT" -le 65535 ] || die "HY2 端口无效。"
[ "$VLESS_PORT" != "$HY2_PORT" ] || die "两个端口不能相同。"

case "$REALITY_SNI$HY2_SNI" in
  *[!A-Za-z0-9.-]* ) die "SNI 格式不正确。" ;;
esac

mkdir -p "$WORKDIR" "$BACKUP" /etc/sing-box

say "安装基础工具..."
apk add --no-cache curl ca-certificates openssl jq >/dev/null

if [ -z "$PUBLIC_IP" ]; then
  printf "请输入 NAT 服务商分配的公网 IPv4 地址: "
  read -r PUBLIC_IP
fi

[ -n "$PUBLIC_IP" ] || die "公网 IP 不能为空。"
printf '%s\n' "$PUBLIC_IP" | awk -F. '
NF==4 {
  for(i=1;i<=4;i++)
    if($i !~ /^[0-9]+$/ || $i>255 || length($i)>3) exit 1
  next
}
{exit 1}
' || die "公网 IP 格式错误。"

REQUESTED_IP="$PUBLIC_IP"
REQUESTED_VLESS="$VLESS_PORT"
REQUESTED_HY2="$HY2_PORT"
REQUESTED_RSNI="$REALITY_SNI"
REQUESTED_HSNI="$HY2_SNI"

# 保留重复安装时的节点密钥，避免客户端链接无故失效
if [ -f "$INFO" ]; then
  say "发现已有节点信息，保留原认证参数。"
  . "$INFO"
  PUBLIC_IP="$REQUESTED_IP"
  VLESS_PORT="$REQUESTED_VLESS"
  HY2_PORT="$REQUESTED_HY2"
  REALITY_SNI="$REQUESTED_RSNI"
  HY2_SNI="$REQUESTED_HSNI"
else
  UUID="$(cat /proc/sys/kernel/random/uuid)"
  REALITY_PRIVATE_KEY=""
  REALITY_PUBLIC_KEY=""
  SHORT_ID="$(openssl rand -hex 8)"
  HY2_PASSWORD="$(openssl rand -hex 24)"
fi

if [ -f "$CONFIG" ]; then
  TS="$(date +%Y%m%d-%H%M%S)"
  cp -a "$CONFIG" "$BACKUP/config-$TS.json"
  [ ! -f "$INFO" ] || cp -a "$INFO" "$BACKUP/node-info-$TS"
  say "旧配置已备份到 $BACKUP。"
fi

say "下载 WARP 安装脚本..."
curl -fL --connect-timeout 10 --max-time 180 "$WARP_URL" -o "$INSTALLER" \
  || die "WARP 脚本下载失败。"
chmod 700 "$INSTALLER"

# 上游 warp 分支缺少 singbox-install 初始化调用，自动补上
if ! awk '
  /^# ---------- 主流程 ----------$/ { main=1 }
  main && /^    warp\)$/ { w=1 }
  w && /^        setup_singbox_commands$/ { found=1 }
  w && /^    quic\)$/ { w=0 }
  END { exit !found }
' "$INSTALLER"; then
  awk '
    /^# ---------- 主流程 ----------$/ { main=1 }
    main && /^    warp\)$/ { w=1 }
    w && /^        setup_warp_commands$/ {
      print
      print "        setup_singbox_commands"
      added=1
      next
    }
    w && /^    quic\)$/ { w=0 }
    { print }
    END { if (!added) exit 2 }
  ' "$INSTALLER" > "$INSTALLER.tmp" \
    || die "无法修补 WARP 安装脚本。上游脚本结构可能已变化，已停止安装。"
  mv "$INSTALLER.tmp" "$INSTALLER"
  chmod 700 "$INSTALLER"
fi

say "安装 WARP..."
sh "$INSTALLER" warp

command -v singbox-install >/dev/null 2>&1 \
  || die "没有找到 singbox-install。"

say "安装 sing-box..."
singbox-install

command -v sing-box >/dev/null 2>&1 \
  || die "sing-box 安装失败。"

# 生成匹配的一对 Reality 密钥
if [ -z "${REALITY_PRIVATE_KEY:-}" ] || [ -z "${REALITY_PUBLIC_KEY:-}" ]; then
  KEYPAIR="$(sing-box generate reality-keypair)"
  REALITY_PRIVATE_KEY="$(printf '%s\n' "$KEYPAIR" | awk '/PrivateKey:/ {print $2; exit}')"
  REALITY_PUBLIC_KEY="$(printf '%s\n' "$KEYPAIR" | awk '/PublicKey:/ {print $2; exit}')"
fi

[ -n "$UUID" ] || UUID="$(cat /proc/sys/kernel/random/uuid)"
[ -n "$REALITY_PRIVATE_KEY" ] || die "Reality 私钥生成失败。"
[ -n "$REALITY_PUBLIC_KEY" ] || die "Reality 公钥生成失败。"
[ -n "$SHORT_ID" ] || SHORT_ID="$(openssl rand -hex 8)"
[ -n "$HY2_PASSWORD" ] || HY2_PASSWORD="$(openssl rand -hex 24)"

mkdir -p /etc/sing-box/certs

if [ ! -s /etc/sing-box/certs/hy2.crt ] || [ ! -s /etc/sing-box/certs/hy2.key ]; then
  say "生成 HY2 自签证书..."
  openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout /etc/sing-box/certs/hy2.key \
    -out /etc/sing-box/certs/hy2.crt \
    -subj "/CN=$HY2_SNI" >/dev/null 2>&1
fi
chmod 600 /etc/sing-box/certs/hy2.key

cat > "$INFO" <<INFO_EOF
UUID='$UUID'
REALITY_PRIVATE_KEY='$REALITY_PRIVATE_KEY'
REALITY_PUBLIC_KEY='$REALITY_PUBLIC_KEY'
SHORT_ID='$SHORT_ID'
HY2_PASSWORD='$HY2_PASSWORD'
PUBLIC_IP='$PUBLIC_IP'
VLESS_PORT='$VLESS_PORT'
HY2_PORT='$HY2_PORT'
REALITY_SNI='$REALITY_SNI'
HY2_SNI='$HY2_SNI'
INFO_EOF
chmod 600 "$INFO"

say "生成 sing-box 配置（HY2 已启用 Salamander）..."

jq -n \
  --arg uuid "$UUID" \
  --arg rsni "$REALITY_SNI" \
  --arg rkey "$REALITY_PRIVATE_KEY" \
  --arg sid "$SHORT_ID" \
  --arg hpass "$HY2_PASSWORD" \
  --argjson vp "$VLESS_PORT" \
  --argjson hp "$HY2_PORT" \
  '{
    log: {level:"warn",timestamp:true},
    inbounds: [
      {
        type:"vless",
        tag:"reality-in",
        listen:"0.0.0.0",
        listen_port:$vp,
        users:[{uuid:$uuid,flow:"xtls-rprx-vision"}],
        tls:{
          enabled:true,
          server_name:$rsni,
          reality:{
            enabled:true,
            handshake:{server:$rsni,server_port:443},
            private_key:$rkey,
            short_id:[$sid]
          }
        }
      },
      {
        type:"hysteria2",
        tag:"hy2-in",
        listen:"0.0.0.0",
        listen_port:$hp,
        users:[{password:$hpass}],
        obfs:{
          type:"salamander",
          password:$hpass
        },
        tls:{
          enabled:true,
          alpn:["h3"],
          certificate_path:"/etc/sing-box/certs/hy2.crt",
          key_path:"/etc/sing-box/certs/hy2.key"
        }
      }
    ],
    outbounds:[
      {type:"direct",tag:"direct"},
      {type:"socks",tag:"warp",server:"127.0.0.1",server_port:1080}
    ],
    route:{
      rules:[
        {inbound:["reality-in"],action:"route",outbound:"warp"}
      ],
      final:"direct"
    }
  }' > "$CONFIG.tmp"

sing-box check -c "$CONFIG.tmp" \
  || { rm -f "$CONFIG.tmp"; die "配置检查失败，旧配置未覆盖。"; }

chmod 600 "$CONFIG.tmp"
mv "$CONFIG.tmp" "$CONFIG"

say "测试 WARP SOCKS5..."
WARP_IP=""
N=0
while [ "$N" -lt 6 ]; do
  WARP_IP="$(curl -4 -fsS --socks5-hostname 127.0.0.1:1080 \
    --connect-timeout 5 --max-time 12 https://api.ipify.org 2>/dev/null || true)"
  [ -n "$WARP_IP" ] && break
  N=$((N+1))
  sleep 3
done
[ -n "$WARP_IP" ] || die "WARP SOCKS5 不可用，请检查 warpctl status。"

NATIVE_IP="$(curl -4 -fsS --connect-timeout 5 --max-time 12 https://api.ipify.org 2>/dev/null || true)"

[ -x /etc/init.d/sing-box ] || die "找不到 sing-box OpenRC 服务。"
rc-update add sing-box default >/dev/null 2>&1 || true

say "启动 sing-box..."
rc-service sing-box restart 2>/dev/null || rc-service sing-box start
sleep 2
rc-service sing-box status >/dev/null 2>&1 \
  || die "sing-box 启动失败，请检查日志。"

# 管理菜单
cat > /usr/local/bin/nat <<'MENU_EOF'
#!/bin/sh
INFO=/etc/sing-box/nat-node-info
CONFIG=/etc/sing-box/config.json
[ -r "$INFO" ] || { echo "找不到节点信息文件。"; exit 1; }
. "$INFO"

check_vless() {
  echo
  echo "===== VLESS Reality 服务端检测 ====="

  if sing-box check -c "$CONFIG" >/dev/null 2>&1; then
    echo "[通过] sing-box 配置检查"
  else
    echo "[失败] sing-box 配置检查"
  fi

  if rc-service sing-box status >/dev/null 2>&1; then
    echo "[通过] sing-box 服务正在运行"
  else
    echo "[失败] sing-box 服务未正常运行"
  fi

  if netstat -lnt 2>/dev/null | grep -E "[.:]${VLESS_PORT}[[:space:]]" >/dev/null 2>&1; then
    echo "[通过] TCP ${VLESS_PORT} 正在监听"
  else
    echo "[失败] TCP ${VLESS_PORT} 未监听"
  fi

  WARP_TEST="$(curl -4 -fsS --socks5-hostname 127.0.0.1:1080 \
    --connect-timeout 5 --max-time 12 https://api.ipify.org 2>/dev/null || true)"
  if [ -n "$WARP_TEST" ]; then
    echo "[通过] WARP SOCKS5 可用，出口 IP: $WARP_TEST"
  else
    echo "[失败] WARP SOCKS5 不可用；VLESS 虽可能监听，但无法确认其 WARP 出口"
  fi

  echo
  echo "说明：以上是 VPS 本机检测，不能代替外部 TCP 端口映射和 NekoBox 实际连接测试。"
  echo "请在 Windows PowerShell 另行执行："
  echo "Test-NetConnection ${PUBLIC_IP} -Port ${VLESS_PORT}"
  echo "TcpTestSucceeded 应为 True；随后用 NekoBox 连接 VLESS 节点验证实际访问。"
  echo
}

while :; do
  echo
  echo "========== NAT VPS V3 管理菜单 =========="
  echo "1) 查看服务状态"
  echo "2) 测试 WARP 出口"
  echo "3) 重启 sing-box"
  echo "4) 查看端口监听"
  echo "5) 查看 NekoBox 节点链接"
  echo "6) 检测 VLESS Reality"
  echo "0) 退出"
  printf "请选择: "
  read -r choice

  case "$choice" in
    1)
      rc-service sing-box status 2>&1 || true
      warpctl status 2>&1 || true
      ;;
    2)
      curl -4 -fsS --socks5-hostname 127.0.0.1:1080 \
        --max-time 15 https://api.ipify.org || true
      echo
      ;;
    3)
      rc-service sing-box restart
      ;;
    4)
      netstat -lnutp 2>/dev/null | grep -E ":(${VLESS_PORT}|${HY2_PORT}|1080)[[:space:]]" || true
      ;;
    5)
      echo
      echo "VLESS Reality（WARP 出口）:"
      echo "vless://${UUID}@${PUBLIC_IP}:${VLESS_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${REALITY_SNI}&fp=chrome&pbk=${REALITY_PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp#VLESS-Reality-WARP"
      echo
      echo "Hysteria2（VPS 直连出口，Salamander 混淆）:"
      echo "hysteria2://${HY2_PASSWORD}@${PUBLIC_IP}:${HY2_PORT}/?obfs=salamander&obfs-password=${HY2_PASSWORD}&sni=${HY2_SNI}&insecure=1#Hysteria2-Direct"
      echo
      echo "请勿公开分享包含密码的节点链接。"
      ;;
    6)
      check_vless
      ;;
    0|q|Q) exit 0 ;;
    *) echo "无效选项。" ;;
  esac
done
MENU_EOF
chmod 700 /usr/local/bin/nat

say "安装完成！"
echo
echo "WARP 出口: $WARP_IP"
echo "VPS 原生出口: ${NATIVE_IP:-检测失败}"
echo "VLESS TCP: $VLESS_PORT -> WARP"
echo "HY2 UDP: $HY2_PORT -> VPS 直连（Salamander）"
echo "管理命令: nat"
echo "节点链接: nat -> 5"
echo "VLESS 检测: nat -> 6"
echo
echo "请在 NAT 服务商面板配置："
echo "公网 TCP $VLESS_PORT -> VPS TCP $VLESS_PORT"
echo "公网 UDP $HY2_PORT -> VPS UDP $HY2_PORT"
echo
echo "HY2 使用自签证书，NekoBox 必须允许不安全证书（insecure=1）。"
echo "VLESS 需从外部测试 TCP 端口，并用 NekoBox 实际连接验证。"