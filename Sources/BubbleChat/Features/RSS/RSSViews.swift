import SwiftUI
import BubbleDesktop
import RSSFeature

private final class FeedEditor: ObservableObject {
    @Published var address = ""
    @Published var workTimeZone = ""
}

struct RSSSettings: View {
    @ObservedObject var rss: RSSController
    @StateObject private var editor = FeedEditor()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard("RSS 订阅", symbol: "dot.radiowaves.left.and.right") {
                Toggle("检查订阅并主动推送摘要", isOn: Binding(get: { rss.options.enabled }, set: rss.setEnabled))
                Text("约每 30 分钟检查。首次只预览，不推送旧文章。新条目先排队，符合投递条件时交给当前 Agent 总结，自动推送最多每小时一次。")
                    .font(.caption).foregroundStyle(.secondary)
                deliverySettings
                HStack {
                    TextField("RSS 或 Atom 地址", text: $editor.address).onSubmit(add)
                    Button("添加", action: add).disabled(rss.busy || editor.address.isEmpty)
                }
                HStack {
                    Button("立即检查") { rss.checkNow() }
                    Button("现在总结") { rss.summarizeNow() }.help("立即总结待处理的新文章，跳过静默时段和空闲检查；可能消耗模型额度，不会重新抓取")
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
    private var deliverySettings: some View {
        let schedule = rss.options.deliverySchedule
        return VStack(alignment: .leading, spacing: 7) {
            Divider()
            Text("自动推送时段").font(.subheadline.weight(.semibold))
            Text("仅在屏幕解锁且最近 5 分钟有操作时推送。静默时只收集，不打扰。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Picker("静默开始", selection: hourBinding(\.quietStartHour)) {
                    ForEach(0..<24) { hour in Text(String(format: "%02d:00", hour)).tag(hour) }
                }
                Picker("静默结束", selection: hourBinding(\.quietEndHour)) {
                    ForEach(0..<24) { hour in Text(String(format: "%02d:00", hour)).tag(hour) }
                }
            }.fixedSize(horizontal: true, vertical: false)
            Text("按 \(schedule.timeZone().identifier) 计算；起止相同表示不设静默。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("工作时区（例如 Asia/Shanghai）", text: $editor.workTimeZone)
                    .onSubmit(saveTimeZone)
                Button("使用此时区", action: saveTimeZone)
                    .disabled(timeZoneInput.isEmpty || TimeZone(identifier: timeZoneInput) == nil || timeZoneInput == schedule.timeZoneID)
                Button("跟随系统") { setTimeZone(nil) }
                    .disabled(schedule.timeZoneID == nil)
            }
            if !timeZoneInput.isEmpty, TimeZone(identifier: timeZoneInput) == nil {
                Text("请输入有效的时区名称，例如 Asia/Shanghai。")
                    .font(.caption).foregroundStyle(.orange)
            }
            Divider()
        }
        .onAppear { editor.workTimeZone = schedule.timeZoneID ?? "" }
    }

    private var timeZoneInput: String { editor.workTimeZone.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func saveTimeZone() {
        let id = timeZoneInput
        guard !id.isEmpty, TimeZone(identifier: id) != nil else { return }
        setTimeZone(id)
    }
    private func setTimeZone(_ id: String?) {
        var schedule = rss.options.deliverySchedule
        schedule.timeZoneID = id
        rss.setDeliverySchedule(schedule)
        editor.workTimeZone = rss.options.deliverySchedule.timeZoneID ?? ""
    }
    private func hourBinding(_ key: WritableKeyPath<RSSDeliverySchedule, Int>) -> Binding<Int> {
        Binding(get: { min(23, max(0, rss.options.deliverySchedule[keyPath: key])) }, set: { hour in
            var schedule = rss.options.deliverySchedule
            schedule[keyPath: key] = hour
            rss.setDeliverySchedule(schedule)
        })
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
                    GlassScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            Text("当时的完整总结").font(.headline)
                            MarkdownMessage(source: digest.summary).equatable()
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
            GlassScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(rss.history) { entry in
                        Button { selection.id = entry.id } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(entry.deliveredAt.formatted(date: .abbreviated, time: .shortened)) · \(entry.count) 条更新")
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
