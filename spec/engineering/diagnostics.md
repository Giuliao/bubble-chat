# 本地数据与诊断

## 本地数据

应用配置在 `~/.config/bubble-chat/`。`app.json` 存 Agent 连接，`agent-selection.json` 存已选后端，`active-session.json` 指向活跃会话，`transcripts/` 存统一聊天记录，`activity-history.json` 存独立推送索引。功能数据细节见[功能索引](../index.md)。配置、历史、日志和凭据不能提交或作为站点素材。

## 诊断入口与事件

菜单栏图标 →「诊断日志…」，或设置底部 →「诊断日志」。看最近 200 行，点「刷新」更新。「测试气泡」不联网；「测试当前 Agent」向配置的模型发一条固定测试请求，可能消耗额度。自检不会写入主动消息历史，也不改变随口聊的随机概率或冷却。

日志记录启动版本、辅助功能授权/订阅、随口聊的触发/跳过/取消、独立 Agent 请求结果、历史保存和气泡面板状态。用同一个 `id` 串起一条消息：`random_draw` 是未抽中，`budget_spent` 是当天额度用完，`budget_paced` 是当天额度未用完但时钟尚未释放下一次，`budget_refunded` 是请求未得到回复、退回当次名额，`context_restored` 表示等待期间切到菜单栏或本应用、已回落到原应用，`canceled` 会附原因，`weak_context` 是没有具体线索、没发请求，`model_skip` 是模型主动选择不回复，`reply_filtered` 表示收到回复但被本地规则拦截，`history=saved` 表示落盘，`panel_visible` 表示 AppKit 报告面板可见（不保证肉眼已看到）。CPU 日志只记录状态变化和排行有无结果，不写排行内容；天气记录查询结果。打开日志不触发额外采样或页面访问。

## 日志边界与验证

日志仅保存在本机 `~/.config/bubble-chat/diagnostics.log`，每份最多 256 KiB，轮转保留上一份 `diagnostics.previous.log`。不写入应用名称、窗口标题、选中文字、聊天正文、坐标、密钥或原始模型错误。升级前没有这条诊断链路，无法回溯旧版为何未触发。

实现：`DiagnosticLog`、`DiagnosticsView`；回归见 `DiagnosticsTests`。
