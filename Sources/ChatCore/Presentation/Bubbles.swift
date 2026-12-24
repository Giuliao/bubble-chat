import Foundation
import CoreGraphics

public enum BubbleAnchor: String, Codable, CaseIterable { case topLeft, topCenter, topRight, bottomLeft, bottomCenter, bottomRight }
public enum BubbleFlow: String, Codable { case upward, downward }
public enum BubblePlacement: String, Codable, CaseIterable { case fixed, focusedWindow, focusedElement }
public enum BubbleFollowCorner: String, Codable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    fileprivate var isTop: Bool { self == .topLeft || self == .topRight }
    fileprivate var isLeft: Bool { self == .topLeft || self == .bottomLeft }
}
/// Fixed sRGB values are portable across light/dark appearance and app restarts.
public struct BubbleColor: Codable, Equatable {
    public var red, green, blue, alpha: Double
    public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }
    var normalized: Self {
        func unit(_ x: Double) -> Double { min(1, max(0, x)) }
        return Self(unit(red), unit(green), unit(blue), unit(alpha))
    }
}

public enum AppTheme: String, Codable, CaseIterable {
    case system, light, dark
}

public enum AppIconStyle: String, Codable, CaseIterable { case cool, warm }

public struct BubbleOptions: Codable, Equatable {
    public var theme: AppTheme = .system
    public var appIcon: AppIconStyle = .cool
    public var lightAccent: BubbleColor?
    public var darkAccent: BubbleColor?
    public func accent(dark: Bool) -> BubbleColor {
        (dark ? darkAccent : lightAccent)?.normalized ?? (dark ? BubbleColor(0.57, 0.72, 1) : BubbleColor(0.16, 0.35, 0.72))
    }
    public var customBubbleColors = false
    public var chatBackgroundOpacity: Double?
    public var bubbleBackgroundOpacity: Double?
    public var chatFrostedGlass = false
    public var bubbleFrostedGlass = false
    public static let defaultBlurStrength = 1.0 // Full native material, as in older preferences.
    public var chatBlurStrength = defaultBlurStrength
    public var bubbleBlurStrength = defaultBlurStrength
    public var anchor: BubbleAnchor = .topLeft
    public var flow: BubbleFlow = .downward
    public var placement: BubblePlacement = .fixed
    public var followCorner: BubbleFollowCorner = .topLeft
    public var holdFocusWhileVisible = true
    public var lineRevealOnArrival = true
    public var seconds: Double = 6
    public static let letterSpacingRange = 0.0...8.0
    public static let lineSpacingRange = 0.0...24.0
    public static let textWidthRange = 160.0...960.0
    public static let defaultCustomTextWidth = 480.0

