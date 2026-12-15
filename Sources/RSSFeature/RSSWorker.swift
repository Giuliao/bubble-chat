import Foundation

public struct RSSOptions: Codable, Sendable {
    public var enabled = false
    public var feeds: [FeedSubscription] = []
    private var schedule: RSSDeliverySchedule?
    public var deliverySchedule: RSSDeliverySchedule {
        get { schedule ?? RSSDeliverySchedule() }
        set { schedule = newValue }
    }
    public init() {}
}

public struct FeedStatus: Sendable {
    public let title: String
    public let checked: Date?
    public let failed: Bool
    public let preview: [String] // memory-only baseline preview
}

/// Serializes database access while allowing bounded concurrent HTTP requests.
public actor RSSWorker {
    private let root: URL
    private var database: RSSStore?
    private var previews: [UUID: [String]] = [:]
    private var checking = false
    private let fetchFeed: @Sendable (FeedSubscription, FeedValidators) async throws -> FeedFetchResult
    public init(root: URL) {
        self.root = root; fetchFeed = { try await FeedFetcher().fetch($0, validators: $1) }
    }
    init(root: URL, fetch: @escaping @Sendable (FeedSubscription, FeedValidators) async throws -> FeedFetchResult) {
        self.root = root; fetchFeed = fetch
    }

    private func store() throws -> RSSStore {
        if let database { return database }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let db = try RSSStore(url: root.appendingPathComponent("rss.sqlite3"))
        database = db
        return db
    }

    public func fetch(_ feeds: [FeedSubscription], force: Bool, now: Date = Date()) async throws -> [UUID: FeedStatus] {
        guard !checking else { return try status(feeds) }
        checking = true; defer { checking = false }
        let db = try store()
        let jobs = try feeds.filter(\.enabled).compactMap { feed -> (FeedSubscription, FeedState)? in
            let state = try db.state(feed.id)
            return force || state.next <= now ? (feed, state) : nil
        }
        for start in stride(from: 0, to: jobs.count, by: 3) {
            try Task.checkCancellation()
            let outcomes = await withTaskGroup(of: (UUID, FeedState, FeedFetchResult?).self) { group in
                for (feed, state) in jobs[start..<min(start + 3, jobs.count)] {
                    group.addTask { [fetchFeed] in (feed.id, state, try? await fetchFeed(feed, state.validators)) }
                }
                var values: [(UUID, FeedState, FeedFetchResult?)] = []
                for await value in group { values.append(value) }
                return values
            }
            try Task.checkCancellation()
            for (id, old, outcome) in outcomes {
                var state = old
                state.checked = now
                state.failures = outcome == nil ? min(5, state.failures + 1) : 0
                state.next = now.addingTimeInterval(outcome == nil ? min(14_400, 1_800 * pow(2, Double(state.failures))) : 1_800)
                if case let .updated(document, validators) = outcome {
                    state.title = document.title; state.validators = validators
                    let baseline = !state.initialized
                    state.initialized = true
                    try db.ingest(document.articles, state: state, feed: id, baseline: baseline)
                    if baseline { previews[id] = document.articles.prefix(3).map(\.title) }
                } else { try db.put(state, feed: id) }
            }
        }
        return try status(feeds)
    }
    public func status(_ feeds: [FeedSubscription]) throws -> [UUID: FeedStatus] {
        let db = try store()
        return try Dictionary(uniqueKeysWithValues: feeds.map {
            let value = try db.state($0.id)
            return ($0.id, FeedStatus(title: value.title, checked: value.checked, failed: value.failures > 0, preview: previews[$0.id] ?? []))
        })
    }
    private var historyCache: [RSSHistoryEntry]?
    public func history() throws -> [RSSHistoryEntry] {
        if let historyCache { return historyCache }
        let entries = try store().historyIndex()
        historyCache = entries
        return entries
    }
    public func detail(_ id: UUID) throws -> RSSDigest? { try store().detail(id) }

    public func process(ports: RSSPorts, force: Bool, enabledFeeds: Set<UUID>, now: Date = Date(), gate: RSSDeliveryGate = RSSDeliveryGate()) async throws {
        guard !processing else { return }
        processing = true; defer { processing = false }
        let db = try store()
        if !force, let last = try db.lastDelivery(), now.timeIntervalSince(last) < 3_600 { return }
        var record = try db.pendingDigest()
        if record == nil {
            let articles = try db.pending(feeds: enabledFeeds)
            guard !articles.isEmpty, force || now >= retryModelAt, await gate.allows() else { return }
            await ports.trace("rss digest_requested count=\(articles.count)")
            try Task.checkCancellation()
            guard await gate.allows() else { return }
            do {
                // Keep the model input bounded; all articles from the batch remain in local history.
                let response = try await ports.summarize(DigestBuilder.prompt(articles))
                try Task.checkCancellation()
                let digest = try DigestBuilder.build(response, articles: articles, now: now)
                try db.stage(digest)
                record = StoredDigest(digest: digest)
                retryModelAt = .distantPast
            } catch {
                if !Task.isCancelled { retryModelAt = now.addingTimeInterval(1_800); await ports.trace("rss digest_failed") }
                throw error
            }
        }
        try Task.checkCancellation()
        guard var record, force || now >= retryDeliveryAt else { return }
        // Once a write is attempted, never fall forward to a different session by accident.
        let readyTarget = await ports.session()
        guard let target = record.target ?? readyTarget else {
            return
        }
        guard await gate.allows() else { return }
        try Task.checkCancellation()
        if record.target == nil { record = try db.bind(record, target: target) }
        let result = await ports.deliver(record.digest, target, gate)
        switch result {
        case .committed, .recovered:
            let deliveredAt = Date()
            try db.finish(record.digest.id, at: deliveredAt)
            historyCache = nil
            retryDeliveryAt = .distantPast
            await ports.published(record.digest, target, deliveredAt, result == .committed, gate)
            await ports.trace("rss digest_delivered")
        case .wait: break
        case .retry: retryDeliveryAt = now.addingTimeInterval(120)
        }
    }
    private var processing = false
    private var retryModelAt = Date.distantPast
    private var retryDeliveryAt = Date.distantPast
}
