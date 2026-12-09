# Buble Chat

一个 macOS 原生桌面聊天应用。AI 的新回复像 KeyCastr 那样在桌面显示为独立、半透明的黑底白字气泡。气泡不接收鼠标点击，不抢焦点；段落之间用空行分隔，句号、段内换行和长度都不会拆泡；代码块中的空行也保留。每段在同一个气泡里逐字显示，最后一个字显示后才计时淡出。超长段落在同一个气泡中跟随最新文字滚动。默认左上角向下排列，新段落从上一条下方 12 pt 处开始。所有段落共用一个透明浮窗；长文本增长时一起重新排版，正在淡出的气泡仍占原位。最多同时显示三条（包括淡出中的气泡），更多文字排队呈现；完整内容仍可在聊天窗口查看。恢复的历史消息不会重新冒泡。

点击聊天窗口齿轮、菜单栏「设置…」或按 ⌘,，打开同一个可调整大小的设置窗口。所有项目在同一页，宽屏双栏，窄屏单栏滚动。「文字与颜色」和「显示时间」可调字号（16–36 pt）、换段延迟（0–5 秒）、停留时间（1–30 秒）、淡出时长（0–2 秒），并独立选择气泡背景色和文字色（都支持透明度）。换段延迟从同一条回复的上一段打完开始计时，不改变空行分段规则；停留结束才开始淡出。默认 24 pt、无换段延迟、停留 6 秒、淡出 0.22 秒、半透明黑底白字。

「文字与颜色」还可调节气泡内的字距（0–8 pt）、行距（0–24 pt）和文本最大宽度（自动，或手动设置 160–960 pt）。宽度不含气泡内边距；长段落自动换行，短段落按内容收窄，且宽度不会超过屏幕可用空间。旧设置保留原有排版。

「位置与打字」保留主屏幕六个位置、堆叠方向和打字速度（8–80 字/秒，默认 32）。系统启用「减少动态效果」时，不模拟打字或淡出。点「预览冒泡」即可试用两段示例，不调用模型。设置自动保存到 `~/.config/buble-chat/bubbles.json`。

应用运行时有 Dock 图标，隐藏聊天窗口后可点击图标唤回。拖动聊天窗口标题栏移动，Return 发送，方块停止。没有全局键盘或鼠标监听，不需要辅助功能、输入监控或屏幕录制权限。

## 主动提醒（v0.5.0）

从「设置…」窗口的「主动提醒」区域配置。CPU、天气和 pi 建议是独立开关，默认关闭。提醒使用已有的桌面气泡，关闭聊天窗口不影响；退出 App 或系统睡眠时不采集。设置保存在 `~/.config/buble-chat/monitors.json`。

- **CPU**：每秒读取 macOS 的整机 CPU 累计计数器，以相邻采样的忙碌时间占比计算全机利用率，不等同于 `load average` 或单个进程的百分比。连续 10 秒严格高于 90% 时提示一次；连续 15 秒低于 80% 才重新布防。睡眠、读数缺失或采样间隔异常不会计入连续时间。
- **天气**：手动填入地点坐标（可用城市中心，不使用定位权限）。启用、地点变更或唤醒后立即拉取 Open-Meteo，随后每 15 分钟轮询，失败约 30→60 分钟退避。比较当前气温与未来 3 小时内的逐时预报，任一预测温差达到设置值（默认 6°C）即提醒；同方向 3 小时内不重复通知（App 运行期间）。这是预报变化，不是气象局预警；坐标仅发给天气接口。
- **pi**：采集和触发规则全部在本地运行，不让模型做监控或决定何时报警。先弹出本地提醒和建议；若开启 pi 建议，单次告警才启动独立 `pi --mode rpc --no-session`，仍沿用原模型配置，但关闭工具、扩展和上下文加载。stdin 的 `prompt` 命令携带结构化指标，例如 `{"type":"cpu_high","usage_percent":96,"peak_percent":99,"duration_s":10,"threshold_percent":90}`。天气只传当前/预计气温和剩余分钟数，不传地点、聊天、进程名或文件。如果 pi 忙、失败或 20 秒未完成，仍保留原本的本地提示，不重复发请求。环境需要使用扩展注册模型时，独立建议进程可能不可用，普通聊天不受影响。

实现入口：`MonitorRules.swift` 定义事件和可测试规则；`MonitorSources.swift` 封装本机和 HTTP 数据源；`MonitorCoordinator.swift` 管理采样、开关和系统休眠；`MonitorAdvisor.swift` 隔离 pi RPC。扩展新提醒时复用“采集 → 规则 → 本地气泡 → 可选 pi”的链路，无需修改聊天会话。

## 本地版本管理

项目使用 Git 的 `main` 分支。`v0.2.1` 是改动前的基线，`v0.3.0` 是段落打字版，`v0.4.0` 增加了气泡配色与时间设置。运行 `git log --oneline --decorate` 查看历史，`git diff v0.2.1..v0.3.0` 比较两个版本。构建产物、配置和聊天历史不纳入版本库。

## 运行

项目内已构建的本机应用：`open dist/BubleChat.app`。若拿到的是应用压缩包，解压后双击 `BubleChat.app`。该版本为 Apple Silicon 本地签名开发构建，非公证分发包。

重新构建（macOS 13+、Swift 5.9+，测试使用 Swift 6+）：

