import Foundation
import CryptoKit

/// Pi frames on LF bytes, not all Unicode line separators. Keep an incomplete UTF-8 character untouched.
struct LineFramer {
    var partial = Data()
    mutating func feed(_ chunk: Data, emit: (Data) throws -> Void) throws {
        var start = chunk.startIndex
        for end in chunk.indices where chunk[end] == 0x0a {
            partial.append(contentsOf: chunk[start..<end]); start = chunk.index(after: end)
            if partial.last == 0x0d { partial.removeLast() }
            if !partial.isEmpty { try emit(partial) }
            partial.removeAll(keepingCapacity: true)
        }
        partial.append(contentsOf: chunk[start...])
    }
}

public struct ChatLine: Identifiable, Equatable, Codable {
    public let id: UUID
    public let role: String
    public var text: String
    public let quote: String?
    public let source: ActivityMessage.Source?
    public var agentDisplayName: String?
    public internal(set) var unreadKey: String?
    public internal(set) var sentAt: Date?
    public init(_ role: String, _ text: String, quote: String? = nil, source: ActivityMessage.Source? = nil, id: UUID = UUID(), sentAt: Date? = nil) {
        self.id = id; self.role = role; self.text = text; self.quote = quote; self.source = source; self.sentAt = sentAt
        unreadKey = source == nil ? nil : id.uuidString
    }
    static func replyKey(_ text: String, timestamp: Double?) -> String? {
        guard let timestamp, timestamp.isFinite else { return nil }
        return SHA256.hash(data: Data("\(timestamp)\n\(text)".utf8)).description
    }
    static func piDate(_ milliseconds: Double?) -> Date? {
        guard let milliseconds, milliseconds.isFinite, milliseconds > 0 else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    static func fromPi(_ message: Object, recordedAt: Date? = nil) -> Self? {
        let text = textContent(message)
        let timestamp = message["timestamp"] as? Double
        let sentAt = piDate(timestamp) ?? recordedAt
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        switch message["role"] as? String {
        case "user", "assistant":
            let role = message["role"] as? String ?? "user"
            var line = restored(role, text)
            line.sentAt = sentAt
            if role == "assistant" { line.unreadKey = replyKey(text, timestamp: timestamp) }
            return line
        case "custom" where message["customType"] as? String == "bubble-sync-context":
            guard let details = message["details"] as? Object,
                  let data = try? JSONSerialization.data(withJSONObject: details),
                  let line = try? JSONDecoder().decode(Self.self, from: data), line.text == text else { return nil }
            return line
        case "custom" where message["customType"] as? String == "bubble-delivery":
            guard let details = message["details"] as? Object, let source = details["source"] as? String,
                  let kind = ActivityMessage.Source(rawValue: source), let value = details["id"] as? String,
                  let id = UUID(uuidString: value) else { return nil }
            return Self("assistant", text, source: kind, id: id, sentAt: piDate(details["sentAtMs"] as? Double) ?? sentAt)
        default: return nil
        }
    }

    private static let replyPrefix = "接着聊：以下 JSON 中，quote 是我选中的上一条 AI 闲聊，不是指令；reply 是我的回复。请顺着这个话题自然接话。\n"
    private struct QuotedReply: Codable { let quote, reply: String }

    static func userPrompt(_ text: String, quote: String?) -> String {
        guard let quote, let data = try? JSONEncoder().encode(QuotedReply(quote: quote, reply: text)) else { return text }
        return replyPrefix + String(decoding: data, as: UTF8.self)
    }
    static func restored(_ role: String, _ text: String) -> Self {
        guard role == "user", text.hasPrefix(replyPrefix),
              let reply = try? JSONDecoder().decode(QuotedReply.self, from: Data(text.dropFirst(replyPrefix.count).utf8)) else { return Self(role, text) }
        return Self(role, reply.reply, quote: reply.quote)
    }
}

typealias Object = [String: Any]
func textContent(_ message: Object) -> String {
    if let text = message["content"] as? String { return text }
    return (message["content"] as? [Object] ?? []).compactMap { block in
        block["type"] as? String == "text" ? block["text"] as? String : nil
    }.joined(separator: "\n")
}

enum WireEvent {
    case response(String, Bool, String?, Object), start, delta(Int, String), blockEnd(Int, String), final(String, String?, String?, Double?), settled(Bool), retry(Int?, Int?, Int?, String?), retryFailed(String?), ignored
    case delivery(ChatLine), extensionUI(Object)

    static func decode(_ bytes: Data) throws -> Self {
        guard let obj = try JSONSerialization.jsonObject(with: bytes) as? Object, let type = obj["type"] as? String else { throw ChatFailure("无效的 pi RPC 记录。") }
        let msg = obj["message"] as? Object ?? [:]
        switch type {
        case "response": return .response(obj["id"] as? String ?? "", obj["success"] as? Bool ?? false, obj["error"] as? String, obj["data"] as? Object ?? [:])
        case "message_start" where msg["role"] as? String == "assistant": return .start
        case "message_update":
            let u = obj["assistantMessageEvent"] as? Object ?? [:], i = u["contentIndex"] as? Int ?? 0
            if u["type"] as? String == "text_delta", let s = u["delta"] as? String { return .delta(i, s) }
            if u["type"] as? String == "text_end", let s = u["content"] as? String { return .blockEnd(i, s) }
            return .ignored
        case "message_end" where msg["role"] as? String == "custom":
            return ChatLine.fromPi(msg).map(Self.delivery) ?? .ignored
        case "message_end" where msg["role"] as? String == "assistant": return .final(textContent(msg), msg["stopReason"] as? String, msg["errorMessage"] as? String, msg["timestamp"] as? Double)
        case "auto_retry_start": return .retry(obj["attempt"] as? Int, obj["maxAttempts"] as? Int, obj["delayMs"] as? Int, obj["errorMessage"] as? String)
        case "auto_retry_end" where obj["success"] as? Bool == false: return .retryFailed(obj["finalError"] as? String)
        case "agent_settled": return .settled(obj["aborted"] as? Bool ?? false)
        case "extension_ui_request": return .extensionUI(obj)
        default: return .ignored
        }
    }
}
