import AppKit
import SwiftUI

/// One native selection surface for all adjacent text blocks in a message.
@MainActor public struct SelectableMessageText: NSViewRepresentable {
    let content: NSAttributedString
    let onQuote: ((String) -> Void)?
    public init(_ content: NSAttributedString, onQuote: ((String) -> Void)? = nil) {
        self.content = content
        self.onQuote = onQuote
    }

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
        view.quoteHandler = onQuote
        Self.sync(content, to: view)
        return view
    }

    public func updateNSView(_ view: NSTextView, context: Context) {
        (view as? MessageView)?.quoteHandler = onQuote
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
        var quoteHandler: ((String) -> Void)?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = super.menu(for: event) ?? NSMenu()
            let range = selectedRange()
            guard range.length > 0, quoteHandler != nil else { return menu }
            let selected = (string as NSString).substring(with: range)
            guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return menu }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let item = NSMenuItem(title: "引用选中文字", action: #selector(quoteSelection(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            return menu
        }

        @objc private func quoteSelection(_ sender: Any?) {
            let range = selectedRange()
            guard range.length > 0 else { return }
            quoteHandler?((string as NSString).substring(with: range))
        }
    }
}
