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
    private var lastActivation: (time: TimeInterval, category: CompanionContext, process: Int32)?
    private struct Visit {
        let entered, ended: TimeInterval
        let category: CompanionContext
        let process: Int32
        var duration: TimeInterval { ended - entered }
    }
    private var visits: [Visit] = []

    public struct Cue: Equatable {
        public enum Kind: String {
            case quickReturn = "quick_return", sustainedSwitch = "sustained_switch", backAndForth = "back_and_forth", sequence
        }
        public let kind: Kind
        public let detail: String
    }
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
            visits.removeAll { uptime - $0.ended > Self.horizon }
            if let last = lastActivation {
                guard last.process != process else { return false }
                let elapsed = uptime - last.time
                if elapsed >= 1 {
                    visits.append(Visit(entered: max(last.time, uptime - Self.horizon), ended: uptime,
                                        category: last.category, process: last.process))
                    if visits.count > Self.recentLimit { visits.removeFirst() }
                }
                if learn, (2...Self.horizon).contains(elapsed) {
                    habits.record(from: last.category, to: category, date: date)
                }
            }
            lastActivation = (uptime, category, process)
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

    /// Use foreground intervals, not input or idle time. Only recent completed visits are compared.
    public func cue(at uptime: TimeInterval, foreground process: Int32) -> Cue? {
        guard let current = lastActivation, current.process == process,
              (0...Self.horizon).contains(uptime - current.time) else { return nil }
        let recentVisits = visits.filter { $0.ended >= uptime - Self.horizon && $0.ended <= current.time }
        guard let previous = recentVisits.last, previous.ended == current.time else { return nil }
        let label = { (category: CompanionContext) in category == .other ? "另一类应用（未知类别）" : category.rawValue }
        // A-B-A-B, with an actual dwell in all three completed visits, not just rapid focus churn.
        let tail = Array(recentVisits.suffix(3))
        if tail.count == 3, tail[0].ended == tail[1].entered, tail[1].ended == tail[2].entered,
           tail[0].process == tail[2].process, tail[1].process == current.process, tail[0].process != current.process,
           tail.allSatisfy({ (4...60).contains($0.duration) }), tail[0].category != .other || current.category != .other {
            let pair = tail[0].category == current.category ? "两个不同的\(label(current.category))应用" : "\(label(tail[0].category))和\(label(current.category))"
            return Cue(kind: .backAndForth, detail: "在\(pair)之间往返了几次，每次前台停留数秒到约一分钟")
        }
        if let origin = recentVisits.dropLast().last, origin.ended == previous.entered,
           origin.process == current.process, origin.category != .other, previous.category != .other,
           origin.duration >= 60, (3...25).contains(previous.duration) {
            return Cue(kind: .quickReturn, detail: "\(label(origin.category))在前台至少一分钟，中途短暂切到\(label(previous.category))，随后回到原处")
        }
        if previous.duration >= 90, uptime - current.time >= 15, previous.category != current.category,
           previous.category != .other, current.category != .other {
            return Cue(kind: .sustainedSwitch, detail: "\(label(previous.category))在前台停留较久，随后\(label(current.category))在前台也已超过十几秒")
        }
        if let origin = recentVisits.dropLast().last, origin.ended == previous.entered,
           origin.duration >= 8, previous.duration >= 8, uptime - current.time >= 8,
           Set([origin.category, previous.category, current.category]).count == 3,
           ![origin.category, previous.category, current.category].contains(.other) {
            return Cue(kind: .sequence, detail: "先后在\(label(origin.category))、\(label(previous.category))和\(label(current.category))各停留了一会儿，不是瞬间扫过")
        }
        return nil
    }

    public mutating func breakSequence() { lastActivation = nil; lastWindow = nil; visits.removeAll(); recent.removeAll() }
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
