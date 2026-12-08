import SwiftUI
import ChatCore

private extension BubbleAnchor {
    var title: String { switch self { case .topLeft: return "左上"; case .topCenter: return "上方居中"; case .topRight: return "右上"; case .bottomLeft: return "左下"; case .bottomCenter: return "下方居中"; case .bottomRight: return "右下" } }
}

struct BubbleSettings: View {
    @ObservedObject var prefs: BubblePreferences
    let preview: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack(spacing: 12) {
                Image(systemName: "text.bubble.fill").font(.title).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) { Text("桌面气泡").font(.title2.bold()); Text("只显示 AI 的新回复，不会抢走输入焦点。").font(.callout).foregroundStyle(.secondary) }
            }
            Divider()
            LabeledContent("屏幕位置") {
                Picker("屏幕位置", selection: $prefs.value.anchor) { ForEach(BubbleAnchor.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 170)
            }
            LabeledContent("堆叠方向") { Picker("堆叠方向", selection: $prefs.value.flow) {
                Text("↑ 从下往上").tag(BubbleFlow.upward); Text("↓ 从上往下").tag(BubbleFlow.downward)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 215) }
            LabeledContent("打字速度") {
                Slider(value: $prefs.value.charactersPerSecond, in: 8...80, step: 1).frame(width: 130).accessibilityLabel("每秒字符数")
                Text("\(Int(prefs.value.charactersPerSecond)) 字/秒").monospacedDigit().frame(width: 65, alignment: .trailing)
            }
            LabeledContent("停留时间") {
                Slider(value: $prefs.value.seconds, in: 1...30, step: 1).frame(width: 145).accessibilityLabel("停留秒数")
                Text("\(Int(prefs.value.seconds)) 秒").monospacedDigit().frame(width: 46, alignment: .trailing)
            }
            LabeledContent("文字大小") {
                Slider(value: $prefs.value.fontSize, in: 16...36, step: 1).frame(width: 145).accessibilityLabel("文字大小")
                Text("\(Int(prefs.value.fontSize)) pt").monospacedDigit().frame(width: 46, alignment: .trailing)
            }
            Divider()
            HStack { Text(prefs.problem ?? "更改自动保存，立即生效。").font(.caption).foregroundStyle(.secondary); Spacer(); Button("预览冒泡", action: preview).buttonStyle(.borderedProminent) }
        }.padding(24).frame(width: 420)
    }
}
