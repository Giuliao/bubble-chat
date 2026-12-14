import AppKit
import Combine
import RSSFeature

@MainActor final class RSSController: ObservableObject {
    @Published private(set) var options: RSSOptions
    @Published private(set) var statuses: [UUID: FeedStatus] = [:]
    @Published private(set) var history: [RSSHistoryEntry] = []
    @Published private(set) var busy = false
    @Published private(set) var problem: String?
    private let file: URL, worker: RSSWorker, ports: RSSPorts
    private var ticker: Timer?, operation: Task<Void, Never>?
    private var observations = Set<AnyCancellable>()
    private var running = false, suspended = false, checkAfterWake = false

    init(root: URL, ports: RSSPorts) {
        file = root.appendingPathComponent("rss.json"); worker = RSSWorker(root: root); self.ports = ports
        do {
            let decoded = try JSONDecoder().decode(RSSOptions.self, from: Data(contentsOf: file))
            guard Set(decoded.feeds.map(\.id)).count == decoded.feeds.count else { throw FeedError.database }
            options = decoded
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            options = RSSOptions()
        } catch {
            options = RSSOptions(); problem = "RSS 设置无法读取，原文件未改动。"; canSave = false
        }
    }
    private var canSave = true

    func start() {
        running = true
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.willSleepNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.suspended = true; self?.operation?.cancel()
        }.store(in: &observations)
        center.publisher(for: NSWorkspace.didWakeNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            self.suspended = false
            if self.operation == nil { self.run(fetch: true, forceCheck: true) }
            else { self.checkAfterWake = true }
        }.store(in: &observations)
        configureTimer(); run(fetch: options.enabled)
    }
    func stop() {
        running = false; ticker?.invalidate(); ticker = nil; observations.removeAll(); operation?.cancel()
    }
    func setEnabled(_ value: Bool) {
        var next = options; next.enabled = value
        guard save(next) else { return }; configureTimer()
        if value { run(fetch: true) } else { operation?.cancel() }
    }
    @discardableResult func add(_ raw: String) -> Bool {
        guard running, !suspended, !busy else { return false }
        guard let url = FeedAddress.parse(raw) else { problem = FeedError.address.localizedDescription; return false }
        guard !options.feeds.contains(where: { $0.url == url }) else { problem = "已经订阅这个地址。"; return false }
        guard options.feeds.count < 30 else { problem = "首版最多支持 30 个订阅源。"; return false }
        var next = options; next.feeds.append(FeedSubscription(url: url))
        guard save(next) else { return false }
        if options.enabled { run(fetch: true, summarize: false) }
        return true
    }
    func setFeed(_ id: UUID, enabled: Bool) {
        guard let index = options.feeds.firstIndex(where: { $0.id == id }) else { return }
        var next = options; next.feeds[index].enabled = enabled
        if save(next), enabled, options.enabled { run(fetch: true, summarize: false) }
    }
    func remove(_ id: UUID) {
        var next = options; next.feeds.removeAll { $0.id == id }
        if save(next) { statuses.removeValue(forKey: id) }
    }
    private func save(_ value: RSSOptions) -> Bool {
        guard canSave else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(value).write(to: file, options: .atomic)
            options = value; problem = nil; return true
        } catch { problem = "无法保存 RSS 设置。"; return false }
    }
    func checkNow() { run(fetch: true, forceCheck: true, summarize: false) }
    func summarizeNow() { run(fetch: false, summarize: true, forceSummary: true) }
    func detail(_ id: UUID) async throws -> RSSDigest? { try await worker.detail(id) }
    private func configureTimer() {
        ticker?.invalidate(); ticker = nil
        guard running, options.enabled else { return }
        let timer = Timer(timeInterval: 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.run(fetch: true) } }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .default); ticker = timer
    }
    private func run(fetch: Bool, forceCheck: Bool = false, summarize: Bool = true, forceSummary: Bool = false) {
        guard running, !suspended, operation == nil, canSave,
              options.enabled || (!fetch && !forceSummary) else { return }
        let feeds = options.feeds
        busy = options.enabled
        operation = Task { [weak self] in
            guard let self else { return }
            defer {
                self.busy = false; self.operation = nil
                if self.checkAfterWake, !self.suspended {
                    self.checkAfterWake = false
                    self.run(fetch: true, forceCheck: true)
                }
            }
            do {
                if fetch { self.statuses = try await self.worker.fetch(feeds, force: forceCheck) }
                else if !feeds.isEmpty { self.statuses = try await self.worker.status(feeds) }
                try Task.checkCancellation()
                self.history = try await self.worker.history()
                if self.options.enabled, summarize {
                    try await self.worker.process(ports: self.ports, force: forceSummary, enabledFeeds: Set(self.options.feeds.filter(\.enabled).map(\.id)))
                    self.history = try await self.worker.history()
                }
                if self.problem == FeedError.digest.localizedDescription || self.problem == FeedError.database.localizedDescription { self.problem = nil }
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { self.problem = (error as? FeedError ?? .database).localizedDescription } }
        }
    }
}
