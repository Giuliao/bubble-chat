import VoiceFeature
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
    private let transcript = VoiceTranscriptSignal()
    private var recording = false
    private var showingTurn = false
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

    func showRecording(hint: String) {
        guard let screen else { hide(); return }
        signal.feedback = VoiceFeedback(); signal.time = 0; recording = true; showingTurn = true
        transcript.lines = []; transcript.stage = nil; transcript.hint = hint
        transcript.width = min(310, max(1, screen.visibleFrame.width - 40))
        transcript.height = 0
        let host = NSHostingView(rootView: VoiceTurnView(transcript: transcript, meter: signal, prefs: prefs))
        host.sizingOptions = []
        present(host, size: turnSize, screen: screen)
    }

    private var turnSize: NSSize {
        NSSize(width: transcript.width, height: VoiceFeedback.capsuleSize.height + 17 + (transcript.height > 0 ? transcript.height + 8 : 0))
    }

    func updateTranscript(_ lines: [String]) {
        guard showingTurn, let screen, transcript.lines != lines else { return }
        // Measure wrapped text for a bottom-anchored stack with a bounded footprint.
        let maxHeight = min(230, max(48, screen.visibleFrame.height * 0.40))
        let width = max(1, transcript.width - 28)
        let height = lines.reduce(CGFloat(0)) { total, line in
            let text = NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 13)])
            let rect = text.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
            return total + ceil(rect.height) + 21
        }
        transcript.height = min(maxHeight, height)
        transcript.lines = lines
        panel.setFrame(VoiceFeedback.dockFrame(content: turnSize, screen: screen.frame, usable: screen.visibleFrame), display: true)
    }

    func setStage(_ stage: String, hint: String) {
        guard showingTurn else { return }
        recording = false; transcript.stage = stage; transcript.hint = hint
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
        hide()
        let width = min(236, max(1, screen.visibleFrame.width - 40))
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
        recording = false; showingTurn = false
        transcript.lines = []; transcript.height = 0; transcript.stage = nil; transcript.hint = ""
        guard panel.contentView != nil else { return }
        panel.orderOut(nil); panel.contentView = nil
    }
}

private final class VoiceMeterSignal: ObservableObject {
    @Published var feedback = VoiceFeedback()
    var time: TimeInterval = 0
}

private final class VoiceTranscriptSignal: ObservableObject {
    @Published var lines: [String] = []
    @Published var stage: String?
    @Published var hint = ""
    @Published var height: CGFloat = 0
    var width: CGFloat = 310
}

private struct VoiceTurnView: View {
    @ObservedObject var transcript: VoiceTranscriptSignal
    let meter: VoiceMeterSignal
    let prefs: BubblePreferences
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private let bottom = "voice-latest"

    var body: some View {
        VStack(spacing: 0) {
            if transcript.height > 0 {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(transcript.lines.indices, id: \.self) { index in
                                Text(verbatim: transcript.lines[index]).font(.system(size: 13))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 11).padding(.vertical, 7)
                                    .modifier(VoiceSurface(prefs: prefs, radius: 12))
                                    .transition(.asymmetric(insertion: .offset(y: 8).combined(with: .opacity), removal: .identity))
                            }
                            Color.clear.frame(height: 1).id(bottom)
                        }.frame(maxWidth: .infinity)
                            .padding(.horizontal, 3)
                            .animation(reducedMotion ? nil : .easeOut(duration: 0.16), value: transcript.lines.count)
                    }.scrollIndicators(.hidden)
                        .onAppear { scroll.scrollTo(bottom, anchor: .bottom) }
                        .onChange(of: transcript.lines) { _ in scroll.scrollTo(bottom, anchor: .bottom) }
                }.frame(height: transcript.height)
                    .padding(.bottom, 8)
            }
            if let stage = transcript.stage {
                Text(verbatim: stage).font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 12).frame(height: VoiceFeedback.capsuleSize.height)
                    .modifier(VoiceSurface(prefs: prefs, radius: 13))
            } else {
                VoiceMeter(signal: meter, prefs: prefs)
                    .frame(width: VoiceFeedback.capsuleSize.width, height: VoiceFeedback.capsuleSize.height)
                    .accessibilityLabel("正在录音")
                    .modifier(VoiceSurface(prefs: prefs, radius: 13))
            }
            Text(verbatim: transcript.hint).font(.system(size: 9, weight: .medium))
                .padding(.horizontal, 8).frame(height: 14)
                .modifier(VoiceSurface(prefs: prefs, radius: 7))
                .padding(.top, 3)
        }.frame(width: transcript.width)
            .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

private struct VoiceMeter: View {
    @ObservedObject var signal: VoiceMeterSignal
    @ObservedObject var prefs: BubblePreferences
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = Color(nsColor: prefs.value.accent(dark: scheme == .dark).native)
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
