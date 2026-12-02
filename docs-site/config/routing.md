# 分流与代理组

## 模式

配置工具支持：

```text
精准分流
全局代理
一机一IP
```

精准分流按：

```text
自定义规则
内网 / LAN
国内 / 国外
MATCH
```

## 代理组名称

多节点出口组使用短名称：

```text
轮询⚡分摊           round-robin
目标🚀固定           consistent-hashing
轮询🚀分摊           自定义组，图标顺延
目标💨固定           自定义组，图标顺延
```

组名会写入：

```yaml
proxy-groups:
  - name: "轮询⚡分摊"
rules:
  - MATCH,轮询⚡分摊
```

修改组名后需要重新生成配置。

## Apple 服务直连

只让 Apple 服务直连：

```yaml
rules:
  - GEOSITE,apple,DIRECT
  - DOMAIN-SUFFIX,icloud.com,DIRECT
  - DOMAIN-SUFFIX,mzstatic.com,DIRECT
  - DOMAIN-SUFFIX,cdn-apple.com,DIRECT
  - DOMAIN-SUFFIX,aaplimg.com,DIRECT
  - DOMAIN-SUFFIX,apple-dns.net,DIRECT
  - DOMAIN-SUFFIX,applemusic.com,DIRECT
  - DOMAIN-SUFFIX,itunes.com,DIRECT
  - MATCH,PROXY
```

整个设备直连则优先用源 IP：

```yaml
rules:
  - SRC-IP-CIDR,192.168.100.50/32,DIRECT
  - MATCH,PROXY
```

## 组延迟

面板按成员节点显示延迟；没有独立的整组延迟。多节点组的质量应看成员的成功率和延迟分布，不要用一个“组延迟”代表所有线路。
