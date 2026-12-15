import Foundation

/// A file, folder or image the user attached to one chat turn.
public struct ChatAttachment: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case image, file, folder }

    public let kind: Kind
    public let name: String
    public let path: String

    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }
    public var label: String {
        switch kind { case .image: return "图片"; case .file: return "文件"; case .folder: return "文件夹" }
    }
    public var abbreviatedPath: String { (path as NSString).abbreviatingWithTildeInPath }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "svg"]

    public init(kind: Kind, path: String, name: String? = nil) {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        self.kind = kind
        self.path = url.path
        self.name = name ?? url.lastPathComponent
    }

    public init(url: URL) {
        let standardized = url.standardizedFileURL
        var directory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: standardized.path, isDirectory: &directory)
        let kind: Kind
        if exists, directory.boolValue {
            kind = .folder
        } else if Self.imageExtensions.contains(standardized.pathExtension.lowercased()) {
            kind = .image
        } else {
            kind = .file
        }
        self.init(kind: kind, path: standardized.path)
    }
}

/// The deterministic, plain-text representation of attachments inside a chat message.
/// The same text is visible in chat, stored in the transcript and sent to every backend,
/// so switching backends never needs a new wire protocol.
public enum ChatAttachments {
    public static let header = "**附件**："
    private static let kinds: [(prefix: String, kind: ChatAttachment.Kind)] = [
        ("- 图片：", .image), ("- 文件：", .file), ("- 文件夹：", .folder)
    ]

    public static func compose(text: String, attachments: [ChatAttachment]) -> String {
        guard !attachments.isEmpty else { return text }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let section = ([header] + attachments.map { "- \($0.label)：`\($0.path)`" }).joined(separator: "\n")
        return body.isEmpty ? section : body + "\n\n" + section
    }

    public static func split(_ message: String) -> (body: String, attachments: [ChatAttachment]) {
        guard !message.contains(header) else {
            return splitStrict(message)
        }
        return (message, [])
    }

    private static func splitStrict(_ message: String) -> (body: String, attachments: [ChatAttachment]) {
        let lines = message.components(separatedBy: "\n")
        guard let index = lines.lastIndex(where: { $0 == header }), index + 1 < lines.count else {
            return (message, [])
        }
        var parsed: [ChatAttachment] = []
        for line in lines[(index + 1)...] where !line.isEmpty {
            guard let item = parse(line) else { return (message, []) }
            parsed.append(item)
        }
        guard !parsed.isEmpty else { return (message, []) }
        var bodyLines = Array(lines[..<index])
        while let last = bodyLines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { bodyLines.removeLast() }
        return (bodyLines.joined(separator: "\n"), parsed)
    }

    private static func parse(_ line: String) -> ChatAttachment? {
        guard let entry = kinds.first(where: { line.hasPrefix($0.prefix) }) else { return nil }
        var raw = String(line.dropFirst(entry.prefix.count)).trimmingCharacters(in: .whitespaces)
        if raw.hasPrefix("`"), raw.hasSuffix("`"), raw.count >= 2 {
            raw = String(raw.dropFirst().dropLast())
        }
        guard raw.hasPrefix("/"), !raw.contains("`"), !raw.contains("\n") else { return nil }
        return ChatAttachment(kind: entry.kind, path: raw)
    }
}

/// Copies pasted or dragged image data into the app's private attachments folder so
/// the referenced path stays valid after the chat is reopened.
public struct AttachmentStore: Sendable {
    public static let maxBytes = 50 * 1024 * 1024
    public let root: URL
    public init(root: URL) { self.root = root }
    public var directory: URL { root.appendingPathComponent("attachments", isDirectory: true) }

    public func storeImage(_ data: Data, filename: String? = nil, id: UUID = UUID()) throws -> ChatAttachment {
        guard !data.isEmpty else { throw ChatFailure("图片内容为空，未添加。") }
        guard data.count <= Self.maxBytes else { throw ChatFailure("图片超过 50 MB，未添加。") }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        var name = Self.sanitize(filename ?? "image.png")
        if (name as NSString).pathExtension.isEmpty { name += ".png" }
        let unique = "\(id.uuidString.prefix(8).lowercased())-\(name)"
        let destination = directory.appendingPathComponent(unique)
        guard fileManager.createFile(atPath: destination.path, contents: data,
                                     attributes: [.posixPermissions: 0o600]) else {
            throw ChatFailure("无法保存图片附件。")
        }
        return ChatAttachment(kind: .image, path: destination.path, name: name)
    }

    static func sanitize(_ raw: String) -> String {
        let last = (raw as NSString).lastPathComponent
        let filtered = String(last.map { character -> Character in
            character.isLetter || character.isNumber || "._- ()".contains(character) ? character : "_"
        })
        let trimmed = filtered.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let limited = String(trimmed.prefix(80))
        return limited.isEmpty ? "image.png" : limited
    }
}

/// Searches a user directory for files and folders referenced with `@`.
public enum ReferenceSearch {
    public static let skippedDirectories: Set<String> = [
        "node_modules", ".git", ".build", "DerivedData", "Pods", ".next", "target", "build",
        ".venv", "venv", ".idea", ".vscode", "Library", ".Trash", ".cache"
    ]

