import SwiftUI

struct ChatShortcutView: View {
    @ObservedObject var settings: ChatShortcutSettings

    var body: some View {
        SettingsCard("唤起聊天窗口", symbol: "keyboard") {
            Text(settings.active.map { "当前全局快捷键：\($0.label)" } ?? "未启用全局快捷键")
            HStack {
                Picker("修饰键", selection: $settings.draft.modifiers) {
                    ForEach(ChatShortcut.Modifiers.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("按键", selection: $settings.draft.keyCode) {
                    ForEach(ChatShortcut.keys, id: \.1) { key in Text(key.0).tag(key.1) }
                }
            }
            HStack {
                Button("应用快捷键") { settings.apply(settings.draft) }
                    .accessibilityIdentifier("settings.chatShortcut.apply")
                Button("停用") { settings.apply(nil) }
                    .disabled(settings.active == nil && settings.saved == nil && settings.problem == nil)
            }
            Text("在其他应用中也可唤起聊天；再次按下不会关闭。要收起聊天，按 ⌘W。")
                .font(.caption).foregroundStyle(.secondary)
            if let problem = settings.problem { Text(problem).font(.caption).foregroundStyle(.orange) }
        }
    }
}
