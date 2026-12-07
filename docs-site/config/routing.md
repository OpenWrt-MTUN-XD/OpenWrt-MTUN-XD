# 分流与代理组

本文说明规则方案、代理组命名规则与常用分流写法。

## 规则方案

| 规则方案 | 分流依据 |
| --- | --- |
| 精准分流 | 目标域名 / IP |
| 内网控制（一机一 IP） | 来源 IP |

「全局代理」不是独立的规则方案，而是「精准分流」中的一个选项。

精准分流按以下顺序匹配：

1. 自定义规则
2. 内网 / LAN
3. 国内 / 国外
4. `MATCH`

## 代理组名称

组名由「前缀 + 图标 + 后缀」三段构成：

| 段位 | 取值 | 含义 |
| --- | --- | --- |
| 前缀 | `目标` | `consistent-hashing`，同一域名固定同一节点 |
| 前缀 | `轮询` | `round-robin`，按连接轮换节点 |
| 图标 | `⚡` `🚀` `💨` `🔥` … | 自动组固定 `⚡`，自定义组从 `🚀` 起按顺序分配 |
| 后缀 | `固定` | 未开启「叠加轮询」 |
| 后缀 | `分摊` | 已开启「叠加轮询」 |

常用组名：

| 组名 | 来源 |
| --- | --- |
| `目标⚡固定` | 智能选择 / 自动优选，未开启「叠加轮询」 |
| `轮询⚡分摊` | 智能选择 / 自动优选，已开启「叠加轮询」 |
| `目标🚀固定` | 第一个自定义规则多节点组 |
| `目标💨固定` | 第二个自定义规则多节点组 |
| `目标🔥固定` | 第三个自定义规则多节点组 |

前两组表示自动组，后三组表示自定义规则组；自定义规则组同样可开启「叠加轮询」，开启后前缀为 `轮询`、后缀为 `分摊`。

规则引用的是生成后的组名：

```yaml
proxy-groups:
  - name: "目标⚡固定"
rules:
  - MATCH,目标⚡固定
```

修改节点或策略后需重新生成配置，组名可能随策略变化。

## GLOBAL 与单独节点

当配置中同时存在代理组和未加入任何组的单独节点时，生成的 `GLOBAL` 会：

- 设置 `hidden: false`，使面板显示该组
- 在 `DIRECT`、`REJECT` 之后列出这些单独节点
- 保留规则对这些节点的直接引用

这样单独节点会出现在面板的 `GLOBAL` 卡片中，不会因为没有所属代理组而不可见。

没有单独节点时，`GLOBAL` 仍保持 `hidden: true`，不增加面板噪音。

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

整个设备直连时，优先使用来源 IP：

```yaml
rules:
  - SRC-IP-CIDR,192.168.100.50/32,DIRECT
  - MATCH,目标⚡固定
```

## 组延迟

面板按成员节点显示延迟，不提供整组延迟。多节点组的质量应依据成员成功率与延迟分布判断，不宜以单一组延迟代表全部线路。
