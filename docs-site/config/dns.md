# DNS

本文说明默认 DNS 配置与直连订阅的解析顺序。

默认配置使用 `fake-ip`，并启用 DNS 劫持：

```yaml
dns:
  enable: true
  enhanced-mode: fake-ip
  listen: 127.0.0.1:1053
  respect-rules: true
  fake-ip-filter:
    - '+.lan'
    - '+.local'
```

## 直连订阅的 DNS

订阅域名不使用系统解析器，也不允许明文 DNS 兜底：解析固定走可信 DoH，端点由 `MIHOMO_SUB_DOH` 指定，默认 `https://223.5.5.5/resolve`（AliDNS）与 `https://120.53.53.53/dns-query`（DNSPod），按顺序尝试。两者都是字面 IP，TUN fake-ip 劫持不到端点解析；DNSPod 这个 IP 入口官方已不再公开提供（实测仍可用，无承诺），只作为跨厂商备用。

解析规则：

1. 沿 CNAME 链逐跳追到最终 A 记录，最多 8 跳并做循环检测
2. 每跳结果独立做地址校验，任一条指向内网或本机地址即整次拒绝（`400 ssrf`）
3. 追不到可信结果一律失败，不回退系统解析、不写任何配置（`502 dns-fail`）

订阅目标按 `A → AAAA` 顺序解析：优先 IPv4；A 返回合法 NODATA 时回退 AAAA，兼容单栈 IPv6 订阅源；两族都没有可用记录才按 `502 dns-fail` 拒绝。直连会用 `--resolve` 钉住所选地址（IPv6 以 `[地址]` 形式下发）。

## 常见问题

| 现象 | 处理 |
| --- | --- |
| 部分域名解析不到 | 检查 `fake-ip-filter` 与 `nameserver-policy` |
| 局域网设备无法解析 | 检查 dnsmasq 与 LAN 的 DNS 转发 |
| 修改 DNS 后不生效 | 重新生成配置并重启内核 |
