import SwiftUI
import AppKit
import ChatCore

private extension BubbleAnchor {
    var title: String { switch self { case .topLeft: return "左上"; case .topCenter: return "上方居中"; case .topRight: return "右上"; case .bottomLeft: return "左下"; case .bottomCenter: return "下方居中"; case .bottomRight: return "右下" } }
}

private extension BubbleFollowCorner {
    var title: String {
        switch self {
        case .topLeft: return "左上"
        case .topRight: return "右上"
        case .bottomLeft: return "左下"
        case .bottomRight: return "右下"
        }
    }
}

private extension BubblePlacement {
    var title: String {
        switch self {
        case .fixed: return "固定屏幕位置"
        case .focusedWindow: return "跟随当前窗口"
        case .focusedElement: return "跟随焦点元素"
        }
    }
}

extension BubbleColor {
    var native: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

/// One detail page at a time; settings bindings remain shared across the sidebar.
struct BubbleSettings: View {
    let page: SettingsPage
    @ObservedObject var prefs: BubblePreferences
    private func color(_ key: WritableKeyPath<BubbleOptions, BubbleColor>) -> Binding<Color> {
        Binding(get: { Color(nsColor: prefs.value[keyPath: key].native) }, set: { selected in
            guard let c = NSColor(selected).usingColorSpace(.sRGB) else { return }
            prefs.value[keyPath: key] = BubbleColor(c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch page {
            case .appearance:
            SettingsCard("文字与颜色", symbol: "textformat") {
                adjustment("文字大小", $prefs.value.fontSize, in: 16...36, step: 1, unit: "pt")
                adjustment("字距", $prefs.value.letterSpacing, in: BubbleOptions.letterSpacingRange, step: 0.5, unit: "pt")
                adjustment("行距", $prefs.value.lineSpacing, in: BubbleOptions.lineSpacingRange, step: 1, unit: "pt")
                Toggle("自定义文本最大宽度", isOn: Binding(get: { prefs.value.maxTextWidth != nil }, set: { enabled in
                    prefs.value.maxTextWidth = enabled ? BubbleOptions.defaultCustomTextWidth : nil
                }))
                adjustment("文本最大宽度", Binding(get: { prefs.value.maxTextWidth ?? BubbleOptions.defaultCustomTextWidth }, set: { prefs.value.maxTextWidth = $0 }), in: BubbleOptions.textWidthRange, step: 10, unit: "pt", automatic: prefs.value.maxTextWidth == nil).disabled(prefs.value.maxTextWidth == nil)
                Toggle("自定义气泡配色", isOn: $prefs.value.customBubbleColors)
                    .help("关闭时气泡跟随应用主题，已选的颜色会保留。")
                if prefs.value.customBubbleColors {
                    HStack { ColorPicker("背景色", selection: color(\.bezelColor), supportsOpacity: true); Spacer(); ColorPicker("文字颜色", selection: color(\.textColor), supportsOpacity: true) }
                    if prefs.value.bubbleBackgroundOpacity != nil {
                        Text("「外观」里指定的气泡背景不透明度优先；点「默认」可恢复这里选的透明度。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("气泡颜色跟随应用主题。").font(.caption).foregroundStyle(.secondary)
                }
            }
            case .placement:
            SettingsCard("位置与打字", symbol: "rectangle.3.group") {
                LabeledContent("出现位置") {
                    Picker("出现位置", selection: $prefs.value.placement) {
                        ForEach(BubblePlacement.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 155)
                    .accessibilityIdentifier("settings.bubble.placementMode")
                }
                .help("跟随模式会贴近当前前台窗口或键盘焦点元素。需要辅助功能权限，读取失败时回到固定位置。")
                if prefs.value.placement == .fixed {
                    LabeledContent("屏幕位置") { Picker("屏幕位置", selection: $prefs.value.anchor) { ForEach(BubbleAnchor.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(maxWidth: 155) }
                } else {
                    LabeledContent("跟随角落") {
                        Picker("跟随角落", selection: $prefs.value.followCorner) {
                            ForEach(BubbleFollowCorner.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 155)
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("settings.bubble.followCorner")
                    }
                    .help("优先贴在所选角落外侧，四周放不下时才放到目标内侧。两种跟随模式共用此设置。")
                    if prefs.value.placement == .focusedElement {
                        Toggle("气泡显示期间保持位置", isOn: $prefs.value.holdFocusWhileVisible)
                            .accessibilityIdentifier("settings.bubble.holdFocusWhileVisible")
                        Text("所有气泡消失后，下一颗才跟随新焦点。关闭后，已显示的气泡也会随焦点移动。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("仅在气泡显示时读取目标位置；不读取标题或内容。未授权辅助功能时使用固定屏幕位置。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("打开辅助功能设置…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                LabeledContent("堆叠方向") { Picker("堆叠方向", selection: $prefs.value.flow) { Text("↑ 向上").tag(BubbleFlow.upward); Text("↓ 向下").tag(BubbleFlow.downward) }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 155) }
                adjustment("打字速度", $prefs.value.charactersPerSecond, in: 8...80, step: 1, unit: "字/秒")
                Toggle("首泡横线展开", isOn: $prefs.value.lineRevealOnArrival)
                    .accessibilityIdentifier("settings.bubble.lineReveal")
                    .help("第一颗气泡先画出横线，再展开并开始打字。")
                Toggle("入场涟漪", isOn: $prefs.value.rippleOnArrival)
                    .accessibilityIdentifier("settings.bubble.arrivalRipple")
                    .help("其他气泡延续原有的浮起和涟漪效果。")
            }
            case .timing:
            SettingsCard("显示时间", symbol: "timer") {
                adjustment("换段延迟", $prefs.value.paragraphDelay, in: 0...5, step: 0.1, unit: "秒").help("上一段打完到下一段开始的间隔")
                adjustment("停留时间", $prefs.value.seconds, in: 1...30, step: 1, unit: "秒").help("整段打完后停留多久")
                adjustment("淡出时长", $prefs.value.fadeDuration, in: 0...2, step: 0.02, unit: "秒").help("从开始变淡到消失的时间")
            }
            case .theme, .shortcuts, .voice, .monitors, .companion, .rss, .connection, .updates: EmptyView()
            }
            if let error = prefs.problem { Text(error).font(.caption).foregroundColor(.orange) }
        }
    }
    private func adjustment(_ title: String, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double, unit: String, automatic: Bool = false) -> some View {
        let label = automatic ? "自动" : value.wrappedValue.formatted(.number.precision(.fractionLength(0...2))) + " " + unit
        return HStack(spacing: 8) {
            Text(title).frame(width: 80, alignment: .leading)
            Slider(value: value, in: range, step: step).accessibilityLabel(title).accessibilityValue(label)
            Text(label).monospacedDigit().foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
        }
    }
}
