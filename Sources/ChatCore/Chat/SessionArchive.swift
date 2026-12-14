import Foundation

public struct SavedConversation: Identifiable, Hashable, Sendable {
    public var id: URL { file }
    public let file: URL
    public let updatedAt: Date
}

/// Lists and previews only files in this application's own session directory. Pi owns the JSONL data.
public struct SessionArchive: Sendable {
    private let root: URL
    private var directory: URL { root.appendingPathComponent("sessions") }
    private var receipt: URL { root.appendingPathComponent("active-session.json") }
    public init(root: URL) { self.root = root }

    func validFile(_ file: URL) -> URL? {
        let dir = directory.resolvingSymlinksInPath().standardizedFileURL
        let candidate = file.standardizedFileURL
        guard candidate.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == dir.path,
              candidate.pathExtension == "jsonl",
              let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return dir.appendingPathComponent(candidate.lastPathComponent)
    }
    func savedActive() -> URL? {
        guard let data = try? Data(contentsOf: receipt), let name = try? JSONDecoder().decode(String.self, from: data),
              name == URL(fileURLWithPath: name).lastPathComponent else { return nil }
        return validFile(directory.appendingPathComponent(name))
    }
    func remember(_ file: URL) throws {
        guard let valid = validFile(file) else { throw ChatFailure("会话文件不可用。") }
        try JSONEncoder().encode(valid.lastPathComponent).write(to: receipt, options: .atomic)
    }
    func makeEmpty() throws -> URL {
        let file = directory.appendingPathComponent("\(UUID().uuidString.lowercased()).jsonl")
        // Pi initializes its own header for an explicitly opened empty file.
        try Data().write(to: file, options: .withoutOverwriting)
        return file
    }
    public func conversation(named name: String) -> SavedConversation? {
        guard !name.isEmpty, name == (name as NSString).lastPathComponent,
              let file = validFile(directory.appendingPathComponent(name)) else { return nil }
        return SavedConversation(file: file, updatedAt: .distantPast)
    }
    public func list() throws -> [SavedConversation] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)
            .compactMap { file in
                guard let file = validFile(file) else { return nil }
                let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return SavedConversation(file: file, updatedAt: date)
            }.sorted { $0.updatedAt == $1.updatedAt ? $0.file.path < $1.file.path : $0.updatedAt > $1.updatedAt }
    }
    /// Trash only the selected, non-active session. Never unlink in case Trash is unavailable.
    func trash(_ conversation: SavedConversation, protecting current: URL?, move: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) throws {
        guard let file = validFile(conversation.file) else { throw ChatFailure("会话文件已不存在或不可用。") }
        guard file != current, file != savedActive() else { throw ChatFailure("请先切换到其他会话，再删除这条会话。") }
        try move(file)
    }

    /// Checks the append-only delivery receipt, including compacted messages.
    public func containsDelivery(_ id: UUID, source: ActivityMessage.Source, named name: String) throws -> Bool {
        guard !name.isEmpty, name == (name as NSString).lastPathComponent else { throw ChatFailure("无效的会话名称。") }
        let candidate = directory.appendingPathComponent(name)
        guard let file = validFile(candidate) else {
            if FileManager.default.fileExists(atPath: candidate.path) { throw ChatFailure("无法验证会话回执。") }
            return false
        }
        if try canonicalTranscript(for: file).contains(where: { $0.id == id && $0.source == source }) { return true }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let token = Data(id.uuidString.utf8)
        guard data.range(of: token) != nil else { return false }
        return data.split(separator: 10).contains { line in
            guard line.range(of: token) != nil,
                  let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? Object,
                  entry["type"] as? String == "custom_message", entry["customType"] as? String == "bubble-delivery",
                  let details = entry["details"] as? Object else { return false }
            return details["id"] as? String == id.uuidString && details["source"] as? String == source.rawValue
        }
    }

    private func canonicalFile(_ file: URL) -> URL {
        root.appendingPathComponent("transcripts").appendingPathComponent(file.lastPathComponent + ".json")
    }
    func canonicalTranscript(for file: URL) throws -> [ChatLine] {
        guard let file = validFile(file) else { throw ChatFailure("会话文件不可用。") }
        let conversation = SavedConversation(file: file, updatedAt: .distantPast)
        do {
            var lines = try JSONDecoder().decode([ChatLine].self, from: Data(contentsOf: canonicalFile(file)))
            // v0.16.0 transcripts did not store dates. Recover only dates backed by the matching Pi record.
            if lines.contains(where: { $0.sentAt == nil }), let native = try? nativePreview(conversation) {
                for (index, pair) in zip(lines, native).enumerated() {
                    guard pair.0.matchesContext(pair.1) else { break }
                    if lines[index].sentAt == nil { lines[index].sentAt = pair.1.sentAt }
                }
            }
            return lines
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return try nativePreview(conversation)
        }
    }
    func saveCanonical(_ lines: [ChatLine], for file: URL) throws {
        guard let file = validFile(file) else { throw ChatFailure("会话文件不可用。") }
        let destination = canonicalFile(file)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(lines).write(to: destination, options: .atomic)
    }
    func trashLogical(_ conversation: SavedConversation, protecting current: URL?) throws {
        let sidecar = canonicalFile(conversation.file)
        var trashedNative: NSURL?
        try trash(conversation, protecting: current) { try FileManager.default.trashItem(at: $0, resultingItemURL: &trashedNative) }
        guard FileManager.default.fileExists(atPath: sidecar.path) else { return }
        do { try FileManager.default.trashItem(at: sidecar, resultingItemURL: nil) }
        catch {
            if let trashedNative { try? FileManager.default.moveItem(at: trashedNative as URL, to: conversation.file) }
            throw error
        }
    }
    public func preview(_ conversation: SavedConversation) throws -> [ChatLine] { try canonicalTranscript(for: conversation.file) }

    func nativePreview(_ conversation: SavedConversation) throws -> [ChatLine] {
        guard let file = validFile(conversation.file) else { throw ChatFailure("会话文件不可用。") }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        if data.isEmpty { return [] }
        let records = data.split(separator: 10).compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? Object }
        guard records.first?["type"] as? String == "session" else { throw ChatFailure("无法识别这个 pi 会话文件。") }
        let entries = Array(records.dropFirst())
        var byID: [String: Object] = [:]
        for entry in entries { if let id = entry["id"] as? String { byID[id] = entry } }
        var branch: [Object] = []
        if let leaf = entries.last?["id"] as? String {
            var key: String? = leaf, seen = Set<String>()
            while let id = key, let entry = byID[id], seen.insert(id).inserted {
                branch.append(entry); key = entry["parentId"] as? String
            }
            branch.reverse()
        } else { branch = entries }
        let iso = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        return branch.compactMap { entry in
            let recordedAt = (entry["timestamp"] as? String).flatMap { fractional.date(from: $0) ?? iso.date(from: $0) }
            switch entry["type"] as? String {
            case "message": return (entry["message"] as? Object).flatMap { ChatLine.fromPi($0, recordedAt: recordedAt) }
            case "custom_message":
                var message = entry; message["role"] = "custom"
                return ChatLine.fromPi(message, recordedAt: recordedAt)
            default: return nil
            }
        }
    }
}