```sh
sh scripts/build-app.sh
open dist/BubleChat.app
```

开发时也可直接 `swift run BubleChat`。Pi CLI 为独立运行依赖，本工程未捆绑或安装 pi；使用 0.99.1 验证，需支持 `agent_settled` 与当前启动参数。

## 直接使用已有的 pi 模型

正常退出旧版，再打开新版即可。默认由 pi 自行读取原有的用户配置（通常是 `~/.pi/agent/`），包括已保存的登录态、`models.json` 的自定义供应商以及 `settings.json` 中的默认模型。App 不复制凭据，不需要另做一次 `/login`。新会话跟随 pi 默认模型；继续旧会话时，pi 可能恢复该会话之前的模型。如果以前在 `app.json` 里指定了 `model`，把它设为 `null` 即可取消覆盖。

自定义 pi 配置目录：应用会继承可见的 `PI_CODING_AGENT_DIR`。如果只在终端配置了该变量、平时从 Finder 启动，请在 `app.json` 设置 `piAgentDir` 为实际绝对路径（支持 `~/`）。优先级：`piAgentDir` → 继承的环境变量 → pi 默认目录。要保留上一版的独立账号，只需设 `"piAgentDir": "~/.config/buble-chat"`；升级不删除旧文件。只在 shell 里 export 的 API key，不一定对 Finder 可见；可用已导出的环境从终端直接运行 `dist/BubleChat.app/Contents/MacOS/BubleChat`，无需在 App 配置里写密钥。

普通模型不加载 pi 扩展。如果供应商本身由扩展注册，且你信任已有 pi 配置里的扩展，可在 `app.json` 设置 `"loadPiExtensions": true`，重启后 pi 会加载其通常发现的扩展（不只供应商扩展）。扩展可执行本机代码；此开关默认关闭，`--no-tools` 仍保留。

| 位置（相对 `~/.config/buble-chat/`） | 用途 |
|---|---|
| `app.json` | `piPath`（可执行文件的绝对路径）与 `model`（如 `provider/model`）；两项默认均为 `null`，表示自动查找 / 用 pi 默认值。 |
| `app.json` 可选字段 | `piAgentDir`（覆盖 pi 配置目录）、`loadPiExtensions`（是否启用已安装扩展，默认 `false`）。 |
| `sessions/` | pi 维护的 JSONL 会话文件；启动时继续最近会话，并把历史文本加载到浮层。 |
| `workspace/` | pi 子进程的固定工作目录，不使用 Finder 或 shell 的当前目录。 |

找不到 pi 时，用终端的 `command -v pi` 取得绝对路径，写到 `app.json` 的 `piPath` 后点「重连」；普通配置更改需重启。顶部「已就绪」表示 RPC 可用，不代表模型认证已完成。账号缺失、供应商请求错误、命令拒绝和进程退出会显示在输入框上方。

模型无正文时不会伪造回复：标题区区分等待、生成和自动重试；模型不可用（例如 HTTP 503）会提示重试次数，最终失败会同时在聊天面板和标有「状态」的气泡中提示。终端模型配置和凭据不因此被修改。要单独检查桌面显示，请使用「设置 → 预览冒泡」，不需要访问模型服务。

## 进程与协议

- 一个 App 持有一个长驻的 `pi --mode rpc` 子进程。`Process` 直接启动可执行文件，不拼接 shell 命令，不开 HTTP 监听端口。对模型服务的访问由 pi 负责。
- stdin 写带唯一 `id` 的单行 JSON；后台持续分别读取 stdout 与 stderr。按 LF 字节分帧，不在半个 UTF-8 字符或 Unicode 行分隔符处分割。
- 收到 `text_delta` 更新对应文本块，`message_end` 用最终内容校正，`agent_settled` 解锁下一次发送；`prompt` 命令的回执不代表模型已回答。停止使用 `abort`，新会话使用 `new_session`。
- 默认不覆盖 `PI_CODING_AGENT_DIR`；`--session-dir` 始终指向 Buble Chat 自己的 `sessions/`。App 退出时先关闭 stdin，超时才终止自己启动的子进程。
- 此版是文本聊天客户端，默认禁用 pi 的工具、扩展、项目上下文加载和提示词模板；不把项目文件自动交给模型，也不执行模型生成的 shell 命令。

## 验证

```sh
sh scripts/test.sh
BUBLE_TEST_PI="$(command -v pi)" sh scripts/test.sh
```

第二条启用端到端测试：Swift 聊天控制器 → 真实 pi → 仅监听 127.0.0.1 的临时模型替身，验证增量回复、中止、创建新会话、持久化、重启恢复、退出。无需真实 API key，不会写入用户的聊天目录。测试机需有 `/usr/bin/python3`；运行 App 本身不需要 Python。

主要入口：`Sources/BubleChat/` 是浮层和菜单栏，`Sources/ChatCore/` 是配置、子进程生命周期、协议解析与聊天状态。

参考：[KeyCastr](https://github.com/keycastr/keycastr)（仅参考桌面显示与拖动交互，未移植监听代码）、[pi CLI 集成](https://docs.pi.dev/latest/cli-integration)、[RPC 协议](https://docs.pi.dev/latest/rpc) 和 [JSON 事件](https://docs.pi.dev/latest/json)。
