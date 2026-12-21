import SwiftUI
import ChatCore

struct AppIconPicker: View {
    @Binding var selection: AppIconStyle

    var body: some View {
        SettingsCard("应用图标", symbol: "app") {
            HStack(alignment: .top, spacing: 6) {
                ForEach(AppIconStyle.allCases, id: \.self) { style in
                    let selected = selection == style
                    Button {
                        if !selected { selection = style }
                    } label: {
                        AppIconChoiceLabel(style: style, selected: selected)
                    }
                    .buttonStyle(.plain)
                    .disabled(style.artwork == nil)
                    .accessibilityLabel(style.label)
                    .accessibilityValue(selected ? "已选中" : "未选中")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("settings.appIcon.\(style.rawValue)")
                }
            }
            Text("即时更换运行中的 Dock 图标，重启后保留。Finder 中的应用图标不变。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct AppIconChoiceLabel: View {
    let style: AppIconStyle
    let selected: Bool

    var body: some View {
        VStack(spacing: 8) {
            let tile = RoundedRectangle(cornerRadius: 12, style: .continuous)
            tile.fill(.background)
                .overlay {
                    if let icon = style.artwork {
                        Image(nsImage: icon).resizable().scaledToFit().padding(7)
                    }
                }
                .overlay {
                    if selected {
                        tile.strokeBorder(.tint, lineWidth: 2)
                    } else {
                        tile.strokeBorder(.secondary.opacity(0.28), lineWidth: 1)
                    }
                }
                .frame(width: 72, height: 72)
            HStack(spacing: 4) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette).foregroundStyle(.white, .tint)
                        .accessibilityHidden(true)
                }
                Text(style.label).foregroundStyle(selected ? .primary : .secondary)
            }
            .font(.callout).lineLimit(1).fixedSize()
        }
        // Keep the two columns stationary as the checkmark moves between their captions.
        .frame(minWidth: 94)
        .contentShape(Rectangle())
    }
}
