# Pi

## 配置与模型

正常退出旧版，再打开新版即可。默认由 pi 自行读取原有的用户配置（通常是 `~/.pi/agent/`），包括已保存的登录态、`models.json` 的自定义供应商以及 `settings.json` 中的默认模型。App 不复制凭据，不需要另做一次 `/login`。新会话跟随 pi 默认模型；继续旧会话时，pi 可能恢复该会话之前的模型。如果以前在 `app.json` 里指定了 `model`，把它设为 `null` 即可取消覆盖。

自定义 pi 配置目录：应用会继承可见的 `PI_CODING_AGENT_DIR`。如果只在终端配置了该变量、平时从 Finder 启动，请在 `app.json` 设置 `piAgentDir` 为实际绝对路径（支持 `~/`）。优先级：`piAgentDir` → 继承的环境变量 → pi 默认目录。要保留上一版的独立账号，只需设 `"piAgentDir": "~/.config/bubble-chat"`；升级不删除旧文件。只在 shell 里 export 的 API key，不一定对 Finder 可见；可用已导出的环境从终端直接运行 `dist/BubbleChat.app/Contents/MacOS/BubbleChat`，无需在 App 配置里写密钥。

主动聊天可以使用 Pi 的原生工具与内置 MCP。若还想加载 Pi 自动发现的第三方扩展（例如扩展注册的供应商），可开启「加载受信任的 Pi 扩展」并重新连接。扩展本身可以执行本机代码，此开关默认关闭。后台摘要和提醒始终禁用工具与扩展。

## 运行和错误处理

| 位置（相对 `~/.config/bubble-chat/`） | 用途 |
|---|---|
| `app.json` | `piPath`（可执行文件的绝对路径）与 `model`（如 `provider/model`）；两项默认均为 `null`，表示自动查找 / 用 pi 默认值。 |
| `app.json` 可选字段 | `piAgentDir`（覆盖 pi 配置目录）、`loadPiExtensions`（是否启用已安装扩展，默认 `false`）。 |
| `sessions/` | pi 维护的 JSONL 会话文件；同一时刻只有一个活跃会话。 |
| `active-session.json` | 记住上次选中的会话，重启时恢复。首次升级没有这条记录时，继续最近更新的旧会话。 |
| `workspace/` | pi 子进程的固定工作目录，不使用 Finder 或 shell 的当前目录。 |

找不到 pi 时，用终端的 `command -v pi` 取得绝对路径，填到「Agent 连接 → Pi」的可执行文件栏；当前后端空闲时自动重新连接。顶部「已就绪」表示 RPC 可用，不代表模型认证已完成。账号缺失、供应商请求错误、命令拒绝和进程退出会显示在输入框上方。

模型无正文时不会伪造回复：标题区区分等待、生成和自动重试；模型不可用（例如 HTTP 503）会提示重试次数，仍在重试时只更新聊天面板，最终失败走统一的[发送失败提醒](../features/chat.md#发送失败提醒)。终端模型配置和凭据不因此被修改。要单独检查桌面显示，请使用「设置 → 预览冒泡」，不需要访问模型服务。

## 实现与验证

`PiChatAdapter` 和 `bubble-session.ts` 对接 RPC；验证入口见[测试与构建](../engineering/testing.md)。
