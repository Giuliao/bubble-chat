import SwiftUI
import ChatCore

/// Renders the Markdown body of a message plus any attachments encoded by
/// `ChatAttachments.compose` at the end of the stored text.
struct MessageContent: View, Equatable {
    let source: String
    var streaming = false
    var onQuote: ((String) -> Void)? = nil
    var onReference: ((ChatAttachment) -> Void)? = nil

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.source == rhs.source && lhs.streaming == rhs.streaming
    }

    var body: some View {
        let parts = ChatAttachments.split(source)
        VStack(alignment: .leading, spacing: 8) {
            if !parts.body.isEmpty {
                MarkdownMessage(source: parts.body, streaming: streaming, onQuote: onQuote).equatable()
            }
            if !parts.attachments.isEmpty {
                MessageAttachments(attachments: parts.attachments, onReference: onReference)
            }
        }
    }
}
