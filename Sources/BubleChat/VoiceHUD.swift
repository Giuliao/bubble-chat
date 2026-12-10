import AppKit
import SwiftUI

@MainActor final class VoiceHUD {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private lazy var panel: Panel = {
        let window = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true
        window.ignoresMouseEvents = true; window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false
        window.level = .statusBar; window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return window
    }()
    private var last: (title: String, detail: String, symbol: String)?
    func show(_ title: String, _ detail: String, symbol: String) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { hide(); return }
        if let last, last.title == title, last.detail == detail, last.symbol == symbol, panel.isVisible { return }
        let width = min(430, max(1, screen.visibleFrame.width - 40))
        let host = NSHostingView(rootView: VoiceCard(title: title, detail: detail, symbol: symbol).frame(width: width))
        let size = NSSize(width: width, height: host.fittingSize.height)
        let area = screen.visibleFrame
        panel.contentView = host
        panel.setFrame(NSRect(x: area.midX - size.width / 2, y: area.minY + 26, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        last = (title, detail, symbol)
    }
    func hide() {
        guard last != nil else { return }
        panel.orderOut(nil); panel.contentView = nil; last = nil
    }
}

private struct VoiceCard: View {
    let title, detail, symbol: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: symbol).font(.headline)
            Text(verbatim: detail).font(.callout).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.secondary.opacity(0.3)))
    }
}
