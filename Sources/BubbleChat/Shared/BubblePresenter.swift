import AppKit
import Combine
import ChatCore
import BubbleDesktop
import RSSFeature

@MainActor
final class BubblePreferences: ObservableObject {
    @Published var value: BubbleOptions { didSet { save() } }
    @Published private(set) var problem: String?
    private let file: URL
    init(root: URL) {
        file = root.appendingPathComponent("bubbles.json")
        do { value = try JSONDecoder().decode(BubbleOptions.self, from: Data(contentsOf: file)).normalized }
        catch { value = BubbleOptions(); if FileManager.default.fileExists(atPath: file.path) { problem = "无法读取气泡设置，当前使用默认值。" } }
    }
    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; try e.encode(value.normalized).write(to: file, options: .atomic); problem = nil
        } catch { problem = "设置已生效，但未能保存：\(error.localizedDescription)" }
    }
}

private final class CaptionSurface: NSView {
    override var isFlipped: Bool { true }
}

private final class CaptionPanel: NSPanel {
    let stack = CaptionStack(frame: .zero)
    private let surface = CaptionSurface(frame: .zero)
    private var glassViews: [FrostedBackdrop] = []
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false; hidesOnDeactivate = false
        isReleasedWhenClosed = false; ignoresMouseEvents = true; level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]; animationBehavior = .none
        contentView = surface
        #if BUBBLE_UI_TEST_HOST
        title = "Bubble Chat Preview"
        setAccessibilityIdentifier("bubble.preview.panel")
        #endif
        stack.autoresizingMask = [.width, .height]
        stack.frame = surface.bounds
        stack.wantsLayer = true // Clearing the drawing surface must not clear the glass behind it.
        surface.addSubview(stack)
    }

    func updateGlass(strength: Double) {
        let rows = strength > 0 ? stack.backdrops : []
        while glassViews.count < rows.count {
            let glass = FrostedBackdrop()
            surface.addSubview(glass, positioned: .below, relativeTo: stack)
            glassViews.append(glass)
        }
        for (index, glass) in glassViews.enumerated() {
            guard index < rows.count else {
                if !glass.isHidden { glass.isHidden = true }
                continue
            }
            let row = rows[index]
            if glass.frame != row.frame { glass.frame = row.frame }
            glass.configure(cornerRadius: row.radius, strength: strength)
            if glass.alphaValue != row.opacity { glass.alphaValue = row.opacity }
            if glass.isHidden { glass.isHidden = false }
        }
    }
}

enum BubblePreviewSample {
    case conversation, markdown

    var text: String {
        switch self {
        case .conversation:
            return "可以，留一盏就好。\n\n把台灯放到书桌靠墙的一角，让光先打在墙面上，再落回书页。\n\n如果翻到下一页时手边还是有影子，不用把整张桌子照亮，把灯往另一侧稍微挪一点，再试着读上几行。"
        case .markdown:
            return "# Markdown 预览\n这是 **粗体**、*斜体* 和 `行内代码`。\n\n| 气泡 | 效果 |\n| --- | --- |\n| 表格 | **表头与列对齐** |\n| 单元格 | 长内容会自动换行 |\n\n```swift\nlet text = \"你好，气泡！\"\n\nprint(text)\n```"
        }
    }
}

