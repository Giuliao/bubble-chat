import Combine
import Foundation

public struct UnreadMessage: Codable, Equatable {
    public let key: String
    public let sessionName: String?
    public let activityID: UUID?
}

/// Stores only message references, never text. Existing chat/history files are not modified.
@MainActor public final class UnreadMessages: ObservableObject {
    @Published public private(set) var entries: [UnreadMessage] = []
    private let file: URL
    private var canWrite = true

    public init(root: URL) {
        file = root.appendingPathComponent("unread.json")
        do { entries = try JSONDecoder().decode([UnreadMessage].self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { }
        catch { canWrite = false } // Do not overwrite an unreadable receipt.
    }

    public func receive(_ line: ChatLine, sessionName: String?) {
        guard line.role == "assistant", line.source == nil, let sessionName else { return }
        add(.init(key: line.unreadKey ?? line.id.uuidString, sessionName: sessionName, activityID: nil))
    }

    public func receiveActivity(_ id: UUID, sessionName: String?) {
        add(.init(key: id.uuidString, sessionName: sessionName, activityID: id))
    }

    private func add(_ item: UnreadMessage) {
        guard !entries.contains(item) else { return }
        entries = Array((entries + [item]).suffix(ActivityHistory.capacity))
        save()
    }

    public func readConversation(_ name: String, matching keys: Set<String>) {
        remove { $0.sessionName == name && keys.contains($0.key) }
    }

    public func readActivities(_ ids: Set<UUID>) {
        remove { $0.activityID.map(ids.contains) == true }
    }

    public func replied(in sessionName: String, to activityID: UUID?) {
        remove { $0.sessionName == sessionName || (activityID != nil && $0.activityID == activityID) }
    }

    public func discardMissing(_ item: UnreadMessage) { remove { $0 == item } }

    public func removedSession(_ name: String) {
        // Pushes remain available in the independent activity history.
        remove { $0.sessionName == name && $0.activityID == nil }
    }

    private func remove(where predicate: (UnreadMessage) -> Bool) {
        let remaining = entries.filter { !predicate($0) }
        guard remaining != entries else { return }
        entries = remaining; save()
    }

    private func save() {
        guard canWrite else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        _ = try? JSONEncoder().encode(entries).write(to: file, options: .atomic)
    }
}
