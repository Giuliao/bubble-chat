import Foundation
import Combine

public struct ActivityMessage: Identifiable, Codable, Equatable {
    public enum Source: String, Codable {
        case conversation, monitor, rss, sendFailure
        public var label: String {
            switch self {
            case .conversation: return "主动消息"
            case .monitor: return "提醒"
            case .rss: return "RSS"
            case .sendFailure: return "发送失败"
            }
        }
    }
    public let id: UUID
    public let date: Date
    public let source: Source
    public let text: String
    public var sessionName: String? = nil
}

/// Local index of delivered proactive messages. Older entries may not belong to a session.
@MainActor public final class ActivityHistory: ObservableObject {
    public static let capacity = 200
    @Published public private(set) var messages: [ActivityMessage] = []
    @Published public private(set) var problem: String?
    private let file: URL
    private var canWrite = true

    public init(root: URL) {
        file = root.appendingPathComponent("activity-history.json")
        do {
            let data = try Data(contentsOf: file)
            messages = Array(try JSONDecoder().decode([ActivityMessage].self, from: data).suffix(Self.capacity))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A new installation has no history until the first delivered message.
        } catch {
            canWrite = false; problem = "无法读取本地记录；原文件已保留，本次仅在内存记录。"
        }
    }

    public enum RecordResult: String { case ignored, memoryOnly = "memory_only", saved }
    @discardableResult public func record(_ raw: String, source: ActivityMessage.Source, at date: Date = Date(),
                                          id: UUID = UUID(), sessionName: String? = nil) -> RecordResult {
        let text = String(raw.prefix(2_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !messages.contains(where: { $0.id == id }) else { return .ignored }
        messages.append(ActivityMessage(id: id, date: date, source: source, text: text, sessionName: sessionName))
        if messages.count > Self.capacity { messages.removeFirst(messages.count - Self.capacity) }
        guard canWrite else { return .memoryOnly }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(messages).write(to: file, options: .atomic)
            problem = nil; return .saved
        } catch { problem = "主动消息未能写入磁盘，当前仍可查看。"; return .memoryOnly }
    }
}
