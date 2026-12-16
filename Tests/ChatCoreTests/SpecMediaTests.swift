import AppKit
import Testing
import ChatCore
import BubbleDesktop

/// An opt-in media export; the normal test suite neither generates nor changes assets.
struct SpecMediaTests {
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBBLE_SPEC_FRAMES"] != nil))
    func renderBubbleRipple() throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["BUBBLE_SPEC_FRAMES"]), isDirectory: true)
        let canvas = NSView(frame: CGRect(x: 0, y: 0, width: 560, height: 180))
        canvas.appearance = NSAppearance(named: .aqua)
        canvas.wantsLayer = true
        canvas.layer?.backgroundColor = NSColor(srgbRed: 0.90, green: 0.93, blue: 0.98, alpha: 1).cgColor
        let stack = CaptionStack(frame: .zero)
        stack.wantsLayer = true
        canvas.addSubview(stack)
        var options = BubbleOptions()
        options.anchor = .topLeft; options.fontSize = 26
        options.theme = .dark; options.bubbleBackgroundOpacity = 0.94
        let appearance = options.forDisplay(systemDark: false)
        let screen = CGRect(x: 24, y: 0, width: 512, height: 137)
        var feed = BubbleFeed()
        feed.update(UUID(), text: "新消息到了，冒个泡。", final: true, now: 0)
        for frame in 0...36 {
            let t = Double(frame) * 0.04
            // Leave a few frames of clean backdrop between animation loops.
            if frame >= 4 {
                feed.advance(now: t, seconds: 6, rate: 32)
                stack.frame = stack.update(items: feed.visible, screen: screen, options: appearance,
                                           rippleTime: t, rippleAccent: appearance.accent(dark: true))
            }
            let bitmap = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
            canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
            let image = try #require(bitmap.representation(using: .png, properties: [:]))
            try image.write(to: directory.appendingPathComponent(String(format: "%03d.png", frame)))
        }
    }
}
