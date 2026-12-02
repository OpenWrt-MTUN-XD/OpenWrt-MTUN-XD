---
layout: home

hero:
  name: MTUN-XD
  text: 墨枢云境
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

## 从这里开始

- [安装 MTUN-XD](/guide/install)
- [配置工具使用](/guide/config-tool)
- [拉取机场订阅](/guide/subscription)
- [配置 TUN](/config/tun)
- [卸载与残留检查](/guide/uninstall)
- [命令行参考](/reference/cli)
- [排错](/troubleshooting)

> 本站只描述仓库中已经实现的行为；上游 mihomo 与 MetaCubeXD 的功能以各自官方文档为准。
