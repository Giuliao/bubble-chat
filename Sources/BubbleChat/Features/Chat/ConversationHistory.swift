import SwiftUI
import ChatCore

private final class HistoryState: ObservableObject {
    @Published var conversations: [SavedConversation] = []
    @Published var selected: SavedConversation?
    @Published var preview: [ChatLine] = []
    @Published var problem: String?
    @Published var deletionProblem: String?
    @Published var loading = true
}

struct ConversationHistory: View {
    @ObservedObject var chat: ChatSession
    let accent: Color
    let dismiss: () -> Void
    @StateObject private var state = HistoryState()
    private var conversations: [SavedConversation] { state.conversations }
    private var selected: SavedConversation? { get { state.selected } nonmutating set { state.selected = newValue } }
    private var preview: [ChatLine] { get { state.preview } nonmutating set { state.preview = newValue } }
    private var problem: String? { get { state.problem } nonmutating set { state.problem = newValue } }
    private var loading: Bool { get { state.loading } nonmutating set { state.loading = newValue } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("历史会话").font(.headline)
                Spacer()
                Button("新对话") { chat.newSession(); dismiss() }
                    .disabled(!chat.canChangeSession)
                    .help("开启新的上下文，不删除旧会话")
            }
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(conversations) { entry in
                            Button { selected = entry } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    if entry.file == chat.currentSessionFile { Text("当前会话").font(.caption.bold()) }
                                    Text(entry.updatedAt, format: .dateTime.month().day().hour().minute())
                                        .font(.callout)
                                    Text(entry.updatedAt, format: .dateTime.year()).font(.caption2).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                    .background(selected == entry ? accent.opacity(0.16) : .clear,
                                                in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(width: 135).accessibilityLabel("历史会话列表")
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("只读预览").font(.caption).foregroundStyle(.secondary)
                    if let problem {
                        Text(problem).font(.callout).foregroundStyle(.orange)
                    } else if loading {
                        ProgressView().controlSize(.small)
                    } else if selected == nil {
                        Text("暂无已保存的会话。").font(.callout).foregroundStyle(.secondary)
                    } else if preview.isEmpty {
                        Text("这个会话还没有消息。").font(.callout).foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 10) {
                                ForEach(preview) { line in
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                                            Text(line.source?.label ?? (line.role == "user" ? "你" : line.agentDisplayName ?? "PI"))
                                                .font(.caption2.bold()).foregroundStyle(.secondary)
                                            if let date = line.sentAt { MessageTimestamp(date: date) }
                                        }
                                        if let quote = line.quote { Text(verbatim: quote).font(.caption).foregroundStyle(.secondary) }
                                        MarkdownMessage(source: line.text).equatable()
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.id(selected?.id)
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            HStack {
                Button(role: .destructive) { trashSelected() } label: {
                    Label("移到废纸篓", systemImage: "trash")
                }.disabled(selected.map { !chat.canTrashHistory($0) } ?? true)
                    .help("仅删除选中的历史会话；当前会话需要先切走")
                Spacer()
                if selected?.file == chat.currentSessionFile, selected != nil {
                    Text("当前会话需先切走才能删除").font(.caption).foregroundStyle(.secondary)
                }
                Button("继续此会话") {
                    if let selected { chat.resume(selected); dismiss() }
                }.buttonStyle(.borderedProminent)
                    .disabled(!chat.canChangeSession || loading || problem != nil || selected == nil || selected?.file == chat.currentSessionFile)
            }
            if let deletionProblem = state.deletionProblem {
                Text(deletionProblem).font(.caption).foregroundStyle(.orange)
            }
        }.padding(14).frame(width: 495, height: 345)
        .task {
            let archive = chat.archive
            do {
                state.conversations = try await Task.detached { try archive.list() }.value
                selected = conversations.first { $0.file == chat.currentSessionFile } ?? conversations.first
                if selected == nil { loading = false }
            } catch { problem = "无法读取历史会话。"; loading = false }
        }
        .task(id: selected) {
            guard let selection = selected else { return }
            preview = []; problem = nil; loading = true
            let archive = chat.archive
            do {
                let lines = try await Task.detached { try archive.preview(selection) }.value
                guard !Task.isCancelled, selected == selection else { return }
                preview = lines; loading = false
            } catch {
                guard !Task.isCancelled, selected == selection else { return }
                problem = "无法预览这个会话。"; loading = false
            }
        }
    }

    private func trashSelected() {
        guard let target = selected, chat.canTrashHistory(target) else { return }
        state.deletionProblem = nil
        do {
            try chat.trashHistory(target)
            state.conversations.removeAll { $0.file == target.file }
            preview = []; problem = nil; loading = !conversations.isEmpty
            selected = conversations.first { $0.file == chat.currentSessionFile } ?? conversations.first
        } catch {
            state.deletionProblem = "未能移到废纸篓：\(error.localizedDescription)"
        }
    }
}
