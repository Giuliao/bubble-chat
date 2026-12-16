# 工程结构

## 模块与依赖

- `Sources/BubbleChat/Application/` 是组装入口：创建协调器并接上会话、模型和气泡。`Features/` 按功能组织 SwiftUI / AppKit 界面，复用组件放 `Shared/`。
- `RSSFeature`、`VoiceFeature`、`CompanionFeature`、`MonitoringFeature` 是独立 SwiftPM targets，彼此不直接依赖。RSS 通过 `RSSPorts` 注入模型、会话和发布能力，具体适配在 `Application/RSSIntegration.swift`。
- `ChatCore` 管理 Agent 适配、会话、日志与气泡数据；`BubbleDesktop` 封装原生桌面呈现。`BackgroundAgent` 统一路由临时模型请求，各后端通过 `AgentRegistry` 提供独立实现。

## 边界与扩展

`Application/` 负责装配，独立 Feature 只能通过显式接口交换数据，不直接引用对方的界面或状态。连接适配与统一会话的区别见[Agent 共同约定](../agents/index.md)。新行为对应一份规格页与相应回归。

## 版本管理

以 Git 提交与标签追溯变化，不在功能规格里叠加版本日志。查看版本可用 `git log --oneline --decorate`。构建产物、用户配置和聊天记录不进入版本库。
