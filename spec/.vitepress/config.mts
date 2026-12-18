import { defineConfig } from 'vitepress'

const appIcon = '/bubble-chat-icon.png'
const repository = 'https://github.com/Giuliao/bubble-chat'
const base = process.env.DOCS_BASE || '/'

const features = [
  { text: '桌面气泡与外观', link: '/features/bubbles' },
  { text: '聊天与会话', link: '/features/chat' },
  { text: '聊天输入与附件', link: '/features/composer' },
  { text: '语音输入', link: '/features/voice' },
]
const proactive = [
  { text: '随口聊与选中文字', link: '/features/companion' },
  { text: '主动提醒', link: '/features/monitors' },
  { text: 'RSS 订阅与摘要', link: '/features/rss' },
]
const agents = [
  { text: '连接与共同约定', link: '/agents/' },
  { text: 'Pi', link: '/agents/pi' },
  { text: 'Codex', link: '/agents/codex' },
  { text: 'DeepSeek Harness 与 TraeX', link: '/agents/dsh' },
  { text: 'MiniMax MCode', link: '/agents/mcode' },
]
const engineering = [
  { text: '工程结构', link: '/engineering/architecture' },
  { text: '测试与构建', link: '/engineering/testing' },
  { text: '本地数据与诊断', link: '/engineering/diagnostics' },
  { text: '文档维护与发布', link: '/engineering/documentation' },
]

export default defineConfig({
  lang: 'zh-CN',
  title: 'Bubble Chat',
  description: 'macOS 桌面聊天应用的功能与工程规格',
  base,
  head: [['link', { rel: 'icon', type: 'image/png', sizes: '64x64', href: `${base}${appIcon.slice(1)}` }]],
  ignoreDeadLinks: false,
  srcExclude: ['_drafts/**', '**/AGENTS.md'],
  themeConfig: {
    logo: appIcon,
    nav: [{ text: '规格总览', link: '/' }, { text: '测试与构建', link: '/engineering/testing' }],
    socialLinks: [{ icon: 'github', link: repository, ariaLabel: 'GitHub 仓库' }],
    sidebar: [
      { text: '聊天体验', items: features },
      { text: '主动功能', items: proactive },
      { text: 'Agent 后端', items: agents },
      { text: '工程与运维', items: engineering },
    ],
    outline: { label: '本页目录' },
    search: { provider: 'local', options: { miniSearch: { options: {
      tokenize: (text) => Array.from(new Intl.Segmenter('zh-CN', { granularity: 'word' }).segment(text))
        .filter((part) => part.isWordLike).map((part) => part.segment),
    } } } },
  },
})
