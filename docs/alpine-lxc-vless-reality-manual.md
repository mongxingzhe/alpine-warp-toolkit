# Alpine LXC NAT VPS：sing-box VLESS + Reality + Vision 手动安装

本文记录在 **Alpine Linux 3.21 x86_64 / LXC（musl）** NAT VPS 上，手动安装 sing-box 1.14.9，并配置 VLESS + TCP + Reality + Vision 的实测步骤。

> 本指南只安装 sing-box 和一个 VLESS Reality 入站，不安装 WARP、Hysteria2 或面板。示例内部监听端口为 `23456/TCP`。请按自己的 NAT 服务商面板设置公网端口映射。

## 1. 安装依赖

以 root 登录 VPS：

```sh
apk add --no-cache curl ca-certificates openssl
```

## 2. 下载适用于 Alpine/musl 的独立二进制包

某些 Alpine 3.21 环境自带的 apk-tools 2.14.13 无法读取 sing-box 发布的新版 APK（ADB 格式），可能出现 `IO ERROR`。这种情况下不要反复安装那个 APK，改用 musl 独立压缩包。

```sh
cd /tmp
curl -fL --retry 3 \
  -o sing-box.tar.gz \
  https://github.com/SagerNet/sing-box/releases/download/v1.14.9/sing-box-1.14.9-linux-amd64-musl.tar.gz

gzip -t sing-box.tar.gz
tar -xzf sing-box.tar.gz
```

确认解压文件存在：

```sh
ls -lh /tmp/sing-box-1.14.9-linux-amd64-musl/sing-box
```

安装到系统命令目录并验证版本：

```sh
install -m 755 \
  /tmp/sing-box-1.14.9-linux-amd64-musl/sing-box \
  /usr/local/bin/sing-box

/usr/local/bin/sing-box version
```

预期显示 `sing-box version 1.14.9`，并包含 `with_musl` 编译标签。

## 3. 创建配置目录和 OpenRC 服务

确认系统有 OpenRC：

```sh
command -v openrc-run
command -v rc-service
command -v rc-update
```

创建目录：

```sh
mkdir -p /etc/sing-box /var/lib/sing-box
```

创建服务脚本：

```sh
cat > /etc/init.d/sing-box <<'EOF'
#!/sbin/openrc-run

name="sing-box"
description="sing-box service"

command="/usr/local/bin/sing-box"
command_args="run -D /var/lib/sing-box -C /etc/sing-box"
command_background=true
pidfile="/run/${RC_SVCNAME}.pid"

output_log="/var/log/sing-box.log"
error_log="/var/log/sing-box.err"

depend() {
    need net
    after firewall
}

start_pre() {
    /usr/local/bin/sing-box check -D /var/lib/sing-box -C /etc/sing-box
}
EOF

chmod +x /etc/init.d/sing-box
```

## 4. 生成节点参数并写入配置

以下脚本会在 VPS 本机生成 UUID、Reality 密钥对和 Short ID。**PrivateKey 只写入服务器配置文件，不打印出来。** 请保存终端最后显示的 PublicKey，它要填入客户端。

```sh
UUID="$(cat /proc/sys/kernel/random/uuid)"
SHORT_ID="$(openssl rand -hex 8)"
PORT="23456"
SNI="deb.debian.org"

KEYPAIR="$(/usr/local/bin/sing-box generate reality-keypair)"
PRIVATE_KEY="$(printf '%s\n' "$KEYPAIR" | awk '/PrivateKey:/ {print $2}')"
PUBLIC_KEY="$(printf '%s\n' "$KEYPAIR" | awk '/PublicKey:/ {print $2}')"

cat > /etc/sing-box/config.json <<EOF
{
  "log": {
    "level": "info",
    "timestamp": true
  },
  "inbounds": [
    {
      "type": "vless",
      "tag": "vless-reality-in",
      "listen": "0.0.0.0",
      "listen_port": ${PORT},
      "users": [
        {
          "uuid": "${UUID}",
          "flow": "xtls-rprx-vision"
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": "${SNI}",
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "${SNI}",
            "server_port": 443
          },
          "private_key": "${PRIVATE_KEY}",
          "short_id": [
            "${SHORT_ID}"
          ]
        }
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF

chmod 600 /etc/sing-box/config.json

/usr/local/bin/sing-box check -D /var/lib/sing-box -C /etc/sing-box

echo "UUID: $UUID"
echo "PublicKey: $PUBLIC_KEY"
echo "ShortID: $SHORT_ID"
echo "Internal port: $PORT/TCP"
echo "SNI: $SNI"
```

如果服务商不允许使用 `deb.debian.org`，请将 `SNI` 改成服务商允许且可从 VPS 访问的域名，并在客户端使用相同 SNI。

## 5. 启动并设置开机自启

只有配置检查无报错后再执行：

```sh
rc-update add sing-box default
rc-service sing-box start
rc-service sing-box status
```

检查监听：

```sh
ss -lntp | grep 23456
```

应看到 sing-box 监听 `0.0.0.0:23456`。

## 6. 设置 NAT 端口映射

在 NAT 服务商面板创建 **公网 TCP 端口 → VPS 内部 TCP 23456** 的映射。

例如本次实测使用公网 TCP `38889` 映射到内部 TCP `23456`。客户端必须填写公网入口 IP 和公网端口，而不是内部端口。

## 7. NekoBox 客户端链接格式

将以下占位符替换成实际值：

```text
vless://<UUID>@<PUBLIC_IP>:<PUBLIC_PORT>?encryption=none&flow=xtls-rprx-vision&security=reality&sni=<SNI>&fp=firefox&pbk=<PUBLIC_KEY>&sid=<SHORT_ID>&type=tcp#Alpine-VLESS-Reality
```

字段说明：

- `UUID`：第 4 步输出的 UUID
- `PUBLIC_IP`：NAT 服务商提供的公网入口 IPv4
- `PUBLIC_PORT`：NAT 面板的公网 TCP 端口
- `SNI`：服务端配置中的 SNI
- `PUBLIC_KEY`：Reality 公钥（不是 PrivateKey）
- `SHORT_ID`：第 4 步输出的 Short ID

## 8. 常用管理命令

```sh
# 查看状态
rc-service sing-box status

# 重启
rc-service sing-box restart

# 停止
rc-service sing-box stop

# 查看监听端口
ss -lntp | grep 23456

# 查看配置是否有效
/usr/local/bin/sing-box check -D /var/lib/sing-box -C /etc/sing-box

# 查看日志（如果文件存在）
tail -n 50 /var/log/sing-box.log
tail -n 50 /var/log/sing-box.err
```

## 安全提醒

- 不要把 `/etc/sing-box/config.json`、Reality PrivateKey、UUID 或完整节点链接提交到公开仓库。
- 本文只包含通用安装步骤和占位符，不包含任何真实 VPS IP、端口映射凭据或节点密钥。
- 更换密钥后，客户端也必须同步更新 PublicKey、UUID 或 Short ID。
- 端口映射必须与服务端监听端口、TCP 协议相匹配。

## 实测环境

- Alpine Linux 3.21 x86_64
- LXC 容器
- sing-box 1.14.9，Linux amd64 musl
- VLESS + TCP + Reality + Vision
- OpenRC 开机启动
