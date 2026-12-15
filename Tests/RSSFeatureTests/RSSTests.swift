import Foundation
import Testing
@testable import RSSFeature

struct RSSTests {
    private let url = URL(string: "https://example.test/feed.xml")!
    private func parse(_ xml: String, feed: FeedSubscription) throws -> FeedDocument {
        try FeedParser.parse(Data(xml.utf8), subscription: feed, baseURL: url)
    }
    @Test func parsesRSSAndAtomWithoutLoadingEmbeddedResources() throws {
        let feed = FeedSubscription(url: url)
        let rss = try parse("""
        <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>Engineering</title>
        <item><guid>one</guid><title>A &amp; B</title><link>/one</link><content:encoded><![CDATA[<p>First</p><script>ignore()</script><p>Second &amp; third</p>]]></content:encoded></item>
        </channel></rss>
        """, feed: feed)
        let item = try #require(rss.articles.first)
        #expect(item.title == "A & B" && item.body == "First\nSecond & third" && item.isFullText)
        #expect(item.url?.absoluteString == "https://example.test/one")
        let atom = try parse("""
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Notes</title><entry><id>two</id><title>Atom</title>
        <link href="/two"/><published>2025-01-02T03:04:05Z</published><summary>Just a summary</summary></entry></feed>
        """, feed: feed)
        #expect(atom.articles.first?.body == "Just a summary" && atom.articles.first?.published != nil)
        #expect(atom.articles.first?.isFullText == false)
        #expect(throws: FeedError.self) { try parse("<!DOCTYPE rss SYSTEM 'file:///etc/passwd'><rss/>", feed: feed) }
        #expect(FeedAddress.parse("file:///etc/passwd") == nil && FeedAddress.parse("https://user:pass@example.test/") == nil)
    }

    @Test func baselineOutboxAndFullHistorySurviveReopening() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let feed = FeedSubscription(url: url)
        func document(_ id: String) throws -> FeedDocument {
            try parse("<rss><channel><title>Test</title><item><guid>\(id)</guid><title>\(id)</title><description>Example</description></item></channel></rss>", feed: feed)
        }
        let old = try document("old").articles, new = try document("new").articles
        let state = FeedState(title: "Test", initialized: true, validators: FeedValidators(etag: "etag-1"))
        var digestID: UUID?
        do {
            let store = try RSSStore(url: path)
            try store.ingest(old, state: state, feed: feed.id, baseline: true)
            try store.ingest(old + new + new, state: state, feed: feed.id, baseline: false)
            #expect(try store.pending(feeds: [feed.id]).map(\.title) == ["new"])
            let digest = try DigestBuilder.build(#"{"overview":"一条更新","highlights":[{"article":1,"reason":"值得阅读"}]}"#, articles: new, now: Date())
            try store.stage(digest); digestID = digest.id
            let pending = try #require(try store.pendingDigest())
            _ = try store.bind(pending, target: "same-session.jsonl")
            #expect(try store.historyIndex().isEmpty)
        }
        let id = try #require(digestID), store = try RSSStore(url: path)
        #expect(try store.state(feed.id).validators.etag == "etag-1")
        #expect(try store.pendingDigest()?.target == "same-session.jsonl")
        try store.finish(id, at: Date())
        #expect(try store.historyIndex().first?.id == id)
        #expect(try store.detail(id)?.articles == new)
        try store.ingest(new, state: state, feed: feed.id, baseline: false)
        #expect(try store.pending(feeds: [feed.id]).isEmpty)
    }

