import Foundation

public enum AgentPermission: String, Codable, CaseIterable, Identifiable {
    case approval, fullAccess
    public var id: Self { self }
    public var label: String { self == .approval ? "常规审批" : "完全访问（Full Access）" }
}

/// A transient CLI request. Never store it in the transcript or treat dismissal as approval.
public struct AgentApproval: Identifiable, Equatable {
    public let id: UUID
    public let title: String
    public let details: String

    init(title: String, details: String) {
        id = UUID(); self.title = title; self.details = details
    }
}

public protocol AgentApprovalAdapter: ChatAdapter {
    func answerApproval(_ id: UUID, allow: Bool)
}

/// Main-queue owned. The wire identifier also prevents duplicate prompts and stale replies.
final class ApprovalQueue {
    private struct Entry {
        let key: String
        let request: AgentApproval
        let reply: (Bool) -> Void
    }
    private var entries: [Entry] = []
    private var seen = Set<String>()
    var current: AgentApproval? { entries.first?.request }

    func enqueue(key: String, title: String, details: String, reply: @escaping (Bool) -> Void) {
        guard seen.insert(key).inserted else { return }
        guard entries.count < 16, !details.isEmpty, details.utf8.count <= 32_768 else { reply(false); return }
        entries.append(Entry(key: key, request: AgentApproval(title: title, details: details), reply: reply))
    }

    func answer(_ id: UUID, allow: Bool) {
        guard let entry = entries.first, entry.request.id == id else { return }
        entries.removeFirst(); entry.reply(allow)
    }

    func resolve(key: String) { entries.removeAll { $0.key == key } }

    func reset(deny: Bool = false) {
        let old = entries; entries = []; seen = []
        if deny { old.forEach { $0.reply(false) } }
    }
}
