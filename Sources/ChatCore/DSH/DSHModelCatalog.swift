import Foundation

public enum DSHProvider: String, Decodable, CaseIterable, Identifiable {
    case official = "deepseek-official"
    case traex

    public var id: String { rawValue }
    public var label: String { self == .traex ? "TraeX" : "DeepSeek 官方" }
    var chatName: String { self == .traex ? "TraeX" : "DeepSeek" }
}

public struct DSHModelOption: Identifiable, Equatable {
    public let id: String
    public let name: String
}

/// ACP exposes model selections as opaque JSON tuples, not display names.
struct DSHModelCatalog {
    let current: [String]
    private let model: Object

    init?(_ reply: Object) {
        guard let model = (reply["configOptions"] as? [Object])?.first(where: { $0["id"] as? String == "model" }),
              let current = Self.route(model["currentValue"]) else { return nil }
        self.model = model; self.current = current
    }

    func choices(for provider: DSHProvider) -> [DSHModelOption] {
        var seen = Set<String>()
        return (model["options"] as? [Object] ?? []).flatMap { row -> [Object] in
            if let group = row["group"] as? String { return group == provider.rawValue ? row["options"] as? [Object] ?? [] : [] }
            return [row]
        }.compactMap { row in
            guard let route = Self.route(row["value"]), route[0] == provider.rawValue,
                  seen.insert(route[1]).inserted else { return nil }
            return DSHModelOption(id: route[1], name: (row["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? route[1])
        }
    }

    private static func route(_ value: Any?) -> [String]? {
        guard let value = value as? String, let tuple = try? JSONDecoder().decode([String].self, from: Data(value.utf8)),
              tuple.count == 2, tuple.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 512 && $0.rangeOfCharacter(from: .controlCharacters) == nil }) else { return nil }
        return tuple
    }
}
