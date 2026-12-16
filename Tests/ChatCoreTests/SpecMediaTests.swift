import AppKit
import Testing
import ChatCore
import BubbleDesktop

/// An opt-in media export; the normal test suite neither generates nor changes assets.
struct SpecMediaTests {
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBBLE_SPEC_FRAMES"] != nil))
    func renderBubbleRipple() throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["BUBBLE_SPEC_FRAMES"]), isDirectory: true)
        let canvas = CGRect(x: 0, y: 0, width: 560, height: 180)
        let stack = CaptionStack(frame: .zero)
        stack.appearance = NSAppearance(named: .aqua)
        let backdrop = NSColor(srgbRed: 0.90, green: 0.93, blue: 0.98, alpha: 1)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var options = BubbleOptions()
        options.anchor = .topLeft; options.fontSize = 26
        options.theme = .dark; options.bubbleBackgroundOpacity = 0.94
        let appearance = options.forDisplay(systemDark: false)
        // Use desktop-sized layout limits and crop only the exported viewport.
        // A 137 pt mock screen leaves just 24 pt per bubble, clipping even one line.
        let screen = CGRect(x: 24, y: 137 - 640, width: 512, height: 640)
        let message = "新消息到了，冒个泡。"
        var feed = BubbleFeed()
        feed.update(UUID(), text: message, final: true, now: 0)
        let scale = 2
        for frame in 0...36 {
            let t = Double(frame) * 0.04
            let bytes = try #require(CGContext(data: nil, width: Int(canvas.width) * scale,
                                                height: Int(canvas.height) * scale, bitsPerComponent: 8,
                                                bytesPerRow: 0, space: colorSpace,
                                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            bytes.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            bytes.setFillColor(backdrop.cgColor)
            bytes.fill(canvas)
            if frame >= 4 {
                feed.advance(now: t, seconds: 6, rate: 32)
                let box = stack.update(items: feed.visible, screen: screen, options: appearance,
                                       rippleTime: t, rippleAccent: appearance.accent(dark: true))
                try #require(canvas.contains(box), "The export viewport must contain the whole caption and ripple")
                if frame == 36 {
                    #expect(feed.visible.map(\.text) == [message])
                    let plate = try #require(stack.backdrops.first?.frame)
                    #expect(plate.height > options.fontSize + 14, "Leave room for the CJK glyphs and the vertical padding")
                }
                stack.frame = CGRect(origin: .zero, size: box.size)
                // Capture the transparent renderer separately: its clear pass must
                // not erase the demo backdrop when compositing the final image.
                let caption = try #require(stack.bitmapImageRepForCachingDisplay(in: stack.bounds))
                stack.cacheDisplay(in: stack.bounds, to: caption)
                bytes.draw(try #require(caption.cgImage), in: box)
            }
            let frameImage = try #require(bytes.makeImage())
            let image = try #require(NSBitmapImageRep(cgImage: frameImage).representation(using: .png, properties: [:]))
            try image.write(to: directory.appendingPathComponent(String(format: "%03d.png", frame)))
        }
    }
}
