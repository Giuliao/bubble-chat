import AppKit
import SwiftUI
import Testing
@testable import BubbleDesktop

@MainActor
struct GlassScrollViewTests {
    private func firstScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { self.firstScroll(in: $0) }.first
    }

    @Test func nativeTrackStaysClearWhileKnobStillScrolls() throws {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: GlassScrollView {
            LazyVStack {
                ForEach(0..<50) { Text("Row \($0)").frame(height: 30) }
            }
        }.frame(width: 260, height: 180))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 180),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let scroll = try #require(firstScroll(in: host))
        for style in [NSScroller.Style.legacy, .overlay] {
            scroll.scrollerStyle = style
            scroll.layoutSubtreeIfNeeded()
            let bar = try #require(scroll.verticalScroller)
            #expect(bar.scrollerStyle == style)
            #expect(!bar.isOpaque)
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: name)
                for highlighted in [false, true] {
                    // Test AppKit's normal and active track drawing against a clear bitmap.
                    let image = NSImage(size: CGSize(width: 16, height: 64), flipped: false) { rect in
                        bar.drawKnobSlot(in: rect, highlight: highlighted)
                        return true
                    }
                    let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
                    #expect(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.alphaComponent == 0)
                }
            }
            let knob = bar.rect(for: .knob)
            #expect(!knob.isEmpty)
            let before = scroll.contentView.bounds.origin.y
            let center = bar.convert(NSPoint(x: knob.midX, y: knob.midY), to: nil)
            #expect(bar.testPart(center) == .knob)
            bar.setAccessibilityValue(NSNumber(value: bar.doubleValue < 0.5 ? 0.8 : 0.2))
            #expect(scroll.contentView.bounds.origin.y != before)
        }
    }
}