    public static func search(root: URL, query: String, limit: Int = 60, maxDepth: Int = 5, maxEntries: Int = 12_000) -> [ChatAttachment] {
        guard limit > 0 else { return [] }
        let root = root.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else { return [] }
        let tokens = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let baseComponents = root.pathComponents.count
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isHiddenKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var candidates: [(score: Int, depth: Int, length: Int, item: ChatAttachment)] = []
        var visited = 0
        while let url = enumerator.nextObject() as? URL {
            visited += 1
            if visited > maxEntries { break }
            let values = try? url.resourceValues(forKeys: keys)
            let directory = values?.isDirectory ?? false
            let name = url.lastPathComponent
            if directory, skippedDirectories.contains(name) || name.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            let depth = url.pathComponents.count - baseComponents
            if depth > maxDepth {
                if directory { enumerator.skipDescendants() }
                continue
            }
            let standardized = url.standardizedFileURL
            let relative = standardized.path.hasPrefix(root.path)
                ? String(standardized.path.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                : standardized.path
            let lowerName = name.lowercased(), lowerRelative = relative.lowercased()
            guard tokens.allSatisfy({ lowerName.contains($0) || lowerRelative.contains($0) }) else { continue }
            let score: Int
            if tokens.isEmpty || tokens.allSatisfy({ lowerName.hasPrefix($0) }) { score = 0 }
            else if tokens.allSatisfy({ lowerName.contains($0) }) { score = 1 }
            else { score = 2 }
            candidates.append((score, depth, relative.count, ChatAttachment(url: standardized)))
        }
        candidates.sort {
            if $0.score != $1.score { return $0.score < $1.score }
            if $0.depth != $1.depth { return $0.depth < $1.depth }
            return $0.item.path.localizedStandardCompare($1.item.path) == .orderedAscending
        }
        var seen = Set<String>()
        return Array(candidates.filter { seen.insert($0.item.path).inserted }.prefix(limit).map(\.item))
    }
}

/// Small local MRU index so `@` starts useful and remembers the project folder.
public struct ReferenceHistory: Codable, Equatable, Sendable {
    public static let limit = 12
    public var recent: [ChatAttachment]
    public var searchDirectory: String?

    public init(recent: [ChatAttachment] = [], searchDirectory: String? = nil) {
        self.recent = recent
        self.searchDirectory = searchDirectory
    }

    public static func file(at root: URL) -> URL { root.appendingPathComponent("references.json") }

    public static func load(root: URL) -> ReferenceHistory {
        guard let data = try? Data(contentsOf: file(at: root)),
              let value = try? JSONDecoder().decode(ReferenceHistory.self, from: data) else { return ReferenceHistory() }
        return value
    }

    public func save(root: URL) throws {
        let destination = Self.file(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: destination, options: .atomic)
    }

    public mutating func record(_ items: [ChatAttachment], updateSearchDirectory: Bool = true) {
        guard !items.isEmpty else { return }
        var combined = items + recent
        var seen = Set<String>()
        combined = combined.filter { seen.insert($0.path).inserted }
        recent = Array(combined.prefix(Self.limit))
        guard updateSearchDirectory || searchDirectory == nil else { return }
        if let folder = items.first(where: { $0.kind == .folder }) {
            searchDirectory = folder.path
        } else if let first = items.first {
            searchDirectory = first.url.deletingLastPathComponent().path
        }
    }

    public func suggestions(query: String, limit: Int = 40) -> [ChatAttachment] {
        guard limit > 0 else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmed.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let fileManager = FileManager.default
        let existing = recent.filter { fileManager.fileExists(atPath: $0.path) }
        let recentMatches = tokens.isEmpty ? existing : existing.filter { item in
            let lower = item.path.lowercased()
            return tokens.allSatisfy { lower.contains($0) }
        }
        var output = recentMatches
        var seen = Set(output.map(\.path))
        if !trimmed.isEmpty, let directory = searchDirectory, fileManager.fileExists(atPath: directory) {
            let found = ReferenceSearch.search(root: URL(fileURLWithPath: directory), query: trimmed, limit: limit)
            for item in found where seen.insert(item.path).inserted { output.append(item) }
        }
        return Array(output.prefix(limit))
    }
}

public enum ComposerText {
    public static let quoteLimit = 8_000

    public static func quoteBlock(_ selection: String, limit: Int = quoteLimit) -> String {
        var text = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        var truncated = false
        if text.count > limit { text = String(text.prefix(limit)); truncated = true }
        let quoted = text.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
        return truncated ? quoted + "\n> …（已截断）" : quoted
    }

    public static func insertingQuote(_ selection: String, into text: String) -> String {
        let block = quoteBlock(selection)
        guard !block.isEmpty else { return text }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return block + "\n\n" }
        if text.hasSuffix("\n\n") { return text + block + "\n\n" }
        if text.hasSuffix("\n") { return text + "\n" + block + "\n\n" }
        return text + "\n\n" + block + "\n\n"
    }

    /// Returns the UTF-16 location of a freshly typed `@` when it begins a file mention.
    public static func mentionLocation(previous: String, current: String, caret: Int) -> Int? {
        let ns = current as NSString
        guard caret > 0, caret <= ns.length, previous != current else { return nil }
        let index = caret - 1
        guard ns.character(at: index) == 0x40 else { return nil }
        let removed = ns.replacingCharacters(in: NSRange(location: index, length: 1), with: "")
        guard removed == previous else { return nil }
        guard index > 0 else { return index }
        guard let scalar = UnicodeScalar(ns.character(at: index - 1)) else { return nil }
        let boundary = CharacterSet.whitespacesAndNewlines.contains(scalar)
            || CharacterSet(charactersIn: "([{<\"',;:：，；：（【「『").contains(scalar)
        return boundary ? index : nil
    }
}
