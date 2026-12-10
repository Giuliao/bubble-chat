import AppKit
import SwiftUI
import ChatCore
import BubbleDesktop

@MainActor final class VoiceHUD {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private let prefs: BubblePreferences
    private let signal = VoiceMeterSignal()
    private var recording = false
    init(prefs: BubblePreferences) { self.prefs = prefs }

    private lazy var panel: Panel = {
        let window = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
        window.ignoresMouseEvents = true; window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false
        window.level = .statusBar; window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return window
    }()
    // NSScreen.main follows the key window; the first screen is the primary display.
    private var screen: NSScreen? { NSScreen.screens.first }

    func showRecording() {
        guard let screen else { hide(); return }
        signal.feedback = VoiceFeedback(); signal.time = 0; recording = true
        let size = VoiceFeedback.capsuleSize
        let view = VoiceMeter(signal: signal).frame(width: size.width, height: size.height)
            .accessibilityLabel("正在录音，再按一次录音快捷键停止")
            .modifier(VoiceSurface(prefs: prefs, radius: size.height / 2))
        present(NSHostingView(rootView: view), size: size, screen: screen)
    }

    func updateLevel(_ level: Double) {
        guard recording else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var feedback = signal.feedback
        feedback.update(level: level, at: now)
        signal.time = now; signal.feedback = feedback
    }

    func show(_ title: String, _ detail: String, symbol: String) {
        guard let screen else { hide(); return }
        recording = false
        let width = min(title.hasPrefix("转写预览") ? 320 : 236, max(1, screen.visibleFrame.width - 40))
        let view = VoiceCard(title: title, detail: detail, symbol: symbol).frame(width: width)
            .modifier(VoiceSurface(prefs: prefs, radius: 12))
        let host = NSHostingView(rootView: view)
        present(host, size: NSSize(width: width, height: host.fittingSize.height), screen: screen)
    }
    private func present(_ view: NSView, size: CGSize, screen: NSScreen) {
        panel.contentView = view
        panel.setFrame(VoiceFeedback.dockFrame(content: size, screen: screen.frame, usable: screen.visibleFrame), display: true)
        panel.orderFrontRegardless()
    }
    func hide() {
        recording = false
        guard panel.contentView != nil else { return }
        panel.orderOut(nil); panel.contentView = nil
    }
}

private final class VoiceMeterSignal: ObservableObject {
    @Published var feedback = VoiceFeedback()
    var time: TimeInterval = 0
}

private struct VoiceMeter: View {
    @ObservedObject var signal: VoiceMeterSignal
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = scheme == .dark ? Color(red: 0.52, green: 0.94, blue: 0.80) : Color(red: 0.04, green: 0.42, blue: 0.32)
        let time = signal.time, feedback = signal.feedback
        return HStack(spacing: 7) {
            Image(systemName: "mic.fill").font(.system(size: 9, weight: .semibold)).foregroundStyle(accent)
            Canvas { context, size in
                let center = size.width / 2 - 4, mid = size.height / 2
                for (index, weight) in [0.39, 0.72, 1.0, 0.78, 0.42].enumerated() {
                    let motion = reduced ? 1 : 0.78 + 0.22 * sin(time * 13 + Double(index) * 1.2)
                    let height = 2.5 + 12 * weight * feedback.level * motion
                    let rect = CGRect(x: center - 10 + CGFloat(index) * 5, y: mid - height / 2, width: 2.2, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.1), with: .color(accent))
                }
                guard !reduced else { return }
                for p in feedback.particles {
                    let progress = min(1, max(0, (time - p.born) / VoiceFeedback.lifetime))
                    let diameter = 1.6 + p.strength * 2
                    let rect = CGRect(x: center + 15 + CGFloat(p.lane % 3) * 2.5 - progress * 3,
                                      y: mid + 4 - progress * 13, width: diameter, height: diameter)
                    context.stroke(Path(ellipseIn: rect), with: .color(accent.opacity((1 - progress) * 0.85)), lineWidth: 0.75)
                }
            }.frame(width: 51, height: 20)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct VoiceSurface: ViewModifier {
    @ObservedObject var prefs: BubblePreferences
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduced

    func body(content: Content) -> some View {
        let display = prefs.value.forDisplay(systemDark: scheme == .dark, reduceTransparency: reduced)
        let shape = RoundedRectangle(cornerRadius: radius)
        return content.foregroundStyle(Color(nsColor: display.textColor.native))
            .background {
                ZStack {
                    if display.bubbleFrostedGlass { VoiceGlass(radius: radius).accessibilityHidden(true) }
                    shape.fill(Color(nsColor: display.bezelColor.native))
                }.allowsHitTesting(false)
            }
            .overlay(shape.strokeBorder(Color(nsColor: display.textColor.native).opacity(0.19), lineWidth: 1).allowsHitTesting(false))
    }
}

private struct VoiceGlass: NSViewRepresentable {
    let radius: CGFloat
    func makeNSView(context: Context) -> FrostedBackdrop {
        let glass = FrostedBackdrop(); glass.roundCorners(radius); return glass
    }
    func updateNSView(_ view: FrostedBackdrop, context: Context) { view.roundCorners(radius) }
}

private struct VoiceCard: View {
    let title, detail, symbol: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold))
            if !detail.isEmpty {
                Text(verbatim: detail).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
    }
}
