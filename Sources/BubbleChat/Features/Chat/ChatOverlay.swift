import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ChatCore
import BubbleDesktop

private struct ChatGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> FrostedBackdrop {
        let effect = FrostedBackdrop(); effect.roundCorners(18); return effect
    }
    func updateNSView(_ view: FrostedBackdrop, context: Context) {}
}

private enum ChatStatusIndicator {
    static func color(for phase: ChatSession.Phase) -> Color {
        switch phase {
        case .ready: return Color(nsColor: .systemGreen)
        case .offline: return Color(nsColor: .systemRed)
        case .connecting, .generating, .stopping: return Color(nsColor: .systemOrange)
        }
    }
}


private struct ResizeArc: Shape {
    func path(in rect: CGRect) -> Path {
        // A short, concentric stroke just inside the panel's rounded corner.
        let radius = min(rect.width, rect.height) * 0.57
        let center = CGPoint(x: rect.maxX - radius - 4, y: rect.maxY - radius - 4)
        var path = Path()
        path.addArc(center: center, radius: radius, startAngle: .degrees(15), endAngle: .degrees(75), clockwise: false)
        return path
    }
}

// A dedicated handle keeps resizing separate from the title strip's move gesture.
private struct ResizeGrip: NSViewRepresentable {
    final class Handle: NSView {
        private var origin: (pointer: CGPoint, frame: CGRect)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
        override func mouseDown(with event: NSEvent) {
            guard let window, event.clickCount == 1 else { return }
            origin = (window.convertPoint(toScreen: event.locationInWindow), window.frame)
        }
        override func mouseDragged(with event: NSEvent) {
            guard let window, let origin else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            let delta = CGPoint(x: pointer.x - origin.pointer.x, y: pointer.y - origin.pointer.y)
            window.setFrame(ChatWindowSizing.bottomRightFrame(from: origin.frame, delta: delta), display: true)
        }
        override func mouseUp(with event: NSEvent) { origin = nil }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

final class Composer: ObservableObject {
    struct Draft {
        var text: String
        var quote: ActivityMessage?
        var attachments: [ChatAttachment]
    }

    @Published var text = ""
    @Published var attachments: [ChatAttachment] = []
    @Published var inputFocused = false
    @Published var mentionLocation: Int?
    @Published var dropTargeted = false
    @Published var focusRequest = 0
    @Published var attachmentError: String?
    @Published var showingActivity = false
    @Published var showingRSS = false
    @Published var replyingTo: ActivityMessage?
    @Published var showingSessions = false
    @Published var showReasoning = false
    @Published var guideHover: Int?
    var browsingFromGuide = false
    @Published var reveal: UnreadMessage?
    @Published var revealingUnread = false
    @Published var revealedKey: String?
    var pinsUnreadPosition = false
    private var activeFile: URL?
    private var drafts: [URL: Draft] = [:]
    private var root: URL?
    private var history = ReferenceHistory()
    var maxAttachmentCount: Int { 20 }
    var referenceDirectory: URL? { history.searchDirectory.map { URL(fileURLWithPath: $0) } }
    var referenceHistorySnapshot: ReferenceHistory { history }

    func configure(root: URL) {
        guard self.root == nil else { return }
        self.root = root
        history = ReferenceHistory.load(root: root)
    }

    func useSession(_ file: URL?) {
        guard file != activeFile else { return }
        if let activeFile {
            if text.isEmpty && replyingTo == nil && attachments.isEmpty { drafts.removeValue(forKey: activeFile) }
            else { drafts[activeFile] = Draft(text: text, quote: replyingTo, attachments: attachments) }
        }
        activeFile = file
        guideHover = nil; browsingFromGuide = false
        mentionLocation = nil; dropTargeted = false; attachmentError = nil
        let draft = file.flatMap { drafts[$0] }
        text = draft?.text ?? ""; replyingTo = draft?.quote; attachments = draft?.attachments ?? []
    }

    func requestFocus() {
        inputFocused = true
        focusRequest += 1
    }

    func clearAfterSend() {
        text = ""; attachments = []; replyingTo = nil
        mentionLocation = nil; dropTargeted = false; attachmentError = nil
    }

