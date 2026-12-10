import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import CryptoKit

public struct FeedSubscription: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public var enabled: Bool
    public init(url: URL) { id = UUID(); self.url = url; enabled = true }
}

public struct FeedArticle: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let feedID: UUID
    public let source, title: String
    public let url: URL?
    public let published: Date?
    public let body: String
    public let isFullText: Bool
    public let truncated: Bool
}

struct FeedDocument: Sendable {
    var title: String
    var articles: [FeedArticle]
}

public enum FeedError: LocalizedError {
    case address, response, size, xml, database, digest
    public var errorDescription: String? {
        switch self {
        case .address: return "请输入有效的 HTTP 或 HTTPS 订阅地址（不包含账号密码）。"
        case .response: return "订阅源暂不可用。"
        case .size: return "订阅源超出大小限制。"
        case .xml: return "这不是可读取的 RSS 2.0 或 Atom 订阅。"
        case .database: return "无法读写本地 RSS 数据。"
        case .digest: return "pi 未返回有效摘要，文章仍保留为待总结。"
        }
    }
}

public enum FeedAddress {
    public static func parse(_ raw: String) -> URL? {
        guard var c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = c.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = c.host?.lowercased(), !host.isEmpty, c.user == nil, c.password == nil else { return nil }
        c.scheme = scheme; c.host = host; c.fragment = nil
        if (scheme == "https" && c.port == 443) || (scheme == "http" && c.port == 80) { c.port = nil }
        return c.url
    }
}

