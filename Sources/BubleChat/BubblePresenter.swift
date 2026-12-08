import AppKit
import Combine
import ChatCore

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

private final class CaptionPanel: NSPanel {
    private let clip = NSClipView()
    private let label = NSTextField(wrappingLabelWithString: "")
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false; hidesOnDeactivate = false
        isReleasedWhenClosed = false; ignoresMouseEvents = true; level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]; animationBehavior = .none
        let plate = NSView(); plate.wantsLayer = true
        plate.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.84).cgColor
        plate.layer?.cornerCurve = .continuous; plate.layer?.masksToBounds = true
        label.textColor = .white; label.drawsBackground = false; label.isSelectable = false; label.lineBreakMode = .byWordWrapping
        clip.drawsBackground = false; clip.documentView = label; plate.addSubview(clip); contentView = plate
    }
    private var colors: (BubbleColor, BubbleColor)?
    func applyColors(_ options: BubbleOptions) {
        if colors?.0 != options.bezelColor { contentView?.layer?.backgroundColor = options.bezelColor.native.cgColor }
        if colors?.1 != options.textColor { label.textColor = options.textColor.native }
        colors = (options.bezelColor, options.textColor)
    }
    func measure(_ text: String, font: CGFloat, limit: CGFloat, maxHeight: CGFloat) -> CGSize {
        if label.stringValue != text { label.stringValue = text }
        if label.font?.pointSize != font { label.font = .systemFont(ofSize: font, weight: .medium) }
        let padX: CGFloat = 13, padY: CGFloat = 7
        let width = max(2 * padX + 1, min(limit, ceil(label.cell?.cellSize.width ?? limit) + 2 * padX))
        let bounds = NSRect(x: 0, y: 0, width: max(1, width - 2 * padX), height: .greatestFiniteMagnitude)
        let textHeight = ceil(label.cell?.cellSize(forBounds: bounds).height ?? font * 1.4)
        let size = CGSize(width: width, height: min(maxHeight, textHeight + 2 * padY))
        if frame.size != size { setContentSize(size) }
        clip.frame = NSRect(x: padX, y: padY, width: bounds.width, height: max(1, size.height - 2 * padY))
        label.frame = NSRect(x: 0, y: 0, width: bounds.width, height: textHeight)
        clip.scroll(to: NSPoint(x: 0, y: clip.isFlipped ? max(0, textHeight - clip.frame.height) : 0))
        contentView?.layer?.cornerRadius = min(size.height / 2, font * 0.62)
        return size
    }
}

@MainActor
final class BubblePresenter {
    private let prefs: BubblePreferences
    private var feed = BubbleFeed(), windows: [BubbleFeed.Key: CaptionPanel] = [:], tokens: Set<AnyCancellable> = []
    private var timer: Timer?, latest: (id: UUID, text: String, final: Bool)?
    private var cached: [BubbleFeed.Key: (text: String, font: CGFloat, width: CGFloat, height: CGFloat, size: CGSize)] = [:]
    private var targets: [BubbleFeed.Key: CGRect] = [:]
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
    init(prefs: BubblePreferences, session: ChatSession) {
        self.prefs = prefs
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
            self.flush(); self.feed.finishOpen(now: self.clock)
        }.store(in: &tokens)
        prefs.$value.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.draw() } }.store(in: &tokens)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in self?.draw() }.store(in: &tokens)
    }
    func preview() {
        feed.update(UUID(), text: "这是第一段。文字会在同一个气泡里逐字出现。\n\n这是第二段。上一段打完，下一段才开始。", final: true, now: clock); wake()
    }
    private func flush() {
        guard let p = latest else { return }; latest = nil; feed.update(p.id, text: p.text, final: p.final, now: clock)
    }
    private func wake() {
        guard timer == nil else { return }; draw()
        let tick = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.draw() } }
        timer = tick; RunLoop.main.add(tick, forMode: .common)
    }
    private func draw() {
        flush(); let opt = prefs.value.normalized
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        feed.advance(now: clock, seconds: opt.seconds, rate: opt.charactersPerSecond, animate: motion, paragraphDelay: opt.paragraphDelay)
        let items = feed.visible, keys = Set(items.map(\.key))
        for key in Array(windows.keys) where !keys.contains(key) {
            guard let w = windows.removeValue(forKey: key) else { continue }; cached.removeValue(forKey: key); targets.removeValue(forKey: key)
            let duration = opt.effectiveFadeDuration(reduceMotion: !motion)
            if duration == 0 { w.orderOut(nil) } else {
                NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = duration; w.animator().alphaValue = 0 }, completionHandler: { w.orderOut(nil) })
            }
        }
        if !feed.hasWork { timer?.invalidate(); timer = nil; return }
        guard let screen = NSScreen.screens.first else { return }; let area = screen.visibleFrame
        let limit = max(80, min(area.width - 40, max(380, area.width * 0.42), 630))
        let maxHeight = max(48, floor((area.height - 56) / 3))
        let sizes = items.map { item -> CGSize in
            let w = windows[item.key] ?? CaptionPanel(); windows[item.key] = w
            w.applyColors(opt) // Paint even when the text and geometry cache is unchanged.
            if let c = cached[item.key], c.text == item.text, c.font == opt.fontSize, c.width == limit, c.height == maxHeight { return c.size }
            let size = w.measure(item.text, font: opt.fontSize, limit: limit, maxHeight: maxHeight); cached[item.key] = (item.text, opt.fontSize, limit, maxHeight, size); return size
        }
        let frames = BubbleLayout.frames(sizes: sizes, screen: area, anchor: opt.anchor, flow: opt.flow)
        for (i, item) in items.enumerated() {
            guard let w = windows[item.key] else { continue }; let frame = frames[i]
            let entering = !w.isVisible
            if entering {
                w.alphaValue = 0; w.setFrame(frame.offsetBy(dx: 0, dy: motion ? (opt.flow == .upward ? -6 : 6) : 0), display: true); w.orderFrontRegardless()
            }
            // Move existing captions without re-starting their animation on every timer tick.
            if entering || targets[item.key] != frame {
                targets[item.key] = frame
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = motion ? 0.16 : 0; w.animator().setFrameOrigin(frame.origin); w.animator().alphaValue = 1
                }
            }
        }
    }
}
