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

订阅域名不使用系统解析器，也不允许明文 DNS 兜底：解析固定走可信 DoH，端点由 `MIHOMO_SUB_DOH` 指定，默认 `https://223.5.5.5/resolve` 与 `https://223.6.6.6/resolve`，按顺序尝试（均为 AliDNS 字面 IP，避免 TUN fake-ip 劫持端点域名解析）。

解析规则：

1. 沿 CNAME 链逐跳追到最终 A 记录，最多 8 跳并做循环检测
2. 每跳结果独立做地址校验，任一条指向内网或本机地址即整次拒绝（`400 ssrf`）
3. 追不到可信结果一律失败，不回退系统解析、不写任何配置（`502 dns-fail`）

限制：订阅目标只查 A 记录，不查 AAAA。单栈 IPv6 订阅源会拿到合法的 NODATA 并按 `502 dns-fail` 拒绝。

## 常见问题

| 现象 | 处理 |
| --- | --- |
| 部分域名解析不到 | 检查 `fake-ip-filter` 与 `nameserver-policy` |
| 局域网设备无法解析 | 检查 dnsmasq 与 LAN 的 DNS 转发 |
| 修改 DNS 后不生效 | 重新生成配置并重启内核 |
