import Foundation
import ChatCore
import RSSFeature

extension BubbleFeed {
    mutating func enqueueRSSDigest(_ digest: RSSDigest, now: TimeInterval) {
        update(digest.id, text: digest.bubble, final: true, now: now)
    }
}

/// Composition adapter: translates RSS ports without exposing backend selection to the feature.
@MainActor final class RSSIntegration {
    private let chat: ChatSession
    private let advisor: BackgroundAgent

    init(chat: ChatSession) {
        self.chat = chat
        advisor = chat.backgroundAgent(timeout: 40, output: .structured)
    }

    func summarize(_ prompt: String) async throws -> String {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let accepted = advisor.request(prompt: prompt, notifyOnCancel: true) { response in
                    if let response { continuation.resume(returning: response) }
                    else { continuation.resume(throwing: FeedError.digest) }
                }
                if !accepted { continuation.resume(throwing: FeedError.digest) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.advisor.cancel() }
        }
    }

    var readySession: String? {
        guard chat.phase == .ready, !chat.managingDelivery else { return nil }
        return chat.currentSessionFile?.lastPathComponent
    }

    func deliver(_ digest: RSSDigest, to target: String, gate: RSSDeliveryGate) async -> RSSDeliveryResult {
        let archive = chat.archive, id = digest.id
        // Check the recorded target, not whichever conversation happens to be open now.
        let receipt = await Task.detached { try? archive.containsDelivery(id, source: .rss, named: target) }.value
        guard !Task.isCancelled else { return .wait }
        guard let receipt else { return .retry }
        // On recovery, don't emit a second bubble for a write whose outcome was uncertain.
        if receipt { return .recovered }
        guard readySession == target, gate.allows() else { return .wait }
        let ok = await withCheckedContinuation { continuation in
            chat.recordDelivery(digest.summary, source: .rss, id: id) { continuation.resume(returning: $0) }
        }
        guard ok else { return .retry }
        return .committed
    }
}
