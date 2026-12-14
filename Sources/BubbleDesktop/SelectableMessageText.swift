import AppKit
import SwiftUI

/// One native selection surface for all adjacent text blocks in a message.
@MainActor public struct SelectableMessageText: NSViewRepresentable {
    let content: NSAttributedString
    public init(_ content: NSAttributedString) { self.content = content }

    public func makeNSView(context: Context) -> NSTextView {
        let view = MessageView(frame: .zero)
        view.isEditable = false; view.isSelectable = true
        view.drawsBackground = false; view.isRichText = true
        view.isHorizontallyResizable = false; view.isVerticallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        Self.sync(content, to: view)
        return view
    }

    public func updateNSView(_ view: NSTextView, context: Context) {
        Self.sync(content, to: view)
    }

    static func sync(_ content: NSAttributedString, to view: NSTextView) {
        guard let store = view.textStorage, !store.isEqual(to: content) else { return }
        let prior = view.selectedRange()
        store.setAttributedString(content)
        if prior.location <= store.length, prior.length <= store.length - prior.location { view.setSelectedRange(prior) }
        view.invalidateIntrinsicContentSize()
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        let natural = max(1, ceil(content.size().width))
        let width = max(1, min(proposal.width ?? natural, natural))
        guard let container = view.textContainer, let layout = view.layoutManager else { return nil }
        container.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: max(1, ceil(layout.usedRect(for: container).height)))
    }

    private final class MessageView: NSTextView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}