enum FeedParser {
    static let maxBytes = 3 * 1024 * 1024
    static let maxBody = 64_000
    static func parse(_ data: Data, subscription: FeedSubscription, baseURL: URL) throws -> FeedDocument {
        guard data.count <= maxBytes else { throw FeedError.size }
        // XMLParser does not expand external entities. Reject DTDs as well, including UTF-16/32 prologues.
        let ascii = String(decoding: data.filter { $0 != 0 }, as: UTF8.self)
        guard !ascii.contains("<!DOCTYPE") else { throw FeedError.xml }
        let parser = XMLParser(data: data), reader = Reader(baseURL: baseURL)
        parser.shouldProcessNamespaces = true; parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false; parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), reader.valid, reader.hasFeedContainer else { throw FeedError.xml }
        let source = String(plain(reader.feedTitle).prefix(160))
        let articles = reader.items.compactMap { item -> FeedArticle? in
            let title = String(plain(item.title).prefix(500))
            let body = plain(item.content.isEmpty ? item.summary : item.content)
            guard !title.isEmpty || !body.isEmpty else { return nil }
            let key = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let identity = key.isEmpty ? item.link.map { "link:" + $0.absoluteString } ?? "text:" + title + "\n" + body : "id:" + key
            let hash = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
            return FeedArticle(id: "\(subscription.id.uuidString):\(hash)", feedID: subscription.id,
                               source: source.isEmpty ? (subscription.url.host ?? "RSS") : source,
                               title: title.isEmpty ? "无标题" : title, url: item.link,
                               published: parseDate(item.date), body: String(body.prefix(maxBody)),
                               isFullText: !item.content.isEmpty, truncated: body.count > maxBody || item.clipped)
        }
        return FeedDocument(title: source.isEmpty ? subscription.url.host ?? "RSS" : source, articles: articles)
    }

    private static func parseDate(_ text: String) -> Date? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter(); iso.formatOptions.insert(.withFractionalSeconds)
        if let d = iso.date(from: input) { return d }
        iso.formatOptions.remove(.withFractionalSeconds)
        if let d = iso.date(from: input) { return d }
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z", "yyyy-MM-dd"] {
            df.dateFormat = format
            if let date = df.date(from: input) { return date }
        }
        return nil
    }

    private static func plain(_ raw: String) -> String {
        var value = raw.replacingOccurrences(of: "(?is)<(script|style)\\b[^>]*>.*?</\\1\\s*>", with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: "(?i)</?(p|div|br|li|blockquote|h[1-6]|pre)\\b[^>]*>", with: "\n", options: .regularExpression)
        value = value.replacingOccurrences(of: "(?s)<[!?/a-zA-Z][^>]*>", with: "", options: .regularExpression)
        if let re = try? NSRegularExpression(pattern: "&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos|nbsp|mdash|ndash|hellip);") {
            let ns = value as NSString, output = NSMutableString(string: value)
            for m in re.matches(in: value, range: NSRange(location: 0, length: ns.length)).reversed() {
                let name = ns.substring(with: m.range(at: 1))
                let chars = ["amp":"&", "lt":"<", "gt":">", "quot":"\"", "apos":"'", "nbsp":" ", "mdash":"—", "ndash":"–", "hellip":"…"]
                let number = name.hasPrefix("#x") ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst())
                if let entity = chars[name] ?? number.flatMap(UnicodeScalar.init).map(String.init) { output.replaceCharacters(in: m.range, with: entity) }
            }
            value = output as String
        }
        return value.split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private struct Item {
        var key = "", title = "", date = "", content = "", summary = ""
        var link: URL?
        var clipped = false
    }
    private final class Reader: NSObject, XMLParserDelegate {
        var valid = false, hasFeedContainer = false, feedTitle = "", items: [Item] = []
        private let baseURL: URL
        private var stack: [String] = [], bases: [URL] = []
        private var current: Item?, itemDepth = 0, captureDepth = 0, field = "", value = "", clipped = false
        init(baseURL: URL) { self.baseURL = baseURL }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let name = name.lowercased()
            let base = bases.last ?? baseURL
            bases.append(attributes["xml:base"].flatMap { URL(string: $0, relativeTo: base)?.absoluteURL } ?? base)
            stack.append(name)
            guard stack.count <= 64 else { valid = false; parser.abortParsing(); return }
            if stack.count == 1 { valid = name == "rss" || name == "feed" }
            guard valid else { return }
            if stack == ["feed"] || stack == ["rss", "channel"] { hasFeedContainer = true }
            if captureDepth > 0 {
                if ["p", "div", "li", "br", "blockquote", "pre"].contains(name) { append("\n") }
                return
            }
            if (stack == ["rss", "channel", "item"] || stack == ["feed", "entry"]), items.count < 1_000 {
                current = Item(); itemDepth = stack.count; return
            }
            if current != nil && stack.count == itemDepth + 1 {
                if name == "link", let href = attributes["href"] {
                    if current?.link == nil && (attributes["rel"] ?? "alternate") == "alternate" { current?.link = link(href) }
                } else if ["title", "guid", "id", "link", "description", "summary", "encoded", "content", "pubdate", "published", "updated", "date"].contains(name),
                          attributes["src"] == nil {
                    start(name)
                }
            } else if stack == ["rss", "channel", "title"] || stack == ["feed", "title"] { start("feedTitle") }
        }
        private func start(_ name: String) { field = name; captureDepth = stack.count; value = ""; clipped = false }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if captureDepth > 0 { append(string) } }
        func parser(_ parser: XMLParser, foundCDATA data: Data) { if captureDepth > 0 { append(String(decoding: data, as: UTF8.self)) } }
        private func append(_ text: String) {
            let room = 160_000 - value.utf16.count
            guard room > 0 else { clipped = true; return }
            if text.utf16.count > room { clipped = true; value += String(decoding: text.utf16.prefix(room), as: UTF16.self) }
            else { value += text }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if captureDepth > 0 && stack.count == captureDepth {
                switch field {
                case "feedTitle": feedTitle = value
                case "title": current?.title = value
                case "guid", "id": current?.key = value
                case "link": if current?.link == nil { current?.link = link(value) }
                case "description", "summary": current?.summary = value; if clipped { current?.clipped = true }
                case "encoded", "content": current?.content = value; if clipped { current?.clipped = true }
                case "published", "pubdate": current?.date = value
                case "updated", "date": if current?.date.isEmpty == true { current?.date = value }
                default: break
                }
                captureDepth = 0; value = ""
            } else if captureDepth > 0 && ["p", "div", "li", "blockquote", "pre"].contains(name.lowercased()) { append("\n") }
            if stack.count == itemDepth, let item = current { items.append(item); current = nil; itemDepth = 0 }
            _ = stack.popLast(); _ = bases.popLast()
        }
        private func link(_ input: String) -> URL? {
            let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty, let url = URL(string: raw, relativeTo: bases.last ?? baseURL)?.absoluteURL else { return nil }
            return FeedAddress.parse(url.absoluteString)
        }
    }
}
