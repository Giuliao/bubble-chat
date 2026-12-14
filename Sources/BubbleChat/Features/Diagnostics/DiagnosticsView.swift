import AppKit
import SwiftUI
import ChatCore

private final class DiagnosticSnapshot: ObservableObject { @Published var text = "" }

struct DiagnosticsView: View {
    let log: DiagnosticLog
    let testBubble, testAgent: () -> Void
    @StateObject private var snapshot = DiagnosticSnapshot()
    private var text: String { snapshot.text }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("主动消息诊断").font(.headline)
            Text("记录系统事件、跳过原因、Agent 请求和气泡显示结果。日志仅保存在本机，不含窗口标题、坐标或消息正文。")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("测试气泡") { testBubble(); refresh() }
                Button("测试当前 Agent（发送一次请求）") { testAgent(); refresh() }
                    .help("向已配置的模型发送固定测试文本，可能消耗模型额度。不发送你的操作或聊天内容。")
                Spacer()
                Button("刷新", action: refresh)
                Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([log.file]) }
            }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading) {
                        Text(verbatim: text.isEmpty ? "暂无记录" : text)
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 1).id("latest")
                    }.padding(8)
                }.background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    .onChange(of: text) { _ in scroll.scrollTo("latest", anchor: .bottom) }
            }
            Text("显示最近 200 行，点击「刷新」查看刚产生的结果。").font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(minWidth: 630, minHeight: 300).onAppear(perform: refresh)
    }
    private func refresh() { snapshot.text = log.tail() }
}
