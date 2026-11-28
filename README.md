# Alpine WARP Toolkit

面向 Alpine Linux x86_64 / OpenRC / 低内存 NAT VPS 的 WARP + Hysteria2 部署脚本。

- GitHub: https://github.com/mongxingzhe/alpine-warp-toolkit
- 默认目标：128 MB RAM（建议有 swap；实际可用性取决于 VPS 环境）
- WARP：wgcf 注册的免费 Cloudflare WARP WireGuard 配置
- 核心：sing-box WireGuard endpoint（userspace，不依赖 `/dev/net/tun`）
- 入站：Hysteria2 / UDP 23456
- 本机诊断 SOCKS：127.0.0.1:2080
- 服务管理：OpenRC

> 重要：脚本尚未在所有 NAT VPS 商家环境中实机验证。商家必须允许 UDP 出站访问 Cloudflare WARP，并且为 Hysteria2 提供可用的 UDP 入站映射。WARP 出口地理位置和 IP 信誉由 Cloudflare 网络决定，不能保证每个节点都能得到美国出口或解决所有平台的 IP 判定问题。

## 命令

```sh
sh alpine-warp.sh install
sh alpine-warp.sh backup
sh alpine-warp.sh restore
sh alpine-warp.sh diagnose
```

也支持指定恢复文件：

```sh
sh alpine-warp.sh restore /root/alpine-warp-backup-YYYYMMDD-HHMMSS.tar.gz
```

## 手机 SSH 快速部署

在 GitHub 创建 **Public** 仓库 `alpine-warp-toolkit`，上传 `alpine-warp.sh`。随后在 VPS 的 SSH 终端执行：

```sh
wget -O alpine-warp.sh https://raw.githubusercontent.com/mongxingzhe/alpine-warp-toolkit/main/alpine-warp.sh
chmod 700 alpine-warp.sh
sh alpine-warp.sh install
```

检查：

```sh
sh alpine-warp.sh diagnose
```

以后更新脚本：

```sh
wget -O alpine-warp.sh https://raw.githubusercontent.com/mongxingzhe/alpine-warp-toolkit/main/alpine-warp.sh
sh alpine-warp.sh diagnose
```

更新脚本不会自动覆盖已有的 WARP 身份或 HY2 配置。

## NAT VPS 特别说明

1. 安装默认监听 UDP `23456`。
2. 在 VPS 商家控制面板建立 UDP 端口映射。
3. 如果商家分配的外部 UDP 端口与 8443 不同，需要将 sing-box 配置中的 `listen_port` 和输出连接链接的端口同步调整。
4. IPv6-only / NAT IPv4 环境应优先使用商家明确分配的公网 IPv6 或映射 IPv4 地址连接。
5. 端口映射不等于 UDP 出站可用；WARP 还需要 VPS 能访问 Cloudflare WireGuard 服务。

## 备份与迁移

执行：

```sh
sh alpine-warp.sh backup
```

备份默认保存到 `/root/alpine-warp-backup-时间.tar.gz`。将备份文件安全下载到手机或其他可信存储，再上传到新 VPS 的 `/root/`。

新 VPS 先下载脚本并执行一次 `install`（安装 sing-box / wgcf 和 OpenRC 服务），然后上传备份并执行：

```sh
sh alpine-warp.sh restore /root/alpine-warp-backup-时间.tar.gz
```

备份包括 WARP 账户与 WireGuard 身份、sing-box 配置、HY2 密码和 TLS 证书。跨 VPS 恢复会复用同一份 WARP 身份；不要在多个 VPS 同时运行同一份身份，避免账户/设备冲突。迁移完成后应关闭旧 VPS。

**安全警告：** 备份文件包含私钥、账户资料、HY2 密码和 TLS 私钥。不要把备份上传到这个 Public GitHub 仓库、公开网盘或聊天群。备份文件权限设置为仅 root 可读。

## 资源与兼容性

- 仅支持 Alpine Linux + OpenRC + x86_64。
- 不使用 systemd。
- 不要求 `/dev/net/tun`。
- 建议 128–512 MB swap；swap 不能替代 RAM，且速度较慢。
- sing-box 运行时限制为一个 WireGuard worker；实际内存占用与并发量、版本和系统环境有关。
- 128 MB RAM 属于非常紧张的环境，若系统 OOM 或安装依赖失败，不应反复强行重启。

## 故障排查

```sh
sh alpine-warp.sh diagnose
```

诊断输出会分别显示 VPS 本机出口和经本机 SOCKS5（WARP 路由）的出口。注意本机 `curl` 的普通出口不是 WARP 出口。

如果 HY2 客户端连不上，检查：
- 商家是否支持 UDP 入站映射；
- 映射端口是否与 sing-box `listen_port` 一致；
- IPv4/IPv6 地址是否正确；
- VPS 防火墙是否允许对应 UDP 端口。

如果 WARP SOCKS 测试失败，检查：
- `wgcf` 是否成功注册并生成 profile；
- VPS 是否允许 UDP 出站；
- sing-box 日志；
- Cloudflare WARP 服务在当前机房是否可达。

## 安全与信任

- 本仓库只放脚本和文档，不放任何服务器配置、账户文件、私钥、证书或备份。
- 建议先阅读脚本再执行。不要对陌生仓库直接执行 `curl | sh`。
- 脚本会从上游 GitHub Releases 下载 sing-box 和 wgcf 二进制文件。
- 本项目与 Cloudflare、SagerNet、wgcf 项目均无隶属关系。

## 许可

MIT License。第三方软件分别遵循其上游许可证。
