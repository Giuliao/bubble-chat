# DeepSeek Harness 与 TraeX

## 系统 CLI 与提供方

在「设置 → Agent 连接」选择 **DeepSeek**。应用只复用本机已安装的 `dsh`：优先使用高级设置里的可执行文件路径，留空则从 `PATH`、`~/.local/bin` 和 macOS 常见安装位置查找。找不到或 ACP 不兼容时直接报错，不会自动安装、降级或切换后端。已验证官方 `@deepseek-ai/dsh@0.3.0-rc.1`，Node.js 要求以所装 CLI 为准。直接点「切换后端」即可。应用继续隔离会话和配置，默认只读复用终端 DSH 凭据文件中的 `DEEPSEEK_API_KEY`，不复制或修改终端凭据，也不复用网页登录令牌。保存凭据与切换都不会发送测试消息；模型生成的认证由 DSH 处理；TraeX 模型目录本身也可能需要有效授权与网络。

打开 Agent 连接时，从独立的 DSH ACP 会话读取提供方及模型目录；可手动点「刷新提供方」。安装的 TraeX 插件能返回账号模型时，列表才新增 **TraeX**；已保存的提供方会保留并标注检测状态，不会因一次目录失败而自动换模型。只读发现 Bubble 的 ACP 环境可用的提供方，不导入 Desktop 其他插件。选中 TraeX 后，从动态目录选模型。如果当前已连接 DSH，会在空闲时自动尝试切换；使用 Pi 或 Codex 时则需点「切换后端」。只浏览目录不会发出聊天请求，也不会导入历史。TraeX 复用同一 DSH_HOME 下 Desktop 已安装的插件及有效授权，不需要 DeepSeek API Key，不导入 Desktop 的配置、会话或其他凭据。Bubble 不刷新或改写 Desktop 的授权；授权过期时请在 Desktop 中成功使用 TraeX 或重新登录，然后返回 Bubble 刷新模型。

## 权限、会话与流式输出

- DeepSeek 官方提供方可选的应用专用 Key 优先于终端凭据，与 `app.json` 分开保存在 `dsh-profile` 的仅本机用户可读文件中，不传到命令行参数。终端仅配置过网页登录、未保存 API Key，且应用未继承 `DEEPSEEK_API_KEY` 时，需使用可用的 API Key。完全访问下，Agent 工具与用户账号同权，不应把文件权限视作对 Agent 的独立隔离。
- DSH 支持独立模型设置（默认 `deepseek-flash`）和权限设置。常规审批使用原生 `workspace-write`；只有 ACP 给出可供核对的具体工具调用时才展示一次性审批。完全访问使用 DSH 的 `danger-full-access`。改动会自动保存，并在空闲时生效。
- 打开的主会话以 Bubble 的统一聊天记录为准，其他历史会话不做批量导入。切换、重连或重开时，从当前会话的完整正文创建新的 DSH 原生会话。不会重放工具或自动压缩历史；超过导入上限时不切换。DSH 的原生工具执行状态只用于当前连接，不随聊天正文迁移。
- DSH 通过 ACP 标准输入输出接收聊天、取消和审批。标题栏区分等待、思考、工具与回复阶段；后端提供推理文字时可在聊天窗口展开本轮思考。Bubble Chat 不将它写入统一聊天记录、不跨后端迁移，也不显示为桌面气泡。ACP 已提交的正文块接入现有气泡打字效果，不是逐 token 流式。生成轮次不设客户端总时长上限，长时间的工具执行或编码不会在固定分钟数后被断开；需要中止时使用停止按钮，取消确认超时或子进程退出才会结束连接。后台请求不继承主聊天的完全访问权限；已写入聊天的推送仍跟随当前会话。

## 实现与验证

`DSHRuntime` 组装隔离 profile；`DSHChatAdapter` 通过 ACP 配合 `bubble-dsh.mjs`；回归见 `DSHIntegrationTests`、`TraexIntegrationTests`。
