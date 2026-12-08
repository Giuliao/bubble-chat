import SwiftUI
import AppKit
import ChatCore

private extension BubbleAnchor {
    var title: String { switch self { case .topLeft: return "左上"; case .topCenter: return "上方居中"; case .topRight: return "右上"; case .bottomLeft: return "左下"; case .bottomCenter: return "下方居中"; case .bottomRight: return "右下" } }
}

extension BubbleColor {
    var native: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

struct BubbleSettings: View {
    @ObservedObject var prefs: BubblePreferences
    let preview: () -> Void

    private func color(_ key: WritableKeyPath<BubbleOptions, BubbleColor>) -> Binding<Color> {
        Binding(get: { Color(nsColor: prefs.value[keyPath: key].native) }, set: { selected in
            guard let c = NSColor(selected).usingColorSpace(.sRGB) else { return }
            prefs.value[keyPath: key] = BubbleColor(c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("桌面气泡", systemImage: "text.bubble.fill").font(.title2.bold())
            TabView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                    adjustment("文字大小", "每个气泡的字号", $prefs.value.fontSize, in: 16...36, step: 1, display: points(prefs.value.fontSize), ends: ("小", "大"))
                    adjustment("字距", "字符之间的额外间距", $prefs.value.letterSpacing, in: BubbleOptions.letterSpacingRange, step: 0.5, display: points(prefs.value.letterSpacing), ends: ("紧凑", "宽松"))
                    adjustment("行距", "同段文字的行间距", $prefs.value.lineSpacing, in: BubbleOptions.lineSpacingRange, step: 1, display: points(prefs.value.lineSpacing), ends: ("紧凑", "宽松"))
                    Toggle("自定义文本最大宽度", isOn: Binding(get: { prefs.value.maxTextWidth != nil }, set: { enabled in
                        prefs.value.maxTextWidth = enabled ? BubbleOptions.defaultCustomTextWidth : nil
                    }))
                    if let width = prefs.value.maxTextWidth {
                        adjustment("文本最大宽度", "不含气泡内边距", Binding(get: { prefs.value.maxTextWidth ?? BubbleOptions.defaultCustomTextWidth }, set: { prefs.value.maxTextWidth = $0 }), in: BubbleOptions.textWidthRange, step: 10, display: points(width), ends: ("窄", "宽"))
                    }
                    Divider()
                    adjustment("换段延迟", "上一段打完到下一段出现", $prefs.value.paragraphDelay, in: 0...5, step: 0.1, display: seconds(prefs.value.paragraphDelay), ends: ("立即", "长"))
                    adjustment("停留时间", "整段显示后停留多久", $prefs.value.seconds, in: 1...30, step: 1, display: "\(Int(prefs.value.seconds)) 秒", ends: ("短", "长"))
                    adjustment("淡出时长", "从开始变淡到消失", $prefs.value.fadeDuration, in: 0...2, step: 0.02, display: seconds(prefs.value.fadeDuration), ends: ("立即", "缓慢"))
                    Divider()
                    HStack(spacing: 28) {
                        ColorPicker("气泡背景色", selection: color(\.bezelColor), supportsOpacity: true)
                        ColorPicker("文字颜色", selection: color(\.textColor), supportsOpacity: true)
                    }
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                }.tabItem { Text("外观与时间") }
                VStack(alignment: .leading, spacing: 22) {
                    LabeledContent("屏幕位置") { Picker("屏幕位置", selection: $prefs.value.anchor) { ForEach(BubbleAnchor.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 155) }
                    LabeledContent("堆叠方向") { Picker("堆叠方向", selection: $prefs.value.flow) { Text("↑ 从下往上").tag(BubbleFlow.upward); Text("↓ 从上往下").tag(BubbleFlow.downward) }.labelsHidden().pickerStyle(.segmented).frame(width: 205) }
                    adjustment("打字速度", "每秒显示的字符数", $prefs.value.charactersPerSecond, in: 8...80, step: 1, display: "\(Int(prefs.value.charactersPerSecond)) 字/秒", ends: ("慢", "快"))
                    Spacer()
                }.padding(18).tabItem { Text("位置与打字") }
            }.frame(height: 340)
            HStack { Text(prefs.problem ?? "更改自动保存，立即生效。").font(.caption).foregroundStyle(.secondary); Spacer(); Button("预览冒泡", action: preview).buttonStyle(.borderedProminent) }
        }.padding(20).frame(width: 480)
    }
    private func points(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) + " pt" }
    private func seconds(_ value: Double) -> String { value == 0 ? "立即" : value.formatted(.number.precision(.fractionLength(0...2))) + " 秒" }
    private func adjustment(_ title: String, _ subtitle: String, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double, display: String, ends: (String, String)) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .trailing, spacing: 3) { Text(title).fontWeight(.medium); Text(subtitle).font(.caption).foregroundStyle(.secondary) }.frame(width: 138, alignment: .trailing)
            VStack(spacing: 2) {
                Slider(value: value, in: range, step: step).accessibilityLabel(title).accessibilityValue(display)
                HStack { Text(ends.0); Spacer(); Text(display).monospacedDigit(); Spacer(); Text(ends.1) }.font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
