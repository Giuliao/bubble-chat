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

public class ChatAdapterState: ObservableObject {
    @Published public var phase: ChatPhase = .offline
    @Published public var lines: [ChatLine] = []
    @Published public var notice: String?
    @Published public var streamingReplyID: UUID?
    @Published public var progress = "等待模型"
    @Published public var managingDelivery = false
    @Published public internal(set) var approval: AgentApproval?
    public let liveOutput = PassthroughSubject<(id: UUID, text: String, final: Bool), Never>()
    public let desktopStatus = PassthroughSubject<String, Never>()
    public let completedReply = PassthroughSubject<ChatLine, Never>()
    public let submittedPrompt = PassthroughSubject<UUID?, Never>()
    public init() {}
}

public struct AgentRegistration {
    public let id: String
    public let name: String
    public let make: (URL, [String: String]) throws -> any ChatAdapter
    public init(id: String, name: String, make: @escaping (URL, [String: String]) throws -> any ChatAdapter) {
        self.id = id; self.name = name; self.make = make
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
        .init(id: "pi", name: "Pi") { PiChatAdapter(root: $0, environment: $1) },
        .init(id: "codex", name: "Codex") { try CodexChatAdapter(root: $0, environment: $1) },
        .init(id: "dsh", name: "DeepSeek") { try DSHChatAdapter(root: $0, environment: $1) }
    ], defaultID: "pi")
}

extension ChatLine {
    /// Native engines can assign different local row IDs to equivalent transcript entries.
    func matchesContext(_ other: Self) -> Bool {
        role == other.role && text == other.text && quote == other.quote && source == other.source &&
            (source == nil || id == other.id)
    }
}