    func addReferences(_ items: [ChatAttachment], updateSearchDirectory: Bool = true) {
        guard !items.isEmpty else { return }
        var updated = attachments
        var accepted: [ChatAttachment] = []
        for item in items where !updated.contains(where: { $0.path == item.path }) {
            guard updated.count < maxAttachmentCount else {
                attachmentError = "最多附加 \(maxAttachmentCount) 个文件或图片。"
                break
            }
            updated.append(item)
            accepted.append(item)
        }
        guard !accepted.isEmpty else { return }
        attachments = updated
        attachmentError = nil
        history.record(accepted, updateSearchDirectory: updateSearchDirectory)
        if let root { try? history.save(root: root) }
    }

    func removeAttachment(_ item: ChatAttachment) {
        attachments.removeAll { $0.path == item.path }
        attachmentError = nil
    }

    func addFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        addReferences(urls.map { ChatAttachment(url: $0) })
        requestFocus()
    }

    func addImageData(_ data: Data, suggestedName: String? = nil) {
        guard let root else { return }
        guard let png = Self.pngData(from: data) else {
            attachmentError = "无法识别这张图片，未添加。"
            return
        }
        do {
            let original = (suggestedName ?? "image.png") as NSString
            let base = original.deletingPathExtension
            let name = (base.isEmpty ? "image" : base) + ".png"
            let item = try AttachmentStore(root: root).storeImage(png, filename: name)
            addReferences([item])
            attachmentError = nil
            requestFocus()
        } catch {
            attachmentError = error.localizedDescription
        }
    }

    static func pngData(from data: Data) -> Data? {
        if let bitmap = NSBitmapImageRep(data: data),
           let png = bitmap.representation(using: .png, properties: [:]) { return png }
        guard let image = NSImage(data: data), let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    func beginMention(at location: Int) {
        guard mentionLocation == nil else { return }
        mentionLocation = location
    }

    func cancelMention() {
        mentionLocation = nil
        requestFocus()
    }

    func chooseReference(_ item: ChatAttachment) {
        addReferences([item], updateSearchDirectory: false)
        removeMentionMarker()
        mentionLocation = nil
        requestFocus()
    }

    func chooseReferences(_ items: [ChatAttachment]) {
        addReferences(items)
        removeMentionMarker()
        mentionLocation = nil
        requestFocus()
    }

    private func removeMentionMarker() {
        guard let location = mentionLocation else { return }
        let ns = text as NSString
        guard location >= 0, location < ns.length, ns.character(at: location) == 0x40 else { return }
        text = ns.replacingCharacters(in: NSRange(location: location, length: 1), with: "")
    }

    func insertQuote(_ selection: String) {
        text = ComposerText.insertingQuote(selection, into: text)
        requestFocus()
    }

    @discardableResult
    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        let supported = providers.contains {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        }
        guard supported else { return false }
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                    let url: URL?
                    if let value = item as? URL { url = value }
                    else if let value = item as? Data { url = URL(dataRepresentation: value, relativeTo: nil) }
                    else if let value = item as? String { url = URL(string: value) }
                    else { url = nil }
                    guard let url else { return }
                    DispatchQueue.main.async { self?.addFiles([url]) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                let name = provider.suggestedName
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                    guard let data else { return }
                    DispatchQueue.main.async { self?.addImageData(data, suggestedName: name) }
                }
            }
        }
        return true
    }
}

private struct UnreadEndAnchor: PreferenceKey {
    struct Target {
        let key: String
        let point: Anchor<CGPoint>
    }
    static var defaultValue: Target? { nil }
    static func reduce(value: inout Target?, nextValue: () -> Target?) {
        if let next = nextValue() { value = next }
    }
}

