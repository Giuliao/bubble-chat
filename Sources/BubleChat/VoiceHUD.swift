import AppKit
import SwiftUI
import ChatCore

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
    private var meter: VoiceIsland?
    private var screen: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main
    }

    func showRecording() {
        guard let screen else { hide(); return }
        let meter = VoiceIsland(frame: .zero)
        meter.setAccessibilityElement(true)
        meter.setAccessibilityLabel("正在听，松开即停止录音")
        self.meter = meter; last = nil
        let size = NSSize(width: 168, height: 37)
        panel.contentView = meter
        panel.setFrame(VoiceFeedback.dockFrame(content: size, screen: screen.frame, usable: screen.visibleFrame), display: true)
        panel.orderFrontRegardless()
    }

    func updateLevel(_ level: Double) { meter?.update(level) }

    func show(_ title: String, _ detail: String, symbol: String) {
        guard let screen else { hide(); return }
        meter = nil
        if let last, last.title == title, last.detail == detail, last.symbol == symbol, panel.isVisible { return }
        let width = min(430, max(1, screen.visibleFrame.width - 40))
        let host = NSHostingView(rootView: VoiceCard(title: title, detail: detail, symbol: symbol).frame(width: width))
        let size = NSSize(width: width, height: host.fittingSize.height)
        let area = screen.visibleFrame
        panel.contentView = host
        panel.setFrame(VoiceFeedback.dockFrame(content: size, screen: screen.frame, usable: area), display: true)
        panel.orderFrontRegardless()
        last = (title, detail, symbol)
    }
    func hide() {
        guard last != nil || meter != nil else { return }
        panel.orderOut(nil); panel.contentView = nil; last = nil; meter = nil
    }
}

/// Draw only while the audio tap is producing level samples; no timer or screen capture.
private final class VoiceIsland: NSView {
    private var feedback = VoiceFeedback()
    private var sampleTime: TimeInterval = 0

    func update(_ level: Double) {
        sampleTime = ProcessInfo.processInfo.systemUptime
        feedback.update(level: level, at: sampleTime)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let capsule = bounds.insetBy(dx: 1, dy: 1)
        NSColor(srgbRed: 0.055, green: 0.066, blue: 0.078, alpha: 1).setFill()
        let shell = NSBezierPath(roundedRect: capsule, xRadius: capsule.height / 2, yRadius: capsule.height / 2)
        shell.fill()
        NSColor.white.withAlphaComponent(0.20).setStroke()
        shell.lineWidth = 1; shell.stroke()

        let mint = NSColor(srgbRed: 0.52, green: 0.94, blue: 0.80, alpha: 1)
        let midY = bounds.midY
        mint.setFill()
        NSBezierPath(ovalIn: NSRect(x: 13, y: midY - 2.5, width: 5, height: 5)).fill()
        let caption = NSAttributedString(string: "正在听", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white
        ])
        caption.draw(at: NSPoint(x: 24, y: midY - ceil(caption.size().height) / 2))

        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let center = bounds.maxX - 51
        for (index, weight) in [0.27, 0.52, 0.87, 1.0, 0.72, 0.48, 0.30].enumerated() {
            let motion = reduced ? 1 : 0.76 + 0.24 * sin(sampleTime * 13 + Double(index) * 1.2)
            let height = 3 + 17 * weight * feedback.level * motion
            let x = center - 3 * 6 + CGFloat(index) * 6
            mint.withAlphaComponent(0.66 + feedback.level * 0.34).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: midY - height / 2, width: 2.5, height: height), xRadius: 1.25, yRadius: 1.25).fill()
        }
        guard !reduced else { return }
        for particle in feedback.particles {
            let progress = min(1, max(0, (sampleTime - particle.born) / VoiceFeedback.lifetime))
            let diameter = 2.2 + particle.strength * 2.1
            let x = center + 23 + CGFloat(particle.lane % 3) * 3 - progress * 11
            let y = midY - 9 + progress * 21 + CGFloat(particle.lane % 2) * 2
            mint.withAlphaComponent((1 - progress) * 0.82).setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: x, y: y, width: diameter, height: diameter))
            ring.lineWidth = 0.8; ring.stroke()
        }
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
