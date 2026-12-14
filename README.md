# Alpine NAT VPS Toolkit

Alpine Linux x86_64 NAT VPS 一键安装工具。

## 第三版安装 / 重装命令

在 VPS 上使用 root 执行：

```sh
wget -O /root/install-nat-vps-v3.sh https://raw.githubusercontent.com/mongxingzhe/alpine-warp-toolkit/main/install-nat-vps-v3.sh
chmod +x /root/install-nat-vps-v3.sh
sh /root/install-nat-vps-v3.sh
```

也可以合并为一条命令：

```sh
wget -O /root/install-nat-vps-v3.sh https://raw.githubusercontent.com/mongxingzhe/alpine-warp-toolkit/main/install-nat-vps-v3.sh && chmod +x /root/install-nat-vps-v3.sh && sh /root/install-nat-vps-v3.sh
```

## 手动安装：Alpine LXC + sing-box VLESS Reality

如果只需要 sing-box + VLESS TCP + Reality + Vision（不安装 WARP / Hysteria2），请参考：[Alpine LXC NAT VPS 手动安装指南](docs/alpine-lxc-vless-reality-manual.md)。该指南记录了 Alpine 3.21 x86_64 LXC 环境下 sing-box 1.14.9 musl 二进制安装、OpenRC 服务、Reality 配置、NAT 端口映射和 NekoBox 导入格式。

## 安装脚本

- [install-nat-vps-v3.sh](install-nat-vps-v3.sh)

## 功能

- VLESS Reality：通过 WARP SOCKS5 出口
- Hysteria2：VPS 原生出口，启用 Salamander 混淆
- 自动生成节点认证参数与 NekoBox 导入链接
- `nat` 管理菜单
- `nat` 菜单第 6 项：VLESS Reality 服务端检测
- 重装时备份已有 sing-box 配置和节点信息

## 注意事项

- 仅适用于 Alpine Linux x86_64，建议使用 root 执行。
- 安装前确认 NAT 服务商已配置对应 TCP/UDP 端口映射。
- 默认 VLESS TCP 端口为 18446，HY2 UDP 端口为 18445；可通过环境变量 `VLESS_PORT` 和 `HY2_PORT` 修改。
- HY2 使用自签证书，客户端需允许不安全证书。
- 节点链接包含认证信息，请勿公开分享。
- 请勿将 VPS 的 UUID、Reality 私钥、HY2 密码或节点配置提交到公开仓库。
