import Foundation
import CoreGraphics

/// Pure rules shared by the recording HUD and tests. No audio or transcript is retained here.
public struct VoiceFeedback {
    public struct Particle: Equatable {
        public let born: TimeInterval
        public let strength: Double
        public let lane: Int
    }
    public private(set) var level = 0.0
    public private(set) var particles: [Particle] = []
    private var lastEmission: TimeInterval?
    private var serial = 0
    public static let lifetime: TimeInterval = 0.68
    public static let capsuleSize = CGSize(width: 88, height: 26)
    public init() {}

    public static func normalizedLevel(rms: Double) -> Double {
        guard rms.isFinite, rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(1, max(0, (decibels + 52) / 42))
    }
    public static func emissionInterval(for level: Double) -> TimeInterval? {
        guard level.isFinite, level >= 0.12 else { return nil }
        return 0.36 - 0.285 * min(1, level)
    }
    public mutating func update(level input: Double, at time: TimeInterval) {
        let target = input.isFinite ? min(1, max(0, input)) : 0
        level += (target - level) * (target > level ? 0.58 : 0.23)
        particles.removeAll { time - $0.born >= Self.lifetime }
        guard let interval = Self.emissionInterval(for: level), lastEmission.map({ time - $0 >= interval }) ?? true else { return }
        lastEmission = time
        particles.append(Particle(born: time, strength: level, lane: serial % 5))
        serial += 1
    }
    public static func dockFrame(content size: CGSize, screen: CGRect, usable area: CGRect) -> CGRect {
        let center = screen.midX - size.width / 2
        let x = max(area.minX, min(center, area.maxX - size.width))
        // Leave clearance for an auto-hidden bottom Dock, whose height is not in visibleFrame.
        let gap: CGFloat = area.minY - screen.minY > 1 ? 12 : 72
        return CGRect(x: x.rounded(), y: min(area.maxY - size.height, area.minY + gap), width: size.width, height: size.height)
    }
}

/// Only fixed categories and numeric codes are exposed; never forward system error messages.
public enum LocalSpeechIssue: String {
    case dictationDisabled, recognition

    public init(error: NSError) {
        var current: NSError? = error
        for _ in 0..<5 {
            guard let item = current else { break }
            if item.domain == "kLSRErrorDomain" && item.code == 201 {
                self = .dictationDisabled; return
            }
            current = item.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        self = .recognition
    }
}

public enum VoicePermission: String {
    case pending, allowed, denied, restricted
    public var canRequest: Bool { self == .pending }
}
