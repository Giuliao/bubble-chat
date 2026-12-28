# Bubble Chat 规格

Bubble Chat 是 macOS 原生桌面聊天应用。离开聊天窗口后，新回复仍可显示为桌面气泡。本文档描述当前实现；各页末尾给出代码与验证入口。

[在 GitHub 查看源码](https://github.com/Giuliao/bubble-chat)

## 聊天体验

- [桌面气泡与外观](./features/bubbles.md)：分段、打字、入场涟漪、主题、透明度与毛玻璃。
- [聊天与会话](./features/chat.md)：窗口、历史、未读和对话导航。
- [聊天输入与附件](./features/composer.md)：多行、Markdown、附件与引用。
- [语音输入](./features/voice.md)：快捷键、实时转写、权限与取消。

## 主动功能

- [随口聊与选中文字](./features/companion.md)
- [主动提醒](./features/monitors.md)
- [RSS 订阅与摘要](./features/rss.md)

## 开发与运维

- [Agent 连接与共同约定](./agents/index.md)：CLI 自动发现、会话接续、权限、Pi／Codex／DSH／MCode 的差异。
- [软件更新](./engineering/testing.md#软件更新)：自动更新开关、手动检查和安装行为。
- [工程结构](./engineering/architecture.md) · [测试与构建](./engineering/testing.md) · [本地数据与诊断](./engineering/diagnostics.md) · [文档维护与发布](./engineering/documentation.md)
