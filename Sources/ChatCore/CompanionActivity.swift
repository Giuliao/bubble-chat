import Foundation

public struct CompanionActivity {
    public struct Signal: Equatable {
        public let category: CompanionContext
        public let event: CompanionEvent
        let process: Int32 // ephemeral, only used to distinguish apps within one request
    }
    public static let recentLimit = 8
    public static let horizon: TimeInterval = 300
    private var recent: [(time: TimeInterval, signal: Signal)] = []
    private var lastActivation: (time: TimeInterval, category: CompanionContext)?
    private var lastWindow: (time: TimeInterval, process: Int32)?

    public init() {}

    /// Eligibility does not depend on being in the known-app table. Bundle identifiers never leave the caller.
    public static func category(bundleID: String?, regular: Bool, ownProcess: Bool) -> CompanionContext? {
        guard regular, !ownProcess else { return nil }
        switch bundleID?.lowercased() {
        case "com.apple.passwords", "com.apple.keychainaccess", "com.apple.loginwindow", "com.1password.1password", "com.bitwarden.desktop": return nil
        default: return bundleID.flatMap(CompanionContext.init(bundleID:)) ?? .other
        }
    }

    @discardableResult public mutating func observe(_ category: CompanionContext, event: CompanionEvent, process: Int32,
                                                     uptime: TimeInterval, date: Date, habits: inout CompanionHabits,
                                                     learn: Bool) -> Bool {
        recent.removeAll { uptime - $0.time > Self.horizon }
        switch event {
        case .applicationActivated:
            if learn, let last = lastActivation, (2...Self.horizon).contains(uptime - last.time) {
                habits.record(from: last.category, to: category, date: date)
            }
            lastActivation = (uptime, category)
            lastWindow = nil
        case .windowFocused:
            if let last = lastWindow, last.process == process, uptime - last.time < 2 { return false }
            lastWindow = (uptime, process)
        }
        recent.append((uptime, Signal(category: category, event: event, process: process)))
        if recent.count > Self.recentLimit { recent.removeFirst() }
        return true
    }

    public func snapshot(at uptime: TimeInterval) -> [Signal] {
        recent.filter { (0...Self.horizon).contains(uptime - $0.time) }.map(\.signal)
    }

    public mutating func breakSequence() { lastActivation = nil; lastWindow = nil }
}

/// Rolling day buckets of category transitions only: no app names, identifiers, titles or raw events.
public struct CompanionHabits: Codable, Equatable {
    public struct Pattern: Codable, Equatable {
        public let from: CompanionContext
        public let to: CompanionContext
    }
    private struct Bucket: Codable, Equatable {
        let day: Int
        let pattern: Pattern
        var count: Int
    }
    private static let days = 7
    private static let dailyCap = 8
    private var buckets: [Bucket] = []
    public init() {}

    private static func day(_ date: Date) -> Int { Int(floor(date.timeIntervalSince1970 / 86_400)) }
    public mutating func prune(at date: Date) {
        let day = Self.day(date)
        buckets.removeAll { !(day - Self.days + 1...day).contains($0.day) }
    }
    public mutating func record(from: CompanionContext, to: CompanionContext, date: Date) {
        prune(at: date)
        guard from != to, from != .other, to != .other else { return }
        let pattern = Pattern(from: from, to: to), day = Self.day(date)
        if let index = buckets.firstIndex(where: { $0.day == day && $0.pattern == pattern }) {
            if buckets[index].count < Self.dailyCap { buckets[index].count += 1 }
        } else { buckets.append(Bucket(day: day, pattern: pattern, count: 1)) }
    }
    public func patterns(relatedTo recent: [CompanionActivity.Signal], at date: Date) -> [Pattern] {
        let categories = Set(recent.map(\.category)), day = Self.day(date)
        let candidates = buckets.filter { (day - Self.days + 1...day).contains($0.day) && categories.contains($0.pattern.from) && categories.contains($0.pattern.to) }
        return Dictionary(grouping: candidates, by: { $0.pattern.from.rawValue + ":" + $0.pattern.to.rawValue }).sorted { a, b in
            let left = a.value.reduce(0) { $0 + $1.count }, right = b.value.reduce(0) { $0 + $1.count }
            return left == right ? a.key < b.key : left > right
        }.compactMap { entry in
            guard Set(entry.value.map(\.day)).count >= 2, entry.value.reduce(0, { $0 + $1.count }) >= 3 else { return nil }
            return entry.value.first?.pattern
        }.prefix(2).map { $0 }
    }
}