/// Measure only the marked row against the actual scroll viewport, not LazyVStack's preloaded rows.
private struct UnreadBrowseCompletion: ViewModifier {
    @ObservedObject var composer: Composer
    @Environment(\.controlActiveState) private var activeState

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(UnreadEndAnchor.self) { target in
            GeometryReader { viewport in
                let visibleKey = target.flatMap { marker in
                    activeState == .key && UnreadViewport.containsEnd(viewport[marker.point].y, height: viewport.size.height)
                        ? marker.key : nil
                }
                Color.clear.task(id: visibleKey) { @MainActor in
                    guard let visibleKey else { return }
                    do { try await Task.sleep(for: .milliseconds(1250)) }
                    catch { return }
                    guard !Task.isCancelled, composer.revealedKey == visibleKey else { return }
                    composer.revealedKey = nil
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct ChatOverlay: View {
    @ObservedObject var chat: ChatSession
    @ObservedObject var activity: ActivityHistory
    @ObservedObject var prefs: BubblePreferences
    @ObservedObject var composer: Composer
    let didReveal: (UnreadMessage) -> Void
    let rssHistory: () -> AnyView
    let settings: () -> Void
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var backgroundOpacity: Double { prefs.value.chatOpacity(dark: scheme == .dark, reduceTransparency: reduceTransparency) }
    private var accent: Color { Color(nsColor: prefs.value.accent(dark: scheme == .dark).native) }
    private var panelColor: Color { scheme == .dark ? Color(white: 0.075) : Color(white: 0.99) }
    private var warning: Color { scheme == .dark ? .orange : Color(red: 0.55, green: 0.25, blue: 0.00) }
    private var status: String {
        switch chat.phase { case .offline: return "未连接"; case .connecting: return "正在连接"; case .ready: return "已就绪"; case .generating: return chat.progress; case .stopping: return "正在停止" }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: BubbleMark.template).renderingMode(.template).foregroundStyle(accent).accessibilityHidden(true)
                Text("Bubble Chat").font(.system(size: 14, weight: .semibold, design: .rounded))
                Circle().fill(ChatStatusIndicator.color(for: chat.phase)).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(status).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                Spacer(minLength: 8)
                titleActions
            }.padding(.leading, 16).frame(height: ChatWindowSizing.titleHeight)
            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
            if let request = chat.approval {
                AgentApprovalCard(request: request) { allow in chat.answerApproval(request.id, allow: allow) }
            }
            messageTabs
            if composer.showingActivity {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Button("全部") { composer.showingRSS = false }
                            .foregroundStyle(composer.showingRSS ? Color.secondary : accent)
                            .accessibilityAddTraits(composer.showingRSS ? [] : .isSelected)
                        Button("RSS") { composer.showingRSS = true }
                            .foregroundStyle(composer.showingRSS ? accent : Color.secondary)
                            .accessibilityAddTraits(composer.showingRSS ? .isSelected : [])
                        Spacer()
                    }.buttonStyle(.plain).font(.caption.weight(.semibold)).padding(.horizontal, 20).padding(.vertical, 4)
                    if composer.showingRSS { rssHistory() } else { activityPage }
                }
            } else {
                conversationPage
            }
        }
        .foregroundStyle(.primary)
        .tint(accent)
        .background {
            ZStack {
                if prefs.value.chatFrostedGlass && !reduceTransparency && backgroundOpacity < 1 {
                    ChatGlass().allowsHitTesting(false).accessibilityHidden(true)
                }
                RoundedRectangle(cornerRadius: 18).fill(panelColor.opacity(backgroundOpacity))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.13), lineWidth: 1).allowsHitTesting(false))
        .overlay(alignment: .bottomTrailing) {
            ResizeArc()
                .stroke(Color.primary.opacity(0.62), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
                .overlay {
                    ResizeGrip().help("拖动以调整窗口大小").accessibilityLabel("调整窗口大小")
                }
        }
        .onAppear { composer.configure(root: chat.root); composer.useSession(chat.currentSessionFile) }
        .onChange(of: chat.currentSessionFile) { composer.useSession($0) }
        .onDrop(of: [UTType.fileURL.identifier, UTType.image.identifier], isTargeted: $composer.dropTargeted) { providers in
            composer.acceptDrop(providers)
        }
    }

    private var titleActions: some View {
        HStack(spacing: 4) {
            Button(action: settings) { titleIcon("gearshape") }.help("设置").accessibilityLabel("设置")
            Button { composer.showingSessions.toggle() } label: { titleIcon("clock.arrow.circlepath") }
                .help("会话：查看历史或开启新对话").accessibilityLabel("会话")
                .popover(isPresented: $composer.showingSessions, arrowEdge: .top) {
                    ConversationHistory(chat: chat, accent: accent) {
                        composer.showingSessions = false; composer.showingActivity = false
                        composer.pinsUnreadPosition = false; composer.revealedKey = nil
                    }
                }
            Button(action: close) { titleIcon("xmark") }.help("关闭聊天窗口 (⌘W)").accessibilityLabel("关闭聊天窗口")
        }.buttonStyle(.plain)
            .frame(width: ChatWindowSizing.titleActionsWidth)
    }

    private func titleIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).frame(width: 30, height: 30).contentShape(Rectangle())
    }

    private var messageTabs: some View {
        HStack(spacing: 6) {
            messageTab("聊天", showsActivity: false)
            messageTab("主动消息", showsActivity: true, count: activity.messages.count)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("消息类型")
    }

    private func messageTab(_ title: String, showsActivity: Bool, count: Int = 0) -> some View {
        let selected = composer.showingActivity == showsActivity
        return Button {
            if composer.showingActivity != showsActivity {
                composer.pinsUnreadPosition = false
                composer.browsingFromGuide = false; composer.guideHover = nil
                composer.showingActivity = showsActivity
            }
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                if count > 0 {
                    Text(count, format: .number).font(.system(size: 10, weight: .medium)).monospacedDigit()
                        .foregroundStyle(selected ? accent : Color.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background((selected ? accent : Color.primary).opacity(0.08), in: Capsule())
                }
            }
            .foregroundStyle(selected ? accent : Color.secondary)
            .padding(.horizontal, 11).frame(height: 26)
            .background(selected ? accent.opacity(scheme == .dark ? 0.14 : 0.10) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(count > 0 ? "\(count) 条" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var conversationPage: some View {
            if chat.lines.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("随时聊两句。").font(.system(size: 23, weight: .medium, design: .rounded))
                    Text("从这里发送消息，AI 回复会在桌面冒泡。").font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.horizontal, 20)
            } else {
                let activityDates = Dictionary(activity.messages.map { ($0.id, $0.date) }, uniquingKeysWith: { _, newer in newer })
                let guide = ConversationGuide(lines: chat.lines, fallbackDates: activityDates)
                ScrollViewReader { scroll in
                    GlassScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(chat.lines) { line in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                                        Text(line.source?.label ?? (line.role == "user" ? "你" : line.agentDisplayName ?? "PI"))
                                            .font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(line.role == "user" ? .secondary : accent)
                                        if let date = line.sentAt ?? activityDates[line.id] { MessageTimestamp(date: date) }
                                        unreadLabel(for: line.unreadKey)
                                    }
                                    if let quote = line.quote {
                                        Label { Text(verbatim: quote).lineLimit(2) } icon: { Image(systemName: "quote.opening") }
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    MessageContent(source: line.text, streaming: chat.streamingReplyID == line.id,
                                                   onQuote: { composer.insertQuote($0) },
                                                   onReference: { composer.addReferences([$0]); composer.requestFocus() })
                                        .equatable()
                                        .transformAnchorPreference(key: UnreadEndAnchor.self, value: .bottom) { value, point in
                                            value = unreadEnd(for: line.unreadKey, at: point)
                                        }
                                }.padding(.horizontal, 12).padding(.vertical, 9)
                                .background(Color.primary.opacity(line.role == "user" ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 12))
                                .frame(maxWidth: .infinity, alignment: line.role == "user" ? .trailing : .leading)
                                .anchorPreference(key: ConversationGuideFrames.self, value: .bounds) { [line.id: $0] }
                                .id(line.id)
                            }
                            if !chat.turnReasoning.isEmpty || (chat.phase == .generating && chat.progress == "DeepSeek 思考中") {
                                DisclosureGroup("DeepSeek 思考内容（本轮）", isExpanded: $composer.showReasoning) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if chat.reasoningWindow.hasOmittedPrefix {
                                            Text("较早的思考已折叠，仅显示最近 8,000 个字符。")
                                        }
                                        Text(verbatim: chat.turnReasoning.isEmpty ? "后端还没有提交可展示的思考文字。" : chat.turnReasoning)
                                            .textSelection(.enabled)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                                }.font(.caption).foregroundStyle(.secondary).padding(8)
                            }
                            Color.clear.frame(height: 1).id("bottom")
                        }.padding(12)
                            .padding(.leading, ConversationRail.gutter - 6)
                    }
                    .modifier(UnreadBrowseCompletion(composer: composer))
                    .overlayPreferenceValue(ConversationGuideFrames.self) { frames in
                        ConversationRail(guide: guide, frames: frames, hovered: composer.guideHover, onHover: { index, inside in
                            if inside, composer.guideHover != index { composer.guideHover = index }
                            if !inside, composer.guideHover == index { composer.guideHover = nil }
                        }, jump: { id in
                            composer.guideHover = nil
                            composer.browsingFromGuide = true
                            scroll.scrollTo(id, anchor: .top)
                        })
                    }
                    .onAppear { positionConversation(scroll) }
                    .onDisappear { composer.guideHover = nil }
                    .onChange(of: composer.reveal) { if $0 != nil { positionConversation(scroll) } }
                    .onChange(of: chat.lines.last) { _ in positionConversation(scroll) }
                }
            }
            if let message = chat.notice {
                Text(verbatim: message).font(.caption).foregroundColor(warning).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 4)
            }
            if let message = composer.replyingTo {
                HStack {
                    Label { Text(verbatim: message.text).lineLimit(1) } icon: { Image(systemName: "quote.opening") }
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { composer.replyingTo = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).help("取消引用").accessibilityLabel("取消引用")
                }.padding(.horizontal, 16).padding(.top, 4)
            }
            if let error = composer.attachmentError {
                Text(error).font(.caption).foregroundColor(warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                if !composer.attachments.isEmpty {
                    ComposerAttachmentStrip(attachments: composer.attachments) { composer.removeAttachment($0) }
                        .padding(.horizontal, 10).padding(.top, 8)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    Button { chooseFiles() } label: {
                        Image(systemName: "paperclip").font(.system(size: 13, weight: .medium))
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("引用文件或图片（也可以拖入，或输入 @ 搜索文件）")
                    .accessibilityLabel("引用文件")
                    ComposerField(text: $composer.text, focused: $composer.inputFocused,
                                  placeholder: composer.replyingTo == nil ? chat.messagePlaceholder : "接着聊…",
                                  submit: send,
                                  mention: { composer.beginMention(at: $0.location) },
                                  addFiles: { composer.addFiles($0) },
                                  addImageData: { composer.addImageData($0) },
                                  dragTarget: { composer.dropTargeted = $0 },
                                  focusRequest: composer.focusRequest)
                        .frame(maxWidth: .infinity)
                    switch chat.phase {
                    case .generating, .stopping:
                        Button { chat.abort() } label: { Image(systemName: "stop.fill") }.disabled(chat.phase == .stopping).help("停止生成").accessibilityLabel("停止生成")
                    case .offline: Button("重连") { chat.connect() }
                    case .ready where chat.connectionNeedsReload: Button("重新连接") { chat.reloadAgent() }
                    default:
                        Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }.disabled(!canSend).foregroundColor(canSend ? accent : .secondary).help("发送").accessibilityLabel("发送")
                    }
                }
                .buttonStyle(.plain).padding(.horizontal, 9).padding(.vertical, 7)
            }
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(composer.dropTargeted ? accent : accent.opacity(composer.inputFocused ? 0.48 : 0),
                                  lineWidth: composer.dropTargeted ? 1.5 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .padding(10)
            .popover(isPresented: mentionPresented, arrowEdge: .bottom) {
                ReferencePicker(composer: composer, accent: accent) { chooseFiles(fromMention: true) }
            }
            .onChange(of: chat.turnReasoning.isEmpty) { if $0 { composer.showReasoning = false } }
    }

    private var activityPage: some View {
        VStack(spacing: 0) {
            if activity.messages.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("还没有主动消息").font(.headline)
                    Text("应用主动发出的消息会留在这里。")
                        .font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.horizontal, 20)
            } else {
                ScrollViewReader { scroll in
                GlassScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(activity.messages.reversed()) { message in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(message.source.label).foregroundStyle(accent)
                                    unreadLabel(for: message.id.uuidString)
                                    if message.source == .rss {
                                        Button("RSS 历史") { composer.showingRSS = true }.buttonStyle(.plain).foregroundStyle(accent)
                                    }
                                    Spacer()
                                    Text(message.date, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
                                    if message.sessionName != nil {
                                        Text("已入会话").foregroundStyle(.secondary)
                                    } else if message.source == .conversation {
                                        Button("接着聊") {
                                            composer.replyingTo = message
                                            composer.showingActivity = false
                                        }.buttonStyle(.plain).foregroundStyle(accent)
                                            .help("发送时仅引用这一句，不附带观察记录")
                                    }
                                }.font(.caption2)
                                MessageContent(source: message.text).equatable()
                                    .transformAnchorPreference(key: UnreadEndAnchor.self, value: .bottom) { value, point in
                                        value = unreadEnd(for: message.id.uuidString, at: point)
                                    }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                                .id(message.id)
                        }
                    }.padding(12)
                }.accessibilityLabel("主动消息记录")
                    .modifier(UnreadBrowseCompletion(composer: composer))
                    .onAppear { positionActivity(scroll) }
                    .onChange(of: composer.reveal) { if $0 != nil { positionActivity(scroll) } }
                }
            }
            if let problem = activity.problem {
                Text(problem).font(.caption).foregroundColor(warning).padding(8)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    @ViewBuilder private func unreadLabel(for key: String?) -> some View {
        if let key, composer.reveal?.key == key || composer.revealedKey == key {
            Text("未读起点")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.055), in: Capsule())
        }
    }

    private func unreadEnd(for key: String?, at point: Anchor<CGPoint>) -> UnreadEndAnchor.Target? {
        guard let key, composer.revealedKey == key else { return nil }
        return UnreadEndAnchor.Target(key: key, point: point)
    }

    private func positionConversation(_ scroll: ScrollViewProxy) {
        if let item = composer.reveal, !composer.showingActivity,
           let row = chat.lines.first(where: { $0.unreadKey == item.key }) {
            DispatchQueue.main.async {
                guard composer.reveal == item, !composer.showingActivity else { return }
                scroll.scrollTo(row.id, anchor: .top)
                didReveal(item)
            }
        } else if !composer.revealingUnread, !composer.pinsUnreadPosition, !composer.browsingFromGuide {
            scroll.scrollTo("bottom", anchor: .bottom)
        }
    }

    private func positionActivity(_ scroll: ScrollViewProxy) {
        guard let item = composer.reveal, let id = item.activityID else { return }
        DispatchQueue.main.async {
            guard composer.reveal == item, composer.showingActivity, !composer.showingRSS else { return }
            scroll.scrollTo(id, anchor: .top)
            didReveal(item)
        }
    }

    private var mentionPresented: Binding<Bool> {
        Binding(get: { composer.mentionLocation != nil },
                set: { if !$0, composer.mentionLocation != nil { composer.mentionLocation = nil } })
    }

    private var canSend: Bool {
        chat.phase == .ready && chat.canUseConnectedRoute
            && (!composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !composer.attachments.isEmpty)
    }

    private func send() {
        let message = ChatAttachments.compose(text: composer.text, attachments: composer.attachments)
        guard canSend, chat.send(message, replyingTo: composer.replyingTo) else { return }
        composer.clearAfterSend()
    }

    private func chooseFiles(fromMention: Bool = false) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.prompt = "引用"
        if let directory = composer.referenceDirectory { panel.directoryURL = directory }
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let items = panel.urls.map { ChatAttachment(url: $0) }
            if fromMention { composer.chooseReferences(items) }
            else {
                composer.addReferences(items)
                composer.requestFocus()
            }
        } else if fromMention {
            composer.cancelMention()
        } else {
            composer.requestFocus()
        }
    }
}
