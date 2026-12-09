import SwiftUI
import ChatCore

struct SettingsCard<Content: View>: View {
    let title: String, symbol: String
    @ViewBuilder let content: Content
    init(_ title: String, symbol: String, @ViewBuilder content: () -> Content) { self.title = title; self.symbol = symbol; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: symbol).font(.headline).accessibilityAddTraits(.isHeader)
            Divider()
            content
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.secondary.opacity(0.18)))
    }
}

@MainActor final class ConnectionDraft: ObservableObject {
    @Published var path = ""
    @Published var model = ""
    @Published var profile = ""
    @Published var extensions = false
    @Published private(set) var message = ""
    @Published private(set) var isError = false
    private var saved: Configuration?
    private let root: URL
    init(root: URL) {
        self.root = root
        do { let c = try Configuration.prepare(at: root); saved = c; path = c.piPath ?? ""; model = c.model ?? ""; profile = c.piAgentDir ?? ""; extensions = c.loadPiExtensions == true }
        catch { message = error.localizedDescription; isError = true }
    }
    private var edited: Configuration? {
        guard var c = saved else { return nil }
        func optional(_ text: String) -> String? { let t = text.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
        c.piPath = optional(path); c.piAgentDir = optional(profile); c.model = optional(model)
        if (c.loadPiExtensions == true) != extensions { c.loadPiExtensions = extensions }
        return c
    }
    var canSave: Bool { saved != nil && edited != saved }
    func save() {
        guard let c = edited else { return }
        do {
            if let p = c.piPath {
                let s = (p as NSString).expandingTildeInPath; var dir: ObjCBool = false
                guard s.hasPrefix("/"), FileManager.default.fileExists(atPath: s, isDirectory: &dir), !dir.boolValue, FileManager.default.isExecutableFile(atPath: s) else { throw ChatFailure("pi 路径需指向可执行文件。") }
            }
            if let p = c.piAgentDir { var dir: ObjCBool = false; let s = (p as NSString).expandingTildeInPath
                guard s.hasPrefix("/"), FileManager.default.fileExists(atPath: s, isDirectory: &dir), dir.boolValue else { throw ChatFailure("配置目录不存在，请检查路径。") }
            }
            try c.saveConnection(at: root); saved = c; isError = false; message = "连接设置已保存，下次连接生效。"
        } catch { isError = true; message = error.localizedDescription }
    }
}

struct AllSettings: View {
    @ObservedObject var prefs: BubblePreferences
    let monitor: MonitorCoordinator
    @ObservedObject var connection: ConnectionDraft
    let preview, openFolder: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ScrollView(.vertical) {
                    let layout = proxy.size.width >= 820 ? AnyLayout(HStackLayout(alignment: .top, spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    layout {
                        BubbleSettings(prefs: prefs).frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 12) { MonitorSettings(monitor: monitor); piSection }.frame(maxWidth: .infinity)
                    }.padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            Divider()
            HStack { Button("打开配置目录", action: openFolder); Spacer(); Button("预览冒泡", action: preview).buttonStyle(.borderedProminent) }.padding(12)
        }.frame(minWidth: 430, minHeight: 340)
    }
    private var piSection: some View {
        SettingsCard("pi 连接", symbol: "terminal") {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow { Text("可执行文件"); TextField("自动查找 pi", text: $connection.path).accessibilityLabel("pi 可执行文件") }
                GridRow { Text("配置目录"); TextField("沿用 pi 的配置目录", text: $connection.profile).accessibilityLabel("pi 配置目录") }
                GridRow { Text("模型"); TextField("默认模型，或 provider/model", text: $connection.model).accessibilityLabel("pi 模型") }
            }
            Toggle("加载受信任的 pi 扩展", isOn: $connection.extensions).help("扩展可执行本机代码；默认关闭。")
            HStack { Text(connection.message.isEmpty ? "留空沿用默认值；保存后下次连接生效。" : connection.message).font(.caption).foregroundColor(connection.isError ? .orange : .secondary); Spacer(); Button("保存连接设置") { connection.save() }.disabled(!connection.canSave) }
        }
    }
}