@MainActor
final class BubblePresenter {
    private let prefs: BubblePreferences
    private let log: DiagnosticLog
    private var traced: [UUID: String] = [:]
    private let panel = CaptionPanel()
    private let focusAnchor = BubbleFocusAnchor(sampler: SystemBubbleFocusSampler())
    private var feed = BubbleFeed(), tokens: Set<AnyCancellable> = []
    private var timer: Timer?, latest: (id: UUID, text: String, final: Bool)?
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
    init(prefs: BubblePreferences, session: ChatSession, log: DiagnosticLog) {
        self.prefs = prefs; self.log = log
        session.liveOutput.sink { [weak self] packet in
            guard let self else { return }
            if self.latest?.id != packet.id { self.flush() }
            self.latest = packet
            if packet.final { self.flush() }; self.wake()
        }.store(in: &tokens)
        session.desktopStatus.sink { [weak self] message in
            guard let self else { return }; self.feed.update(UUID(), text: message, final: true, now: self.clock, instant: true); self.wake()
        }.store(in: &tokens)
        session.$phase.sink { [weak self] phase in
            guard let self, phase == .ready || phase == .offline else { return }
            self.flush(); self.feed.finishOpen(now: self.clock); self.wake()
        }.store(in: &tokens)
        session.$currentSessionFile.removeDuplicates().dropFirst().sink { [weak self] _ in
            guard let self else { return }
            self.latest = nil; self.feed = BubbleFeed(); self.traced.removeAll(); self.noScreenReported.removeAll()
            self.draw()
        }.store(in: &tokens)
        prefs.$value.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.draw() } }.store(in: &tokens)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in self?.draw() }.store(in: &tokens)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                if let self, self.panel.isVisible { self.draw() }
            }.store(in: &tokens)
    }
    private var noScreenReported = Set<UUID>()
    func showRSSDigest(_ digest: RSSDigest) {
        feed.enqueueRSSDigest(digest, now: clock)
        traceAndWake(id: digest.id, trace: digest.id.uuidString)
    }
    func showMonitorAlert(_ text: String, trace: String? = nil) {
        let id = UUID()
        feed.update(id, text: text, final: true, now: clock, instant: true)
        traceAndWake(id: id, trace: trace)
    }
    private func traceAndWake(id: UUID, trace: String?) {
        if let trace {
            if feed.contains(id) { traced[id] = trace; log.note("bubble id=\(trace) queued") }
            else { log.note("bubble id=\(trace) ignored_empty") }
        }
        wake()
    }
    func preview(_ sample: BubblePreviewSample) {
        feed.update(UUID(), text: sample.text, final: true, now: clock, markdown: true); wake()
    }
    private func flush() {
        guard let p = latest else { return }; latest = nil; feed.update(p.id, text: p.text, final: p.final, now: clock, markdown: true)
    }
    private func wake() {
        guard timer == nil else { return }; draw()
        guard feed.hasWork else { return }
        let tick = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.draw() } }
        timer = tick; RunLoop.main.add(tick, forMode: .common)
    }
    private func draw() {
        flush(); let opt = prefs.value.normalized
        let now = clock
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        focusAnchor.setPlacement(opt.placement)
        feed.advance(now: now, seconds: opt.seconds, rate: opt.charactersPerSecond, animate: !reduceMotion,
                     paragraphDelay: opt.paragraphDelay, fadeDuration: opt.effectiveFadeDuration(reduceMotion: reduceMotion),
                     lineReveal: opt.lineRevealOnArrival, canStartStack: { focusAnchor.canStartStack(now: now) })
        if !traced.isEmpty {
            let expired = traced.keys.filter { !feed.contains($0) }
            for id in expired {
                if let trace = traced.removeValue(forKey: id) { log.note("bubble id=\(trace) expired_without_visible_panel") }
                noScreenReported.remove(id)
            }
        }
        guard feed.hasWork else {
            focusAnchor.reset()
            timer?.invalidate(); timer = nil; panel.updateGlass(strength: 0); panel.orderOut(nil); return
        }
        let screens = NSScreen.screens
        guard let primary = screens.first else {
            for (id, trace) in traced where noScreenReported.insert(id).inserted {
                log.note("bubble id=\(trace) no_screen")
            }
            panel.orderOut(nil); return
        }
        guard !feed.visible.isEmpty else { panel.orderOut(nil); return }
        let target = focusAnchor.frame(primaryTop: primary.frame.maxY, now: now, holdWhileVisible: opt.holdFocusWhileVisible)
        let targetScreen = target.flatMap { BubbleLayout.screenIndex(for: $0, screens: screens.map(\.visibleFrame)) }
        let area = targetScreen.map { screens[$0].visibleFrame } ?? primary.visibleFrame
        // When following macOS, resolve from the native panel on each active frame.
        // Hidden bubbles start no additional timer, and the next bubble uses the current appearance.
        let dark = panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let display = opt.forDisplay(systemDark: dark, reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        let useRipple = opt.showsArrivalRipple(reduceMotion: reduceMotion)
        let themeIsDark = opt.theme == .dark || (opt.theme == .system && dark)
        let frame = panel.stack.update(items: feed.visible, screen: area, options: display,
                                       rippleTime: useRipple ? now : nil, rippleAccent: display.accent(dark: themeIsDark),
                                       target: target, revealTime: opt.lineRevealOnArrival && !reduceMotion ? now : nil)
        if panel.frame != frame { panel.setFrame(frame, display: false, animate: false) }
        panel.updateGlass(strength: display.bubbleFrostedGlass ? display.bubbleBlurStrength : 0)
        if !panel.isVisible { panel.orderFrontRegardless() }
        if panel.isVisible && !traced.isEmpty {
            for item in feed.visible {
                let id = item.key.message
                if let trace = traced.removeValue(forKey: id) {
                    noScreenReported.remove(id)
                    log.note("bubble id=\(trace) panel_visible")
                }
            }
        }
    }
}