    public var fontSize: Double = 24
    public var letterSpacing: Double = 0
    public var lineSpacing: Double = 0
    /// Content width only, not including the background padding. nil keeps screen-based sizing.
    public var maxTextWidth: Double?
    public var charactersPerSecond: Double = 32
    public var paragraphDelay: Double = 0
    public var fadeDuration: Double = 0.22
    public var rippleOnArrival = true
    public func showsArrivalRipple(reduceMotion: Bool) -> Bool { rippleOnArrival && !reduceMotion }
    public var bezelColor = BubbleColor(0, 0, 0, 0.84)
    public var textColor = BubbleColor(1, 1, 1)
    public func effectiveFadeDuration(reduceMotion: Bool) -> Double { reduceMotion ? 0 : min(2, max(0, fadeDuration)) }
    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = (try c.decodeIfPresent(String.self, forKey: .theme)).flatMap(AppTheme.init(rawValue:)) ?? .system
        appIcon = (try? c.decode(AppIconStyle.self, forKey: .appIcon)) ?? .cool
        lightAccent = try? c.decodeIfPresent(BubbleColor.self, forKey: .lightAccent)
        darkAccent = try? c.decodeIfPresent(BubbleColor.self, forKey: .darkAccent)
        chatBackgroundOpacity = try c.decodeIfPresent(Double.self, forKey: .chatBackgroundOpacity)
        bubbleBackgroundOpacity = try c.decodeIfPresent(Double.self, forKey: .bubbleBackgroundOpacity)
        chatFrostedGlass = try c.decodeIfPresent(Bool.self, forKey: .chatFrostedGlass) ?? false
        bubbleFrostedGlass = try c.decodeIfPresent(Bool.self, forKey: .bubbleFrostedGlass) ?? false
        chatBlurStrength = try c.decodeIfPresent(Double.self, forKey: .chatBlurStrength) ?? Self.defaultBlurStrength
        bubbleBlurStrength = try c.decodeIfPresent(Double.self, forKey: .bubbleBlurStrength) ?? Self.defaultBlurStrength
        anchor = try c.decodeIfPresent(BubbleAnchor.self, forKey: .anchor) ?? anchor
        flow = try c.decodeIfPresent(BubbleFlow.self, forKey: .flow) ?? flow
        placement = try c.decodeIfPresent(BubblePlacement.self, forKey: .placement) ?? placement
        followCorner = try c.decodeIfPresent(BubbleFollowCorner.self, forKey: .followCorner) ?? followCorner
        holdFocusWhileVisible = try c.decodeIfPresent(Bool.self, forKey: .holdFocusWhileVisible) ?? holdFocusWhileVisible
        lineRevealOnArrival = try c.decodeIfPresent(Bool.self, forKey: .lineRevealOnArrival) ?? lineRevealOnArrival
        seconds = try c.decodeIfPresent(Double.self, forKey: .seconds) ?? seconds
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? fontSize
        letterSpacing = try c.decodeIfPresent(Double.self, forKey: .letterSpacing) ?? letterSpacing
        lineSpacing = try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? lineSpacing
        maxTextWidth = try c.decodeIfPresent(Double.self, forKey: .maxTextWidth)
        charactersPerSecond = try c.decodeIfPresent(Double.self, forKey: .charactersPerSecond) ?? charactersPerSecond
        paragraphDelay = try c.decodeIfPresent(Double.self, forKey: .paragraphDelay) ?? paragraphDelay
        fadeDuration = try c.decodeIfPresent(Double.self, forKey: .fadeDuration) ?? fadeDuration
        rippleOnArrival = try c.decodeIfPresent(Bool.self, forKey: .rippleOnArrival) ?? rippleOnArrival
        bezelColor = try c.decodeIfPresent(BubbleColor.self, forKey: .bezelColor) ?? bezelColor
        textColor = try c.decodeIfPresent(BubbleColor.self, forKey: .textColor) ?? textColor
        // Older versions always wrote both colors, even when the user never changed them.
        customBubbleColors = try c.decodeIfPresent(Bool.self, forKey: .customBubbleColors)
            ?? (bezelColor != Self().bezelColor || textColor != Self().textColor)
    }

    public static let backgroundOpacityRange = 0.0...1.0

    public func chatOpacity(dark: Bool, reduceTransparency: Bool = false) -> Double {
        if reduceTransparency { return 1 }
        let fallback = chatFrostedGlass ? 0.35 : (dark ? 0.94 : 0.98)
        return chatBackgroundOpacity.map { Self.clamp($0, to: Self.backgroundOpacityRange, fallback: fallback) } ?? fallback
    }

    public func effectiveChatBlurStrength(dark: Bool, reduceTransparency: Bool = false) -> Double {
        guard chatFrostedGlass, chatOpacity(dark: dark, reduceTransparency: reduceTransparency) < 1 else { return 0 }
        return Self.clamp(chatBlurStrength, to: 0...1, fallback: Self.defaultBlurStrength)
    }

    /// Apply appearance to a drawing snapshot without overwriting the saved colors or opacity.
    public func forDisplay(systemDark: Bool, reduceTransparency: Bool = false) -> Self {
        var copy = normalized
        if !copy.customBubbleColors {
            let dark = theme == .dark || (theme == .system && systemDark)
            copy.bezelColor = dark ? Self().bezelColor : BubbleColor(0.99, 0.99, 0.99, 0.96)
            copy.textColor = dark ? Self().textColor : BubbleColor(0.09, 0.09, 0.09)
        }
        let fallback = copy.bubbleFrostedGlass && !copy.customBubbleColors ? 0.35 : copy.bezelColor.alpha
        copy.bezelColor.alpha = reduceTransparency ? 1 : (copy.bubbleBackgroundOpacity ?? fallback)
        copy.bubbleFrostedGlass = copy.bubbleFrostedGlass && copy.bubbleBlurStrength > 0 && copy.bezelColor.alpha < 1
        return copy
    }

    public var normalized: Self {
        var copy = self
        copy.seconds = min(30, max(1, seconds)); copy.fontSize = min(36, max(16, fontSize))
        copy.charactersPerSecond = min(80, max(8, charactersPerSecond))
        copy.paragraphDelay = min(5, max(0, paragraphDelay)); copy.fadeDuration = effectiveFadeDuration(reduceMotion: false)
        copy.letterSpacing = Self.clamp(letterSpacing, to: Self.letterSpacingRange, fallback: 0)
        copy.lineSpacing = Self.clamp(lineSpacing, to: Self.lineSpacingRange, fallback: 0)
        copy.maxTextWidth = maxTextWidth.map { Self.clamp($0, to: Self.textWidthRange, fallback: Self.defaultCustomTextWidth) }
        copy.chatBackgroundOpacity = chatBackgroundOpacity.flatMap { $0.isFinite ? Self.clamp($0, to: Self.backgroundOpacityRange, fallback: 1) : nil }
        copy.bubbleBackgroundOpacity = bubbleBackgroundOpacity.flatMap { $0.isFinite ? Self.clamp($0, to: Self.backgroundOpacityRange, fallback: 1) : nil }
        copy.chatBlurStrength = Self.clamp(chatBlurStrength, to: 0...1, fallback: Self.defaultBlurStrength)
        copy.bubbleBlurStrength = Self.clamp(bubbleBlurStrength, to: 0...1, fallback: Self.defaultBlurStrength)
        copy.lightAccent = lightAccent?.normalized; copy.darkAccent = darkAccent?.normalized
        copy.bezelColor = bezelColor.normalized; copy.textColor = textColor.normalized
        return copy
    }
    private static func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
    }
}

