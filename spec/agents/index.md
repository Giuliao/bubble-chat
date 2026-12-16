# Agent 连接与共同约定

## 入口与 CLI 发现

「设置 → Agent 连接」可以选择已安装的 Pi、Codex、DeepSeek 或 MiniMax MCode。启动时保留上次仍可用的 CLI；未保存或已卸载时，按列表顺序选第一个已安装项。不探测登录状态、不安装 CLI。手动选择后点「切换后端」。指定的可执行文件路径优先且不会静默回退。否则先查应用 PATH 和常见安装目录（MCode 包括 `~/.minimax-code/bin`）；找不到时异步用当前 macOS 账户的默认登录 shell（支持 zsh、bash、fish 和常见 POSIX shell）查找，带超时。探测会加载 shell 的启动配置，只缓存所需 CLI 的路径，不导入其他终端环境变量，也不启动 CLI 或采用别名/函数。在「Agent 连接」可点「重新检测」更新缓存，不会切换正在使用的后端。

「设置 → Agent 连接」可以分别配置四个后端。改动校验通过后自动保存；当前后端空闲时会自动重连，正在回复则等本轮结束。重连保留当前会话和草稿，不重发消息。

## 权限与后台隔离

- **常规审批（默认）**：Codex 采用自己的工作区沙箱和按需审批，在聊天窗口展示命令、变更或额外权限请求；Pi 没有同等的系统沙箱，应用通过 Pi 扩展逐次确认模型工具调用。对受信任的第三方 Pi 扩展，扩展自身代码不受该审批限制。
- **完全访问**：Codex 使用原生无沙箱、不请求提权审批的模式，Pi 跳过 Bubble Chat 的逐次工具审批。操作仍受当前 macOS 用户权限以及 CLI、服务端自身政策约束。不会更改终端的 CLI 配置。

网页搜索由所用 CLI、模型和配置决定。Pi 支持其已配置的内置 MCP；第三方扩展按显式开关加载。审批请求不写入统一聊天记录；不支持的交互类型不会自动确认。权限设置只用于主动聊天（文字与语音），不开放 RSS、天气和随口聊等后台进程的工具。

## 切换与传输

切换保留当前会话 ID、草稿和未读引用；只同步当前会话中的聊天正文及已入会话的推送，不导入其他历史会话、RSS 原文或后台观察记录。长对话超过同步限制时拒绝，不截断本地记录。切换本身不启动模型轮次；下一次发消息时，对话上下文由所选后端交给其模型服务。RSS、主动提醒、随口聊、选中文字和诊断自检跟随当前后端，支持后台请求的后端使用独立会话，不读取聊天历史；切换成功时取消旧后端未完成的请求，不回退到 Pi。

- `ChatSession` 负责本地会话、同步事务、统一事件；`Agents/ChatAdapter.swift` 定义主接口与可选的历史/推送能力，通过 `AgentRegistry` 注册，不在 UI 或状态机硬编码后端分流。新增后端时实现适配器，注册构造入口，提交对应协议测试。
- 四种 CLI 均由 `Process` 直接启动，用 stdin/stdout 的 JSONL 通信，不拼接 shell 命令或开放监听端口。Pi 使用 `--mode rpc`，校验原生历史前缀后追加；Codex 使用 App Server 和临时线程；DSH 使用 `--profile acp` 和专用会话桥接，MCode 使用 `mcode acp`。Codex、DSH 的连接会话从本地记录重建，不在同一会话重试结果不明的导入。
- Pi 的原文件保留在 `sessions/`。已打开会话的完整记录额外保存在 `transcripts/`，后端选择保存在 `agent-selection.json`；历史浏览不调用模型。应用退出先关闭 stdin，必要时仅终止自己启动的子进程。

## 各后端差异

- [Pi](./pi.md)
- [Codex](./codex.md)
- [DeepSeek Harness 与 TraeX](./dsh.md)
- [MiniMax MCode](./mcode.md)

## 实现与验证

`AgentExecutable` 和 `LoginShellDiscovery` 实现发现，`AgentRegistry` 组装 Adapter，`ChatSession` 校验并提交切换。回归见 `AgentDiscoveryTests`、`AgentAdapterTests`，真 CLI 验证见[测试与构建](../engineering/testing.md)。
