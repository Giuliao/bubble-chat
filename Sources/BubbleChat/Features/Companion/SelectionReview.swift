import CompanionFeature
import AppKit
import SwiftUI
import ChatCore

@MainActor final class SelectionReview: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var excerpt = ""
    @Published private(set) var result: String?
    @Published private(set) var sending = false
    private let advisor: BackgroundAgent
    private var window: NSWindow?
    private var request = UUID()
    init(chat: ChatSession) { advisor = chat.backgroundAgent() }

    func open(_ text: String) {
        clear(); excerpt = text
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 410),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "与 Bubble Chat 讨论选中文字"; w.isReleasedWhenClosed = false; w.delegate = self
            w.contentView = NSHostingView(rootView: SelectionReviewView(review: self)); w.contentMinSize = NSSize(width: 400, height: 320)
            w.center(); window = w
        }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
    func send() {
        guard !sending, !excerpt.isEmpty else { return }
        let token = UUID(); request = token; sending = true; result = nil
        let accepted = advisor.request(prompt: CompanionSpeech.selectionPrompt(excerpt), notifyOnCancel: true) { [weak self] text in
            guard let self, self.request == token else { return }
            self.sending = false; self.result = text ?? "当前后端未返回回复，或请求因后端切换而取消。"
        }
        if !accepted { sending = false; result = "当前后端暂不可用，请稍后重试。" }
    }
    func close() { window?.close() }
    func windowWillClose(_ notification: Notification) { clear() }
    private func clear() { request = UUID(); advisor.cancel(); sending = false; result = nil; excerpt = "" }
}

private struct SelectionReviewView: View {
    @ObservedObject var review: SelectionReview
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("确认分享", systemImage: "text.quote").font(.title2.bold())
            Text("只发送下方预览（最多 600 字符）给当前聊天后端。不附带应用名、窗口标题或聊天记录。").foregroundStyle(.secondary)
            ScrollView { Text(verbatim: review.excerpt).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                .frame(minHeight: 80).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("待发送选中文字")
            if let result = review.result {
                ScrollView { Text(verbatim: result).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(minHeight: 48, maxHeight: 100).accessibilityLabel("Agent 回复")
            }
            HStack {
                if review.sending { ProgressView().controlSize(.small); Text("正在请求 Agent…").foregroundStyle(.secondary) }
                Spacer(); Button("关闭") { review.close() }.keyboardShortcut(.cancelAction)
                Button("发送给当前 Agent") { review.send() }.buttonStyle(.borderedProminent).disabled(review.sending || review.excerpt.isEmpty)
            }
        }.padding(20).frame(minWidth: 400, minHeight: 320)
    }
}