/// The network supplies full snapshots; the presentation clock reveals grapheme clusters independently.
public struct BubbleFeed {
    public struct Key: Hashable { public let message: UUID; public let index: Int }
    public struct Item {
        public let key: Key
        /// Monotonic time the row first occupied a visible slot, not when its text arrived.
        public fileprivate(set) var appearedAt: TimeInterval = 0
        public fileprivate(set) var revealsWithLine = false
        public fileprivate(set) var opacity = 1.0
        public fileprivate(set) var text = "" // only the text already revealed on screen
        public fileprivate(set) var content: BubbleText
        fileprivate var target: [Character], count = 0, complete: Bool, instant: Bool
        fileprivate var lastTick: TimeInterval?, credit = 0.0, holdFrom: TimeInterval?
        fileprivate var finishedTyping: Bool { complete && count == target.count }
        fileprivate mutating func revise(_ content: BubbleText, done: Bool) {
            guard self.content != content || complete != done else { return }
            let new = Array(content.string)
            self.content = content
            // A final authoritative correction may replace characters already presented.
            if !new.starts(with: target.prefix(count)) {
                let keep = zip(new, target.prefix(count)).prefix(while: { $0.0 == $0.1 }).count
                text = String(new.prefix(keep)); count = keep; credit = 0
            }
            target = new; complete = done; holdFrom = nil
        }
        fileprivate mutating func tick(_ now: TimeInterval, rate: Double, animate: Bool) {
            let remaining = target.count - count
            if remaining > 0 {
                let delta = min(0.25, max(0, now - (lastTick ?? now)))
                credit += delta * rate
                let step = !animate || instant ? remaining : min(remaining, lastTick == nil ? 1 : Int(credit))
                text.append(contentsOf: target[count..<(count + step)]); count += step
                credit = count == target.count ? 0 : max(0, credit - Double(step))
            } else { credit = 0 }
            lastTick = now
            if finishedTyping, holdFrom == nil { holdFrom = now }
        }
    }
    private var lastParagraphEnd: (key: Key, time: TimeInterval)?
    public private(set) var visible: [Item] = [] // oldest first
    private var waiting: [Item] = [], knownCounts: [UUID: Int] = [:], finalized: [UUID] = []
    private struct MarkdownSnapshot {
        let source: String
        let parsed: [String: [BubbleText]]
    }
    private var openMarkdown: [UUID: MarkdownSnapshot] = [:]
    public init() {}
    public var hasWork: Bool { !visible.isEmpty || !waiting.isEmpty }
    public static let lineRevealDuration: TimeInterval = 0.56
    public func contains(_ message: UUID) -> Bool {
        visible.contains { $0.key.message == message } || waiting.contains { $0.key.message == message }
    }
    public mutating func update(_ message: UUID, text: String, final: Bool, now: TimeInterval, instant: Bool = false, markdown: Bool = false) {
        guard !finalized.contains(message) else { return }
        let previous = openMarkdown[message]
        if markdown && !final && previous?.source == text { return }
        let parts = Self.parts(text, final: final, isolateFences: markdown)
        var pieces: [(BubbleText, Bool)] = []
        if markdown {
            // Parse completed blocks only. Never put unfinished markup on the typing clock.
            var parsed: [String: [BubbleText]] = [:]
            for (source, done) in parts where done {
                let values = parsed[source] ?? previous?.parsed[source] ?? BubbleText.markdown(source)
                parsed[source] = values
                pieces.append(contentsOf: values.map { ($0, true) })
            }
            openMarkdown[message] = final ? nil : MarkdownSnapshot(source: text, parsed: parsed)
        } else { pieces = parts.map { (BubbleText(plain: $0.0), $0.1) } }
        let oldCount = knownCounts[message] ?? 0
        func revise(_ items: inout [Item]) {
            items.removeAll { $0.key.message == message && $0.key.index >= pieces.count }
            for i in items.indices where items[i].key.message == message {
                let p = pieces[items[i].key.index]; items[i].revise(p.0, done: p.1)
            }
        }
        revise(&visible); revise(&waiting)
        for (i, p) in pieces.enumerated() where i >= oldCount {
            let item = Item(key: Key(message: message, index: i), content: p.0, target: Array(p.0.string), complete: p.1, instant: instant)
            if instant { waiting.insert(item, at: 0) } else { waiting.append(item) }
        }
        if final {
            knownCounts.removeValue(forKey: message); finalized.append(message)
            if finalized.count > 64 { finalized.removeFirst() }
        } else { knownCounts[message] = pieces.count }
    }
    public mutating func finishOpen(now: TimeInterval) {
        for (id, snapshot) in openMarkdown {
            update(id, text: snapshot.source, final: true, now: now, markdown: true)
        }
        for i in visible.indices { visible[i].complete = true }
        for i in waiting.indices { waiting[i].complete = true }; knownCounts.removeAll()
    }
    public mutating func advance(now: TimeInterval, seconds: Double, rate: Double = 32, animate: Bool = true, paragraphDelay: Double = 0, fadeDuration: Double = 0, lineReveal: Bool = false, canStartStack: () -> Bool = { true }) {
        // The opening drawing must finish before typing or the hold timer begins.
        if animate, lineReveal, let first = visible.first, first.revealsWithLine,
           first.lastTick == nil, now - first.appearedAt < Self.lineRevealDuration { return }
        for i in visible.indices {
            let previous = visible[i].holdFrom
            visible[i].tick(now, rate: rate, animate: animate)
            if !visible[i].instant, previous == nil, let t = visible[i].holdFrom { lastParagraphEnd = (visible[i].key, t) }
        }
        // Fading is part of the slot lifecycle. Never free a slot that still emits pixels.
        for i in visible.indices {
            guard let start = visible[i].holdFrom else { visible[i].opacity = 1; continue }
            let elapsed = now - start - seconds
            visible[i].opacity = elapsed < 0 ? 1 : (fadeDuration > 0 ? max(0, 1 - elapsed / fadeDuration) : 0)
        }
        visible.removeAll { $0.opacity <= 0 }
        guard visible.count < 3, let next = waiting.first,
              next.instant || visible.allSatisfy(\.finishedTyping) else { return }
        // Keep the predecessor's completion time even after it has faded off screen.
        if !next.instant, let end = lastParagraphEnd, end.key.message == next.key.message,
           end.key.index + 1 == next.key.index, now < end.time + paragraphDelay { return }
        guard !visible.isEmpty || canStartStack() else { return }
        var item = waiting.removeFirst(); item.appearedAt = now
        item.revealsWithLine = lineReveal && animate && visible.isEmpty && item.key.index == 0
        if !item.revealsWithLine { item.tick(now, rate: rate, animate: animate) }
        if !item.instant, let t = item.holdFrom { lastParagraphEnd = (item.key, t) }
        visible.append(item)
    }
    /// Markdown paragraphs use blank lines, not punctuation, soft line breaks, or a character limit.
    /// Preserve blank lines inside fenced code and treat Unicode paragraph separators as explicit breaks.
    static func parts(_ text: String, final: Bool, isolateFences: Bool = false) -> [(String, Bool)] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n\n")
        let lines = normalized.components(separatedBy: "\n")
        var parts: [(String, Bool)] = [], buffer: [String] = []; var fence: (Character, Int)?
        func flush(_ done: Bool) {
            let s = buffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append((s, done)) }; buffer.removeAll(keepingCapacity: true)
        }
        for (i, line) in lines.enumerated() {
            let trim = line.trimmingCharacters(in: .whitespaces)
            if trim.isEmpty, fence == nil { if i < lines.count - 1 { flush(true) }; continue }
            let endedLine = i < lines.count - 1 || final
            let fenceIndent = line.prefix(while: { $0.isWhitespace })
            if let char = trim.first, char == "`" || char == "~",
               !isolateFences || (endedLine && fenceIndent.count <= 3 && !fenceIndent.contains("\t")) {
                let n = trim.prefix(while: { $0 == char }).count
                if let f = fence {
                    if char == f.0 && n >= f.1 && n == trim.count {
                        fence = nil
                        if isolateFences { buffer.append(line); flush(true); continue }
                    }
                } else if n >= 3, !isolateFences || char == "~" || !trim.dropFirst(n).contains("`") {
                    if isolateFences { flush(true) }
                    fence = (char, n)
                }
            }
            buffer.append(line)
        }
        flush(final); return parts
    }
}

