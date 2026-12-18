---
layout: home

hero:
  name: 墨枢云境
  tagline: OpenWrt / iStoreOS 上的 Mihomo 核心、面板与配置工具
  image:
    src: /logo-ink.svg
    alt: MTUN-XD
  actions:
    - theme: brand
      text: 开始安装
      link: /guide/install
    - theme: alt
      text: 常见排错
      link: /troubleshooting

features:
  - icon: "01"
    title: 一体化管理
    details: 核心、MetaCubeXD 面板、配置工具、80 端口接入，统一于 LuCI 管理。
  - icon: "02"
    title: 订阅通道可控
    details: 默认直连拉取，必要时显式经本机 TUN / 分流；失败只报错不回退；域名走可信 DoH 解析；不保存订阅地址，不自动更新。
  - icon: "03"
    title: 可控的边界
    details: 生成前校验、写盘前校验、失败回滚、配置备份与恢复、卸载清理、doctor 自检，全部副作用均有说明。
  - icon: "04"
    title: 可复现构建
    details: apk / ipk、dist、kit 与 Release 由 CI 统一生成并校验。
---

<div class="quick-install">
  <div class="quick-install-title">
    <span>快速开始</span>
    <button type="button" class="quick-install-copy" aria-label="复制快速开始命令">复制</button>
  </div>
  <pre><code>curl -fsSL https://mtun-xd.wxcircle.top/install.sh -o /tmp/mtun-xd-install.sh
sh /tmp/mtun-xd-install.sh</code></pre>
</div>

## 文档索引

<div class="doc-map">
  <a href="/guide/install">安装 MTUN-XD</a>
  <a href="/guide/import">节点导入</a>
  <a href="/guide/config-tool">配置工具使用</a>
  <a href="/config/tun">配置 TUN</a>
  <a href="/guide/uninstall">卸载与残留检查</a>
  <a href="/reference/cli">命令行参考</a>
  <a href="/troubleshooting">排错</a>
</div>

> 本站只描述仓库中已经实现的行为；上游 mihomo 与 MetaCubeXD 的功能以各自官方文档为准。