    @MainActor @Test(arguments: [false, true])
    func workerSkipsUnchangedFeedsAndDeliversStagedSummaryOnceAfterReopen(recoverReceipt: Bool) async throws {
        actor Fixture {
            var count = 0
            func response(_ feed: FeedSubscription, _ validators: FeedValidators) throws -> FeedFetchResult {
                count += 1
                if count == 2 { guard validators.etag == "first" else { throw FeedError.response }; return .unchanged }
                let item = count == 1 ? "old" : "new"
                let raw = "<rss><channel><item><guid>\(item)</guid><title>\(item)</title></item></channel></rss>"
                let doc = try FeedParser.parse(Data(raw.utf8), subscription: feed, baseURL: feed.url)
                return .updated(doc, FeedValidators(etag: "first"))
            }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let feed = FeedSubscription(url: url), fixture = Fixture()
        var worker = RSSWorker(root: dir, fetch: { try await fixture.response($0, $1) })
        var summaries = 0, publications: [(UUID, Bool)] = [], session: String?
        let ports = RSSPorts(summarize: { _ in
            summaries += 1
            return #"{"overview":"一条更新","highlights":[{"article":1,"reason":"新内容"}]}"#
        }, session: { session }, deliver: { _, target, _ in
            guard target == session else { return .wait }
            return recoverReceipt ? .recovered : .committed
        }, published: { id, _, _, shouldBubble, _ in
            publications.append((id.id, shouldBubble))
        })
        let first = try await worker.fetch([feed], force: true)
        #expect(first[feed.id]?.preview == ["old"])
        try await worker.process(ports: ports, force: true, enabledFeeds: [feed.id])
        _ = try await worker.fetch([feed], force: true)
        try await worker.process(ports: ports, force: true, enabledFeeds: [feed.id])
        #expect(summaries == 0)
        _ = try await worker.fetch([feed], force: true)
        try await worker.process(ports: ports, force: true, enabledFeeds: [feed.id])
        #expect(summaries == 1 && publications.isEmpty)
        worker = RSSWorker(root: dir)
        #expect(try await worker.history().isEmpty)
        session = "chat.jsonl"
        try await worker.process(ports: ports, force: true, enabledFeeds: [feed.id])
        try await worker.process(ports: ports, force: false, enabledFeeds: [feed.id])
        #expect(summaries == 1 && publications.count == 1)
        let (id, shouldBubble) = try #require(publications.first)
        #expect(shouldBubble == !recoverReceipt)
        #expect(try await worker.history().map(\.id) == [id])
        #expect(try await worker.detail(id)?.articles.map(\.title) == ["new"])
    }

    @Test func oldOptionsDefaultToLocalOvernightQuietAndOnlyPushWhenActive() throws {
        let old = try JSONDecoder().decode(RSSOptions.self, from: Data(#"{"enabled":true,"feeds":[]}"#.utf8))
        var schedule = old.deliverySchedule
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let iso = ISO8601DateFormatter()
        let midnight = try #require(iso.date(from: "2026-06-01T16:00:00Z"))
        let morning = try #require(iso.date(from: "2026-06-02T00:00:00Z"))
        #expect(old.enabled && schedule.timeZoneID == nil)
        #expect(schedule.isQuiet(at: midnight, systemTimeZone: shanghai))
        #expect(!schedule.isQuiet(at: midnight, systemTimeZone: utc))
        schedule.timeZoneID = shanghai.identifier
        #expect(schedule.isQuiet(at: midnight, systemTimeZone: utc))
        #expect(!schedule.allowsAutomaticPush(at: midnight, desktopAvailable: true, idle: 0, systemTimeZone: utc))
        #expect(schedule.allowsAutomaticPush(at: morning, desktopAvailable: true, idle: 299, systemTimeZone: utc))
        #expect(!schedule.allowsAutomaticPush(at: morning, desktopAvailable: true, idle: 300, systemTimeZone: utc))
        #expect(!schedule.allowsAutomaticPush(at: morning, desktopAvailable: false, idle: 0, systemTimeZone: utc))
        #expect(!schedule.allowsAutomaticPush(at: morning, desktopAvailable: true, idle: nil, systemTimeZone: utc))
        schedule.quietStartHour = schedule.quietEndHour
        #expect(!schedule.isQuiet(at: midnight, systemTimeZone: utc))
        var edited = old; edited.deliverySchedule = schedule
        #expect(try JSONDecoder().decode(RSSOptions.self, from: JSONEncoder().encode(edited)).deliverySchedule == schedule)
    }

    @MainActor @Test func defersGenerationAndQueuesAnAlreadyGeneratedDigestWhenUserLeaves() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let feed = FeedSubscription(url: url)
        let article = try parse("<rss><channel><item><guid>new</guid><title>新文章</title></item></channel></rss>", feed: feed).articles
        let store = try RSSStore(url: dir.appendingPathComponent("rss.sqlite3"))
        try store.ingest(article, state: FeedState(), feed: feed.id, baseline: false)
        final class State { var allowed = false; var summaries = 0; var delivered: [UUID] = []; var publishedAt: Date? }
        let state = State()
        let gate = RSSDeliveryGate { state.allowed }
        let ports = RSSPorts(summarize: { _ in
            state.summaries += 1
            state.allowed = false // Lock, idle or quiet hours begin during generation.
            return #"{"overview":"概要","highlights":[{"article":1,"reason":"值得阅读"}]}"#
        }, session: { "chat.jsonl" }, deliver: { digest, _, gate in
            guard gate.allows() else { return .wait }
            state.delivered.append(digest.id)
            return .committed
        }, published: { _, _, date, _, _ in state.publishedAt = date })
        let worker = RSSWorker(root: dir)
        try await worker.process(ports: ports, force: false, enabledFeeds: [feed.id], gate: gate)
        #expect(state.summaries == 0 && state.delivered.isEmpty)
        state.allowed = true
        let generatedAt = Date(timeIntervalSince1970: 100)
        try await worker.process(ports: ports, force: false, enabledFeeds: [feed.id], now: generatedAt, gate: gate)
        let staged = try #require(try store.pendingDigest())
        #expect(staged.target == nil && state.summaries == 1 && state.delivered.isEmpty)
        let reopened = RSSWorker(root: dir)
        try await reopened.process(ports: ports, force: false, enabledFeeds: [feed.id], gate: gate)
        #expect(state.delivered.isEmpty)
        state.allowed = true
        try await reopened.process(ports: ports, force: false, enabledFeeds: [feed.id], gate: gate)
        #expect(state.summaries == 1 && state.delivered == [staged.digest.id])
        let history = try #require(try await reopened.history().first)
        let publishedAt = try #require(state.publishedAt)
        // SQLite's JSON projection may round the fractional seconds of a REAL.
        #expect(abs(history.deliveredAt.timeIntervalSince(publishedAt)) < 0.001)
        #expect(history.deliveredAt > history.created)
    }

    @Test func rejectsInventedIDsAndLinksAndMarksTitleOnly() throws {
        let items = try parse("<feed><entry><id>new</id><title>Only title</title></entry></feed>", feed: FeedSubscription(url: url)).articles
        #expect(throws: FeedError.self) { try DigestBuilder.build(#"{"overview":"概要","highlights":[{"article":2,"reason":"理由"}]}"#, articles: items, now: Date()) }
        #expect(throws: FeedError.self) { try DigestBuilder.build(#"{"overview":"https://example.test","highlights":[{"article":1,"reason":"理由"}]}"#, articles: items, now: Date()) }
        let digest = try DigestBuilder.build(#"{"overview":"概要","highlights":[{"article":1,"reason":"理由"}]}"#, articles: items, now: Date())
        #expect(digest.summary.contains("仅根据标题"))
    }
}