/// AppKit coordinates; anchors place the whole stack, flow controls the order within it.
public enum BubbleLayout {
    public static let gap: CGFloat = 12

    /// Accessibility rectangles use a top-left origin on the primary display, in points.
    public static func appKitFrame(_ frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }

    public static func screenIndex(for target: CGRect, screens: [CGRect]) -> Int? {
        var result: Int?, largest: CGFloat = 0
        for (index, screen) in screens.enumerated() {
            let part = screen.intersection(target)
            guard !part.isNull, part.width * part.height > largest else { continue }
            largest = part.width * part.height; result = index
        }
        return result
    }

    public static func contextFrames(sizes: [CGSize], screen: CGRect, target: CGRect,
                                     corner: BubbleFollowCorner, flow: BubbleFlow) -> [CGRect]? {
        let area = screen.insetBy(dx: 20, dy: 20)
        let visible = target.intersection(screen)
        guard !area.isEmpty, !visible.isEmpty, let width = sizes.map(\.width).max() else { return nil }
        let height = sizes.reduce(0) { $0 + $1.height } + CGFloat(sizes.count - 1) * gap
        guard width <= area.width, height <= area.height else { return nil }

        let cornerX = corner.isLeft ? visible.minX : visible.maxX - width
        let cornerY = corner.isTop ? visible.maxY - height : visible.minY
        let x = max(area.minX, min(area.maxX - width, cornerX))
        let y = max(area.minY, min(area.maxY - height, cornerY))
        let size = CGSize(width: width, height: height)

        // Try both edges meeting at the chosen corner before looking across the target.
        func outside(clearance: CGFloat) -> [(origin: CGPoint, alignLeft: Bool)] {
            let above = (CGPoint(x: x, y: visible.maxY + clearance), corner.isLeft)
            let below = (CGPoint(x: x, y: visible.minY - clearance - height), corner.isLeft)
            let left = (CGPoint(x: visible.minX - clearance - width, y: y), false)
            let right = (CGPoint(x: visible.maxX + clearance, y: y), true)
            return [corner.isTop ? above : below, corner.isLeft ? left : right,
                    corner.isTop ? below : above, corner.isLeft ? right : left]
        }
        func fits(_ candidate: (origin: CGPoint, alignLeft: Bool)) -> Bool {
            area.contains(CGRect(origin: candidate.origin, size: size))
        }
        var origin: CGPoint
        let alignLeft: Bool
        // Give up the gutter before covering the target, even in a tight space.
        if let candidate = outside(clearance: gap).first(where: fits) ?? outside(clearance: 0).first(where: fits) {
            origin = candidate.origin
            alignLeft = candidate.alignLeft
        } else {
            alignLeft = corner.isLeft
            let available = visible.intersection(area)
            let insetX = min(gap, max(0, available.width - width))
            let insetY = min(gap, max(0, available.height - height))
            origin = CGPoint(x: max(area.minX, min(area.maxX - width, cornerX + (corner.isLeft ? insetX : -insetX))),
                             y: max(area.minY, min(area.maxY - height, cornerY + (corner.isTop ? -insetY : insetY))))
        }

        var result = Array(repeating: CGRect.zero, count: sizes.count)
        for i in (flow == .downward ? Array(sizes.indices.reversed()) : Array(sizes.indices)) {
            let size = sizes[i]
            let rowX = alignLeft ? origin.x : origin.x + width - size.width
            result[i] = CGRect(origin: CGPoint(x: rowX, y: origin.y), size: size)
            origin.y += size.height + gap
        }
        return result
    }

    public static func frames(sizes: [CGSize], screen: CGRect, anchor: BubbleAnchor, flow: BubbleFlow) -> [CGRect] {
        let area = screen.insetBy(dx: 20, dy: 20)
        let height = sizes.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, sizes.count - 1)) * gap
        var y: CGFloat
        switch anchor { case .topLeft, .topCenter, .topRight: y = max(area.minY, area.maxY - height); default: y = area.minY }
        var frames = Array(repeating: CGRect.zero, count: sizes.count)
        // In AppKit y increases upward: place the newest row at the lowest y for downward flow.
        for i in (flow == .downward ? Array(sizes.indices.reversed()) : Array(sizes.indices)) {
            let s = sizes[i], x: CGFloat
            switch anchor { case .topLeft, .bottomLeft: x = area.minX; case .topRight, .bottomRight: x = area.maxX - s.width; default: x = area.midX - s.width / 2 }
            frames[i] = CGRect(x: x.rounded(), y: y.rounded(), width: s.width, height: s.height); y += s.height + gap
        }; return frames
    }
}
