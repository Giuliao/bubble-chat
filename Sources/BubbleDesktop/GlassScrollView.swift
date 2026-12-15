import AppKit
import SwiftUI

/// Use inside the translucent chat panel. Keep the system's scrollbar visibility,
/// geometry, knob drawing and mouse tracking; only the track should show the glass beneath it.
public struct GlassScrollView<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        ScrollView {
            content.background {
                ScrollerInstaller().frame(width: 0, height: 0)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

private final class GlassScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override var isOpaque: Bool { false }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
}

/// Attach from inside the scroll content, so nested Markdown scrollers and other
/// windows keep their own style. Never search the window's view hierarchy.
private struct ScrollerInstaller: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            installIfNeeded()
        }

        func installIfNeeded() {
            guard let scroll = enclosingScrollView, let original = scroll.verticalScroller,
                  !(original is GlassScroller) else { return }
            let replacement = GlassScroller(frame: original.frame)
            replacement.controlSize = original.controlSize
            scroll.verticalScroller = replacement
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.installIfNeeded() }
}
