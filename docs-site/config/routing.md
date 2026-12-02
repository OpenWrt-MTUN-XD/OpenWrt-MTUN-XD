# 分流与代理组

本文说明规则方案、代理组命名规则与常用分流写法。

## 模式

规则方案只有两种：

```text
精准分流
  按目标域名 / IP 分流

内网控制（一机一IP）
  按来源 IP 给设备分配节点
```

「全局代理」不是规则方案，是精准分流里的一个复选框。

精准分流按：

```text
自定义规则
内网 / LAN
国内 / 国外
MATCH
```

## 代理组名称

配置里的组名由“策略 + 图标”生成：

```text
目标⚡固定   智能选择 / 自动优选，consistent-hashing
轮询⚡分摊   同上，勾了「叠加轮询」

目标🚀固定   自定义规则第一个多节点组，hashing
轮询🚀分摊   同上，勾了「叠加轮询」
目标💨固定   第二个多节点组
目标🔥固定   第三个多节点组
```

规则引用的是生成后的组名，例如：

```yaml
proxy-groups:
  - name: "目标⚡固定"
rules:
  - MATCH,目标⚡固定
```

修改节点或策略后要重新生成配置，组名可能随策略变化。

## Apple 服务直连

Apple 服务直连规则：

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
  - MATCH,目标⚡固定
```

整个设备直连则优先用源 IP：

```yaml
rules:
  - SRC-IP-CIDR,192.168.100.50/32,DIRECT
  - MATCH,目标⚡固定
```

## 组延迟

面板按成员节点显示延迟，无独立整组延迟。多节点组的质量应依据成员成功率与延迟分布判断，不应以单一组延迟代表全部线路。
