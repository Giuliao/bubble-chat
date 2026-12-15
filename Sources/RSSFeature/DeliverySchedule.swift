import Foundation

/// Scheduling is local. The model never receives time zone, idle time, or lock state.
public struct RSSDeliverySchedule: Codable, Equatable, Sendable {
    public var timeZoneID: String? // nil follows macOS as its time zone changes
    public var quietStartHour = 23
    public var quietEndHour = 8
    public static let maximumIdle: TimeInterval = 5 * 60

    public init() {}

    public func timeZone(system: TimeZone = .autoupdatingCurrent) -> TimeZone {
        timeZoneID.flatMap(TimeZone.init(identifier:)) ?? system
    }

    public func isQuiet(at date: Date, systemTimeZone: TimeZone = .autoupdatingCurrent) -> Bool {
        let start = min(23, max(0, quietStartHour)), end = min(23, max(0, quietEndHour))
        guard start != end else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone(system: systemTimeZone)
        let hour = calendar.component(.hour, from: date)
        return start < end ? (start..<end).contains(hour) : hour >= start || hour < end
    }

    public func allowsAutomaticPush(at date: Date, desktopAvailable: Bool, idle: TimeInterval?,
                                    systemTimeZone: TimeZone = .autoupdatingCurrent) -> Bool {
        guard desktopAvailable, let idle, idle.isFinite, idle >= 0, idle < Self.maximumIdle else { return false }
        return !isQuiet(at: date, systemTimeZone: systemTimeZone)
    }
}

/// Read the current conditions at every boundary, not a snapshot from before model generation.
public struct RSSDeliveryGate: Sendable {
    private let check: @MainActor @Sendable () -> Bool
    public init(_ check: @escaping @MainActor @Sendable () -> Bool = { true }) { self.check = check }
    @MainActor public func allows() -> Bool { check() }
}
