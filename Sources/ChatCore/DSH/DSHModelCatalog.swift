import Foundation

public struct DSHProvider: RawRepresentable, Decodable, Identifiable, Hashable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public static let official = Self(rawValue: "deepseek-official")
    public static let traex = Self(rawValue: "traex")
    public var id: String { rawValue }
    public var label: String { self == .official ? "DeepSeek 官方" : self == .traex ? "TraeX" : rawValue }
    var chatName: String { self == .official ? "DeepSeek" : label }
}

public struct DSHProviderOption: Identifiable, Equatable {
    public let id: DSHProvider
    public let name: String
    public let models: [DSHModelOption]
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

    var providers: [DSHProviderOption] {
        var seen = Set<DSHProvider>()
        return (model["options"] as? [Object] ?? []).compactMap { row in
            guard let id = (row["group"] as? String) ?? Self.route(row["value"])?.first else { return nil }
            let provider = DSHProvider(rawValue: id)
            let models = choices(for: provider)
            guard !models.isEmpty, seen.insert(provider).inserted else { return nil }
            let name = row["group"] == nil ? nil : row["name"] as? String
            return .init(id: provider, name: name ?? provider.label, models: models)
        }
    }

    private static func route(_ value: Any?) -> [String]? {
        guard let value = value as? String, let tuple = try? JSONDecoder().decode([String].self, from: Data(value.utf8)),
              tuple.count == 2, tuple.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 512 && $0.rangeOfCharacter(from: .controlCharacters) == nil }) else { return nil }
        return tuple
    }
}
