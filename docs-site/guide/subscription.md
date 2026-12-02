# 机场订阅

机场订阅是配置工具里的**一次性手动拉取**入口。

```text
不保存订阅地址
不自动更新
不托管订阅
```

## 支持的格式

```text
Clash / Meta YAML
SIP008
sing-box JSON
JSON 链接数组
Outline
纯分享链接
```

## 两跳链路

```text
hop1 direct
  强制 WAN 出口
  通过 WAN 上的 DoH / HTTP DNS 获取真实 IPv4
  curl --resolve + --interface
  2xx 且正文非空 → 立即导入

hop1 失败 / 非 2xx / 超时 / 空正文
  → hop2 tun
    本地 mixed-port / socks-port / port 优先
    都没有 → 依赖 TUN 接管
```

## 结果提示

```text
直连拉取成功，已新增 N 个节点。
直连失败（HTTP a），经 mihomo 拉取成功，已新增 N 个节点。
直连失败（HTTP a），经 mihomo 也失败（HTTP b）：...
```

同一订阅再次导入时：

```text
没有新增节点（订阅里这些节点都已存在）。
```

## 常见错误

```text
401 / 403     认证失败或订阅站拒绝
413           超过 4 MiB
504           上游超时
507           临时空间不足
ssrf          域名解析到内网地址
html          返回网页而不是订阅内容
```

## 示例

```text
ss://YWVzLTI1Ni1nY206cGFzc3dvcmQ@ss.example.com:8388#SS
vless://uuid@vless.example.com:443?type=ws&security=tls#VLESS
```

示例只用于说明格式，不能直接连接。
