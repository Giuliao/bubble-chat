<script setup>
import { ref } from 'vue'

const ripplePreview = ref(null)

function replayRipple() {
  const image = ripplePreview.value?.querySelector('img')
  if (!image) return
  // A fresh URL restarts the animation even if the previous image is cached.
  const url = new URL(image.src)
  url.searchParams.set('replay', String(Date.now()))
  image.src = url.href
}
</script>

# 桌面气泡与外观

## 入口

打开「设置 → 桌面气泡 → 位置与打字」，点击底部「预览冒泡」可在本地试用。

## 入场涟漪

<div ref="ripplePreview">

![新气泡逐字显示「新消息到了，冒个泡。」，荡开两圈波纹后停稳](../assets/bubble-ripple.webp)

</div>

<button class="ripple-replay" type="button" @click="replayRipple">↻ 重播动图</button>

动图加载后播放一次，然后停在完整文字。可以点击「重播动图」再看一次。画面由应用使用的 AppKit 组件离屏渲染，背景为演示衬底，并非桌面录屏。

<style scoped>
.ripple-replay {
  border: 1px solid var(--vp-c-divider);
  border-radius: 6px;
  padding: 4px 12px;
  background: var(--vp-c-bg-soft);
  color: var(--vp-c-text-1);
  font-size: 14px;
}
.ripple-replay:hover {
  border-color: var(--vp-c-brand-1);
}
</style>

在「位置与打字」可调主屏幕六个位置、堆叠方向和打字速度（8–80 字/秒，默认 32）。「入场涟漪」默认开启：每段气泡首次进入可见队列时轻轻浮起，荡开两圈短暂波纹；流式追加、换行和重新排版不会重播，也不改变打字速度或停留时间。关闭该开关只取消涟漪；系统启用「减少动态效果」时不播放涟漪、打字和淡出。点「预览冒泡」可试用 Markdown 示例，不调用模型。设置自动保存到 `~/.config/bubble-chat/bubbles.json`。

## 排版、队列与 Markdown

AI 的新回复像 KeyCastr 那样在桌面显示为独立、半透明的桌面气泡。气泡不接收鼠标点击，不抢焦点；段落之间用空行分隔，句号、段内换行和长度都不会拆泡；代码块中的空行也保留。每段在同一个气泡里逐字显示，最后一个字显示后才计时淡出。超长段落在同一个气泡中跟随最新文字滚动。默认左上角向下排列，新段落从上一条下方 12 pt 处开始。所有段落共用一个透明浮窗；长文本增长时一起重新排版，正在淡出的气泡仍占原位。最多同时显示三条（包括淡出中的气泡），更多文字排队呈现；完整内容仍可在聊天窗口查看。恢复的历史消息不会重新冒泡。

Agent 回复的桌面气泡原生渲染 Markdown：支持标题、粗体、斜体、列表、引用、行内代码和围栏代码块。流式回复先等该段结束，再逐字显示格式化后的文本；多行代码独立成泡并保留代码内部的空行。链接仅显示带下划线的文字，不可点击；图片只显示替代文字。Markdown 表格作为一颗气泡，表头加粗、列对齐，单元格按可用宽度换行，不加载远程内容。语音转写和系统提示仍为纯文本。聊天窗口渲染规则见[聊天与会话](./chat.md)。

## 设置、主题与透明度

点击聊天窗口齿轮、菜单栏「设置…」或按 ⌘,，打开同一个可调整大小的设置窗口。左侧使用 macOS 原生纵向侧边栏，按功能分为文字与颜色、位置与打字、显示时间、主动提醒和 Agent 连接。右侧只显示选中分类；连接参数自动保存；自定义坐标仍需单独应用。「文字与颜色」和「显示时间」可调字号（16–36 pt）、换段延迟（0–5 秒）、停留时间（1–30 秒）、淡出时长（0–2 秒），并独立选择气泡背景色和文字色（都支持透明度）。换段延迟从同一条回复的上一段打完开始计时，不改变空行分段规则；停留结束才开始淡出。默认 24 pt、无换段延迟、停留 6 秒、淡出 0.22 秒；气泡配色默认跟随应用外观。

在「设置 → 外观」可选「跟随系统」「浅色」「深色」，默认跟随 macOS。聊天和设置窗口即时切换，桌面气泡默认跟随应用外观（浅色白底深字、深色黑底白字）。「文字与颜色 → 自定义气泡配色」可让气泡独立使用你选的背景和文字色；升级会保留已有的非默认配色，关闭自定义也不会丢失选色。

「设置 → 外观 → 强调色」可以分别设置浅色与深色模式的高亮颜色，默认蓝色，可以随时恢复默认。

「设置 → 外观」还可以分别调整聊天窗口与桌面气泡的背景不透明度（0–100%），并独立启用 macOS 原生毛玻璃。数值越低，底色越淡；启用毛玻璃时 0% 仍保留磨砂材质，100% 是纯色背景。透明度不会改变文字，点「默认」可恢复跟随主题或原来选定的气泡颜色透明度。系统启用「减少透明度」时使用不透明背景，不渲染毛玻璃，不会改动已保存的设置。

「文字与颜色」还可调节气泡内的字距（0–8 pt）、行距（0–24 pt）和文本最大宽度（自动，或手动设置 160–960 pt）。宽度不含气泡内边距；长段落自动换行，短段落按内容收窄，且宽度不会超过屏幕可用空间。旧设置保留原有排版。

## 实现与验证

`BubblePresenter` 驱动 `BubbleFeed`，`CaptionStack` 绘制文字、表格和涟漪。回归覆盖 `CaptionStackTests`、`BubbleAdjustmentTests` 和 `BubbleMarkdownTests`；动图导出和真实界面用例见[测试与构建](../engineering/testing.md)。
