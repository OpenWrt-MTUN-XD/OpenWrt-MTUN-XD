import type { Theme } from 'vitepress'
import DefaultTheme from 'vitepress/theme'
import './custom.css'

// 首页的「快速开始」是手写 HTML，拿不到 VitePress 自带的代码块复制键，
// 这里补一个：复制 .quick-install 里的 code 文本，失败时退回 execCommand。
export default {
  extends: DefaultTheme,
  enhanceApp(ctx) {
    DefaultTheme.enhanceApp?.(ctx)

    if (typeof window === 'undefined') return

    document.addEventListener('click', async (event) => {
      const target = event.target as HTMLElement | null
      const button = target?.closest?.('.quick-install-copy') as HTMLElement | null
      if (!button) return

      const code = button.closest('.quick-install')?.querySelector('code')
      if (!code) return

      const text = code.textContent ?? ''

      try {
        await navigator.clipboard.writeText(text)
      } catch {
        const area = document.createElement('textarea')
        area.value = text
        area.style.position = 'fixed'
        area.style.top = '-1000px'
        area.style.opacity = '0'
        document.body.appendChild(area)
        area.select()
        document.execCommand('copy')
        area.remove()
      }

      const label = button.textContent
      button.textContent = '已复制'
      button.classList.add('is-copied')
      window.setTimeout(() => {
        button.textContent = label
        button.classList.remove('is-copied')
      }, 1600)
    })
  },
} satisfies Theme
