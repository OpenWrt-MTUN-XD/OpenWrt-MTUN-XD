---
layout: home

hero:
  name: 墨枢云境
  text: MTUN-XD
  tagline: OpenWrt / iStoreOS 上的 Mihomo 核心、面板与配置工具
  image:
    src: /logo.svg
    alt: MTUN-XD
  actions:
    - theme: brand
      text: 开始安装
      link: /guide/install
    - theme: alt
      text: 常见排错
      link: /troubleshooting

features:
  - icon: 🧩
    title: 一体化管理
    details: 核心、MetaCubeXD 面板、配置工具、80 端口接入，统一在 LuCI 里管理。
  - icon: 🚀
    title: 两跳订阅拉取
    details: 直连优先，失败再走本机 mihomo；不保存订阅地址，不自动更新。
  - icon: 🛡️
    title: 可控的边界
    details: 写盘前校验、失败回滚、卸载清理、doctor 自检，所有副作用都有说明。
  - icon: 📦
    title: 可复现构建
    details: apk / ipk、dist、kit 与 Release 由 CI 统一生成并校验。
---

<p class="doc-badges">
  <a href="https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/releases/latest" target="_blank" rel="noreferrer">
    <img alt="latest release" src="https://img.shields.io/github/v/release/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD?label=release&color=6366f1">
  </a>
  <img alt="OpenWrt / iStoreOS" src="https://img.shields.io/badge/OpenWrt-iStoreOS-00a98f">
  <img alt="license MIT" src="https://img.shields.io/badge/license-MIT-blue">
  <a href="https://docs.mtun-xd.wxcircle.top/" target="_blank" rel="noreferrer">
    <img alt="docs online" src="https://img.shields.io/badge/docs-online-6366f1">
  </a>
</p>

<div class="quick-install">
  <div class="quick-install-title">
    <span>快速开始</span>
    <em>复制到路由器执行</em>
  </div>
  <pre><code>curl -fsSL https://mtun-xd.wxcircle.top/install.sh -o /tmp/mtun-xd-install.sh
sh /tmp/mtun-xd-install.sh</code></pre>
</div>

## 从这里开始

- [安装 MTUN-XD](/guide/install)
- [节点导入](/guide/import)
- [配置工具使用](/guide/config-tool)
- [配置 TUN](/config/tun)
- [卸载与残留检查](/guide/uninstall)
- [命令行参考](/reference/cli)
- [排错](/troubleshooting)

> 本站只描述仓库中已经实现的行为；上游 mihomo 与 MetaCubeXD 的功能以各自官方文档为准。
