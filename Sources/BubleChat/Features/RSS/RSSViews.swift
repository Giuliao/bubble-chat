import SwiftUI
import RSSFeature

private final class FeedEditor: ObservableObject { @Published var address = "" }

struct RSSSettings: View {
    @ObservedObject var rss: RSSController
    @StateObject private var editor = FeedEditor()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard("RSS 订阅", symbol: "dot.radiowaves.left.and.right") {
                Toggle("检查订阅并主动推送摘要", isOn: Binding(get: { rss.options.enabled }, set: rss.setEnabled))
                Text("约每 30 分钟检查，自动摘要最多每小时一次。首次检查只预览，不推送旧文章。新增条目的标题和部分正文会交给配置的 pi 模型总结。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("RSS 或 Atom 地址", text: $editor.address).onSubmit(add)
                    Button("添加", action: add).disabled(rss.busy || editor.address.isEmpty)
                }
                HStack {
                    Button("立即检查") { rss.checkNow() }
                    Button("现在总结") { rss.summarizeNow() }.help("总结待处理的新文章，可能消耗模型额度；不会重新抓取")
                    if rss.busy { ProgressView().controlSize(.small) }
                }.disabled(rss.busy || !rss.options.enabled || rss.options.feeds.isEmpty)
                if let problem = rss.problem { Text(problem).font(.caption).foregroundStyle(.orange) }
            }
            ForEach(rss.options.feeds) { feed in
                let status = rss.statuses[feed.id]
                SettingsCard(status.flatMap { $0.title.isEmpty ? nil : $0.title } ?? feed.url.host ?? "订阅源", symbol: "doc.text") {
                    Text(verbatim: feed.url.absoluteString).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    if let status {
                        if status.failed { Text("检查失败，将单独重试。").font(.caption).foregroundStyle(.orange) }
                        else if let checked = status.checked { Text("上次检查：\(checked.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary) }
                        ForEach(Array(status.preview.enumerated()), id: \.offset) { _, title in Text(verbatim: title).font(.caption).lineLimit(2) }
                    }
                    HStack {
                        Toggle("启用此订阅", isOn: Binding(get: { feed.enabled }, set: { rss.setFeed(feed.id, enabled: $0) }))
                        Spacer()
                        Button("取消订阅", role: .destructive) { rss.remove(feed.id) }
                    }.disabled(rss.busy)
                }
            }
        }
    }
    private func add() { if rss.add(editor.address) { editor.address = "" } }
}

private final class DigestSelection: ObservableObject {
    @Published var id: UUID?
    @Published var detail: RSSDigest?
    @Published var failed = false
}

struct RSSHistoryView: View {
    @ObservedObject var rss: RSSController
    @StateObject private var selection = DigestSelection()
    var body: some View {
        if let id = selection.id {
            VStack(alignment: .leading, spacing: 6) {
                Button { selection.id = nil; selection.detail = nil } label: { Label("返回 RSS 历史", systemImage: "chevron.left") }
                if let digest = selection.detail, digest.id == id {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            Text("当时的完整总结").font(.headline)
                            Text(verbatim: digest.summary).textSelection(.enabled)
                            Divider()
                            Text("本批 \(digest.articles.count) 条更新").font(.headline)
                            ForEach(digest.articles) { article in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(verbatim: article.title).font(.headline).textSelection(.enabled)
                                    Text(article.source + (article.published.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                                        .font(.caption).foregroundStyle(.secondary)
                                    if !article.body.isEmpty {
                                        Text((article.isFullText ? "订阅源正文" : "订阅源摘要") + (article.truncated ? "（已达保存上限）" : ""))
                                            .font(.caption).foregroundStyle(.secondary)
                                        Text(verbatim: article.body).textSelection(.enabled)
                                    } else { Text("订阅源仅提供标题").font(.caption).foregroundStyle(.secondary) }
                                    if let url = article.url { Link("打开原文", destination: url) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Divider()
                            }
                        }.padding(.vertical, 5)
                    }
                } else if selection.failed { Text("无法读取这条 RSS 推送。") }
                else { ProgressView().controlSize(.small) }
            }.padding(12).task(id: id) {
                selection.failed = false
                let value = try? await rss.detail(id)
                guard !Task.isCancelled, selection.id == id else { return }
                selection.detail = value; selection.failed = value == nil
            }
        } else if rss.history.isEmpty {
            Text("还没有 RSS 推送。可在设置中添加订阅。").font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(rss.history) { entry in
                        Button { selection.id = entry.id } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(entry.created.formatted(date: .abbreviated, time: .shortened)) · \(entry.count) 条更新")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(verbatim: entry.headline).lineLimit(2)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(9)
                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                    }
                }.padding(12)
            }
        }
    }
}
