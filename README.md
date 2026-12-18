# Bubble Chat

macOS 原生桌面聊天应用：Agent 回复可以在桌面分段冒泡，不用一直开着聊天窗口。支持键入和语音输入、会话接续，以及 RSS、天气、CPU 等主动消息。可连接本机安装的 Pi、Codex、DeepSeek Harness 或 MiniMax MCode。

## 快速开始

从 [GitHub Releases](https://github.com/Giuliao/bubble-chat/releases) 下载与 Mac 匹配的 ZIP（Apple Silicon 选 `arm64`，Intel 选 `x86_64`）。需要 macOS 13+，发送聊天消息还需要至少一个已安装的 [Agent CLI](spec/agents/index.md)。如需从源码构建，使用 Swift 5.9+：

```sh
sh scripts/build-app.sh
open dist/BubbleChat.app
```

开发时可用 `swift run BubbleChat`。长期本地开发建议先运行一次 `sh scripts/make-signing-identity.sh`，避免 ad-hoc 重签名导致 macOS 重新要求授权。应用默认不打开聊天窗口；点击 Dock 图标可打开聊天，菜单栏「设置…」可试用完全离线的「预览冒泡」。

## 规格与开发

- [在线规格站](https://giuliao.github.io/bubble-chat/) · [仓库内规格总览](spec/index.md)：[桌面气泡与动图](spec/features/bubbles.md)、[聊天与会话](spec/features/chat.md)、[语音输入](spec/features/voice.md)、[RSS](spec/features/rss.md)等。
- [Agent 连接](spec/agents/index.md) · [工程结构](spec/engineering/architecture.md) · [诊断与本地数据](spec/engineering/diagnostics.md)。
- [开发约定](AGENTS.md) · [测试与动图生成](spec/engineering/testing.md) · [规格站预览与构建](spec/engineering/documentation.md)。

常规回归：`sh scripts/test.sh`（Swift 6+）。本地配置和会话在 `~/.config/bubble-chat/`，不纳入版本库。
