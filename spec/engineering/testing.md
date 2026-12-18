# 测试与动图

## Swift 组件回归

在仓库根目录执行，测试工具链需要 Swift 6+。测试替身需要系统 Python 3；运行应用无需 Python：

```sh
sh scripts/test.sh
sh scripts/test.sh --filter CaptionStackTests
```

规则和协议优先用 Swift Testing 快速覆盖。`CaptionStackTests` 用 AppKit 离屏位图验证真实渲染和布局，包括涟漪、锚点与堆叠，不需要显示窗口。默认测试不生成动图、不依赖真实 Agent 和真实模型。

CPU 和内存提醒的投递回归可单跑 `sh scripts/test.sh --filter MonitorDeliveryTests`。用固定排行驱动生产监控协调器和后台 Agent，由内存中的模型替身接收请求、控制回调；检查本地提醒先到、建议与原排行对应、失败或停止后不重复投递，以及两种应用名授权互不继承。这一层不需要 Xcode 图形界面或模型账号。

磁盘 AI 流程可单跑 `sh scripts/test.sh --filter DiskWorkflowTests`。用固定容量触发生产协调器，后台模型替身分别回复分析与取舍请求；扫描和清理只在临时主目录中执行。覆盖未确认不删除、改口或全部保留、无效回复、关闭监控后的迟到回调、重试、空清单及阈值边界。无需模型账号或完整 Xcode。

## 原生界面端到端测试

需要完整 Xcode、可交互的 macOS 桌面，以及 XcodeGen。Xcode 仅用于这一层，不影响 SwiftPM 的应用构建和默认回归。

```sh
sh scripts/test-ui.sh
# 如 Xcode 已安装但没有被 xcode-select 选中，可仅对本次运行指定：
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer sh scripts/test-ui.sh
```

`UITests.yml` 生成 `BubbleChatUI.xcodeproj` 和 `BubbleChatUI` scheme；运行脚本会在 `.build/ui-tests/` 保存构建缓存与测试结果。也可以生成工程后在 Xcode 选该 scheme 执行测试。

首例走真实「⌘, 打开设置 → 位置与打字 → 预览冒泡」，通过可访问性标识定位控件，等待真实非激活气泡面板上屏。独立测试 App 使用临时配置和不同的 Bundle ID，不启动 CLI、随口聊、语音或 RSS，不弹首次权限申请。磁盘用例通过专用启动参数在临时主目录创建一份日志，用模型替身走完「阅读分析 → 自然语言决定 → 生成清单 → 取消或确认」；确认后重新扫描核对文件消失。默认测试 App 不启动监控。它不验证系统授权、跨 Space 或整桌毛玻璃；需要时另在打包 App 验证。

## 为规格重建气泡动图

需要 `img2webp`（Homebrew `webp` 包）。使用固定文案和时钟逐帧渲染生产 AppKit 组件，再编码为 WebP：

```sh
sh scripts/render-spec-media.sh
```

生成 `spec/assets/bubble-ripple.webp`，PNG 帧用完即清理。背景是演示衬底，不是桌面录屏；不读用户配置、不用模型、不申请屏幕录制。动图用于解释行为，不是 XCUITest 的通过条件。像素回归和动图生成分别运行。

## 可选 CLI 联调

```sh
BUBBLE_TEST_PI="$(command -v pi)" BUBBLE_TEST_CODEX="$(command -v codex)" sh scripts/test.sh
BUBBLE_TEST_DSH="$(command -v dsh)" sh scripts/test.sh --filter DSHIntegrationTests
BUBBLE_TEST_DSH="$(command -v dsh)" \
  BUBBLE_TEST_TRAEX="$HOME/.dsh/profiles/desktop/node_modules/@bytedance-dev/dsh-provider-traex" \
  sh scripts/test.sh --filter TraexIntegrationTests
BUBBLE_TEST_MCODE="$(command -v mcode)" sh scripts/test.sh --filter MCodeIntegrationTests
```

只对所选 CLI 启用真实进程。用临时配置和回环／替身验证握手、会话导入和切换等行为，不更改生产配置；TraeX 的路径指向本机插件，使用测试网关而非日常模型。
