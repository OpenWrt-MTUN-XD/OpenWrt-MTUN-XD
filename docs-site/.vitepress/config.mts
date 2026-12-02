import { defineConfig } from 'vitepress'

export default defineConfig({
  lang: 'zh-CN',
  title: 'MTUN-XD 文档',
  description: 'MTUN-XD 的安装、配置、订阅、TUN 与排错文档',
  cleanUrls: true,
  base: process.env.DOCS_BASE || '/',
  lastUpdated: true,

  markdown: {
    theme: {
      light: 'vitesse-light',
      dark: 'vitesse-dark',
    },
  },

  head: [
    ['link', { rel: 'icon', type: 'image/svg+xml', href: '/logo-ink.svg' }],
    ['link', { rel: 'apple-touch-icon', href: '/logo-ink.svg' }],
    ['meta', { name: 'theme-color', content: '#17181a' }],
    ['meta', { property: 'og:type', content: 'website' }],
    ['meta', { property: 'og:site_name', content: 'MTUN-XD 文档' }],
  ],

  themeConfig: {
    logo: '/logo-ink.svg',
    siteTitle: 'MTUN-XD',

    nav: [
      { text: '指南', link: '/guide/install' },
      { text: '配置', link: '/config/tun' },
      { text: '参考', link: '/reference/cli' },
      { text: '排错', link: '/troubleshooting' },
      {
        text: 'GitHub',
        link: 'https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD',
      },
    ],

    sidebar: {
      '/guide/': [
        {
          text: '开始使用',
          items: [
            { text: '安装', link: '/guide/install' },
            { text: '升级', link: '/guide/upgrade' },
            { text: '节点导入', link: '/guide/import' },
            { text: '配置工具使用', link: '/guide/config-tool' },
            { text: '卸载', link: '/guide/uninstall' },
          ],
        },
      ],
      '/config/': [
        {
          text: '配置',
          items: [
            { text: 'TUN', link: '/config/tun' },
            { text: 'DNS', link: '/config/dns' },
            { text: '分流与代理组', link: '/config/routing' },
            { text: '80 端口', link: '/config/port80' },
          ],
        },
      ],
      '/reference/': [
        {
          text: '参考',
          items: [
            { text: '命令行', link: '/reference/cli' },
            { text: '文件与路径', link: '/reference/files' },
            { text: '发布与校验', link: '/reference/release' },
        { text: '术语表', link: '/reference/glossary' },
          ],
        },
      ],
      '/': [
        {
          text: '文档',
          items: [
            { text: '快速开始', link: '/guide/install' },
            { text: '排错', link: '/troubleshooting' },
            { text: '部署本文档', link: '/deploy' },
          ],
        },
      ],
    },

    search: {
      provider: 'local',
      options: {
        translations: {
          button: {
            buttonText: '搜索',
            buttonAriaLabel: '搜索',
          },
          modal: {
            displayDetails: '展开详情',
            resetButtonTitle: '清空查询',
            backButtonTitle: '返回',
            noResultsText: '没有找到结果',
            footer: {
              selectText: '选择',
              navigateText: '切换',
              closeText: '关闭',
            },
          },
        },
      },
    },

    editLink: {
      pattern: 'https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/edit/main/docs-site/:path',
      text: '在 GitHub 上编辑此页',
    },

    socialLinks: [
      {
        icon: 'github',
        link: 'https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD',
      },
    ],

    footer: {
      message: 'MTUN-XD · OpenWrt / iStoreOS 管理套件',
      copyright: '内容以仓库实际实现为准',
    },

    outline: {
      level: [2, 3],
      label: '本页目录',
    },

    docFooter: {
      prev: '上一页',
      next: '下一页',
    },

    lastUpdatedText: '最后更新',
    returnToTopLabel: '回到顶部',
    sidebarMenuLabel: '菜单',
    darkModeSwitchLabel: '主题',
  },
})
