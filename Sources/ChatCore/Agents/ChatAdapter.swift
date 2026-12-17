import Foundation
import Combine

public enum ChatPhase: Equatable { case offline, connecting, ready, generating, stopping }

/// A backend can keep a native conversation or prepare a fresh one from the canonical transcript.
/// Both must preserve role and order and must fail preparation instead of dropping history.
/// All adapter methods, state changes and completions are main-queue owned.
public protocol ChatAdapter: AnyObject {
    var state: ChatAdapterState { get }
    func open(_ file: URL) throws
    func send(_ input: String, replyingTo: ActivityMessage?) -> Bool
    func abort()
    func close(_ completion: @escaping () -> Void)
}

/// Optional restoration capability. Stateless implementations may stage the entire transcript
/// here and submit it as role-tagged context with the next user turn.
public protocol ChatContextAdapter: ChatAdapter {
    func reconcile(_ transcript: [ChatLine], completion: @escaping (Result<[ChatLine], Error>) -> Void)
}

/// Optional proactive-message capability. A backend without this cannot acknowledge delivery.
public protocol ChatDeliveryAdapter: ChatAdapter {
    func recordDelivery(_ text: String, source: ActivityMessage.Source, id: UUID, at date: Date, completion: @escaping (Bool) -> Void)
}

/// The newest backend-provided thought blocks for one turn, not part of the transcript.
public struct TurnReasoningWindow {
    static let limit = 8_000
    public private(set) var text = ""
    public private(set) var hasOmittedPrefix = false

    mutating func append(_ block: String) {
        guard !block.isEmpty else { return }
        let joined = text.isEmpty ? block : text + "\n\n" + block
        let recent = joined.suffix(Self.limit)
        hasOmittedPrefix = hasOmittedPrefix || recent.startIndex != joined.startIndex
        text = String(recent)
    }
}

public class ChatAdapterState: ObservableObject {
    @Published public var phase: ChatPhase = .offline
    @Published public var lines: [ChatLine] = []
    @Published public var notice: String?
    @Published public var streamingReplyID: UUID?
    @Published public var progress = "等待模型"
    /// Optional backend-provided reasoning, scoped to the current turn; never a ChatLine.
    @Published public internal(set) var reasoningWindow = TurnReasoningWindow()
    public var turnReasoning: String { reasoningWindow.text }
    @Published public var managingDelivery = false
    @Published public internal(set) var approval: AgentApproval?
    public let liveOutput = PassthroughSubject<(id: UUID, text: String, final: Bool), Never>()
    public let desktopStatus = PassthroughSubject<String, Never>()
    public let sendFailure = PassthroughSubject<String, Never>()

    func reportFailedTurn(_ reason: String?) {
        sendFailure.send((AgentFailureReason.classify(reason) ?? .unknown).summary)
    }
    public let completedReply = PassthroughSubject<ChatLine, Never>()
    public let submittedPrompt = PassthroughSubject<UUID?, Never>()
    public init() {}
}

public struct AgentRegistration {
    public let id: String
    public let name: String
    public let make: (URL, [String: String]) throws -> any ChatAdapter
    var configuredPath: ((Configuration?) -> String?)?
    let makeBackground: ((URL, [String: String], URL) throws -> any BackgroundEngine)?
    public init(id: String, name: String, make: @escaping (URL, [String: String]) throws -> any ChatAdapter,
                background: ((URL, [String: String], URL) throws -> any BackgroundEngine)?) {
        self.id = id; self.name = name; self.make = make; self.makeBackground = background
    }
    // Preserve trailing-closure registration for foreground-only adapters.
    public init(id: String, name: String, make: @escaping (URL, [String: String]) throws -> any ChatAdapter) {
        self.init(id: id, name: name, make: make, background: nil)
    }
}

/// The composition root registers backends; the chat state machine never dispatches on their names.
public struct AgentRegistry {
    public var backends: [AgentRegistration]
    public var defaultID: String
    public init(backends: [AgentRegistration], defaultID: String) {
        self.backends = backends; self.defaultID = defaultID
    }
    public static let standard = AgentRegistry(backends: [
        localCLI("pi", name: "Pi", path: \.piPath, make: { PiChatAdapter(root: $0, environment: $1) }, background: { root, env, directory in
            try FileManager.default.removeItem(at: directory)
            return IsolatedPiRequester(root: root, environment: env, timeout: 90, output: .structured)
        }),
        localCLI("codex", name: "Codex", path: \.codexPath, make: { try CodexChatAdapter(root: $0, environment: $1) }, background: {
            try BackgroundAdapterEngine(CodexChatAdapter(root: $0, environment: $1, backgroundDirectory: $2), directory: $2)
        }),
        localCLI("dsh", name: "DeepSeek", path: \.dshPath, make: { try DSHChatAdapter(root: $0, environment: $1) }, background: {
            try BackgroundAdapterEngine(DSHChatAdapter(root: $0, environment: $1, backgroundDirectory: $2), directory: $2)
        }),
        localCLI("mcode", name: "MiniMax MCode", path: \.mcodePath, make: { try MCodeChatAdapter(root: $0, environment: $1) })
    ], defaultID: "pi")

    private static func localCLI(_ id: String, name: String, path: KeyPath<Configuration, String?>,
                                 make: @escaping (URL, [String: String]) throws -> any ChatAdapter,
                                 background: ((URL, [String: String], URL) throws -> any BackgroundEngine)? = nil) -> AgentRegistration {
        var entry = AgentRegistration(id: id, name: name, make: make, background: background)
        entry.configuredPath = { $0?[keyPath: path] }
        return entry
    }
}

extension ChatLine {
    /// Native engines can assign different local row IDs to equivalent transcript entries.
    func matchesContext(_ other: Self) -> Bool {
        role == other.role && text == other.text && quote == other.quote && source == other.source &&
            (source == nil || id == other.id)
    }
}
