# DNS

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

机场订阅的 `direct` 跳不能直接使用系统 `nslookup`：mihomo 的 DNS 劫持可能返回 fake-ip。

实现顺序：

```text
WAN 上的 DoH
→ WAN 上的 HTTP DNS
→ nslookup（过滤 fake-ip）
```

解析到内网地址会返回 `ssrf`。

## 常见问题

```text
部分域名解析不到
→ 检查 fake-ip-filter / nameserver-policy

局域网设备无法解析
→ 检查 dnsmasq 与 LAN 的 DNS 转发

改 DNS 后不生效
→ 确认是否重新生成配置并重启内核
```
