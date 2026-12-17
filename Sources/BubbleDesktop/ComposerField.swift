import AppKit
import SwiftUI
import ChatCore
import UniformTypeIdentifiers

/// A multi-line AppKit composer with live Markdown highlighting, Shift+Enter
/// newlines, and drag/paste hand-off for files and images.
@MainActor public struct ComposerField: NSViewRepresentable {
    public enum ReturnAction: Equatable { case submit, newline }

    public struct Actions {
        public var submit: () -> Void
        public var mention: (NSRange) -> Void
        public var addFiles: ([URL]) -> Void
        public var addImageData: (Data) -> Void
        public var dragTarget: (Bool) -> Void
        public var focusRequest: Int

        public init(submit: @escaping () -> Void,
                    mention: @escaping (NSRange) -> Void = { _ in },
                    addFiles: @escaping ([URL]) -> Void = { _ in },
                    addImageData: @escaping (Data) -> Void = { _ in },
                    dragTarget: @escaping (Bool) -> Void = { _ in },
                    focusRequest: Int = 0) {
            self.submit = submit
            self.mention = mention
            self.addFiles = addFiles
            self.addImageData = addImageData
            self.dragTarget = dragTarget
            self.focusRequest = focusRequest
        }
    }

    @Binding private var text: String
    @Binding private var focused: Bool
    private let placeholder: String
    private let actions: Actions

    public init(text: Binding<String>, focused: Binding<Bool>, placeholder: String,
                submit: @escaping () -> Void,
                mention: @escaping (NSRange) -> Void = { _ in },
                addFiles: @escaping ([URL]) -> Void = { _ in },
                addImageData: @escaping (Data) -> Void = { _ in },
                dragTarget: @escaping (Bool) -> Void = { _ in },
                focusRequest: Int = 0) {
        _text = text
        _focused = focused
        self.placeholder = placeholder
        actions = Actions(submit: submit, mention: mention, addFiles: addFiles,
                          addImageData: addImageData, dragTarget: dragTarget, focusRequest: focusRequest)
    }

    public static let minHeight: CGFloat = 24
    public static let maxHeight: CGFloat = 118

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.wantsLayer = false

        let view = Self.makeTextView(text: text, placeholder: placeholder)
        view.delegate = context.coordinator
        view.focusChanged = { [weak coordinator = context.coordinator] focused in
            guard let coordinator, coordinator.owner.focused != focused else { return }
            coordinator.owner.focused = focused
        }
        view.mentionHandler = { [weak coordinator = context.coordinator] range in
            coordinator?.owner.actions.mention(range)
        }
        view.addFiles = { [weak coordinator = context.coordinator] urls in
            coordinator?.owner.actions.addFiles(urls)
        }
        view.addImageData = { [weak coordinator = context.coordinator] data in
            coordinator?.owner.actions.addImageData(data)
        }
        view.dragTargetChanged = { [weak coordinator = context.coordinator] targeted in
            coordinator?.owner.actions.dragTarget(targeted)
        }
        scroll.documentView = view
        context.coordinator.textView = view
        context.coordinator.scrollView = scroll
        context.coordinator.lastText = text
        context.coordinator.lastStyledText = text
        context.coordinator.lastFocusRequest = actions.focusRequest
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.owner = self
        guard let view = scroll.documentView as? ComposerTextView else { return }
        view.placeholderText = placeholder
        if context.coordinator.lastStyledText != text || view.string != text {
            Self.sync(text, to: view)
            context.coordinator.lastStyledText = text
            context.coordinator.invalidateSize()
        }
        context.coordinator.lastText = text
        if actions.focusRequest != context.coordinator.lastFocusRequest {
            context.coordinator.lastFocusRequest = actions.focusRequest
            focus(scroll: scroll, view: view, coordinator: context.coordinator)
        }
    }

    private func focus(scroll: NSScrollView, view: ComposerTextView, coordinator: Coordinator) {
        DispatchQueue.main.async { [weak view, weak scroll, weak coordinator] in
            guard let view, let scroll, let coordinator, coordinator.owner.focused,
                  let window = scroll.window, window.isKeyWindow,
                  window.firstResponder !== view else { return }
            window.makeFirstResponder(view)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak view, weak scroll, weak coordinator] in
            guard let view, let scroll, let coordinator, coordinator.owner.focused,
                  let window = scroll.window, window.isKeyWindow,
                  window.firstResponder !== view else { return }
            window.makeFirstResponder(view)
        }
    }

    static func makeTextView(text: String, placeholder: String = "") -> ComposerTextView {
        let view = ComposerTextView(frame: .zero)
        view.isEditable = true
        view.isSelectable = true
        view.isRichText = true
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 0, height: 4)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.usesFontPanel = false
        view.font = baseFont
        view.setAccessibilityLabel("消息")
        view.placeholderText = placeholder
        view.string = text
        Self.applyMarkdown(to: view)
        return view
    }

    static var baseFont: NSFont { NSFont.systemFont(ofSize: NSFont.systemFontSize) }

    static func baseAttributes() -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        paragraph.lineBreakMode = .byWordWrapping
        return [.font: baseFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }

    /// Keep the binding in sync without disturbing the user's selection.
    static func sync(_ text: String, to view: NSTextView) {
        if view.hasMarkedText() { return }
        if view.string != text {
            let range = view.selectedRange()
            view.string = text
            let length = (text as NSString).length
            let start = min(range.location, length)
            view.setSelectedRange(NSRange(location: start, length: min(range.length, length - start)))
        }
        applyMarkdown(to: view)
        view.needsDisplay = true
    }

    static func applyMarkdown(to view: NSTextView) {
        guard !view.hasMarkedText(), let storage = view.textStorage else { return }
        let length = storage.length
        let base = baseAttributes()
        storage.beginEditing()
        if length > 0 {
            storage.setAttributes(base, range: NSRange(location: 0, length: length))
            for span in ComposerMarkdown.spans(in: view.string) {
                guard NSMaxRange(span.range) <= length else { continue }
                var attributes = base
                switch span.token {
                case .strong:
                    attributes[.font] = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .bold)
                case .heading:
                    attributes[.font] = NSFont.systemFont(ofSize: NSFont.systemFontSize + 1, weight: .semibold)
                case .emphasis:
                    attributes[.font] = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
                case .strike:
                    attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                case .inlineCode, .codeBlock:
                    attributes[.font] = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                case .codeFence:
                    attributes[.font] = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                    attributes[.foregroundColor] = NSColor.secondaryLabelColor
                case .link:
                    attributes[.foregroundColor] = NSColor.linkColor
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                case .marker:
                    attributes[.foregroundColor] = NSColor.secondaryLabelColor
                }
                storage.addAttributes(attributes, range: span.range)
            }
        }
        storage.endEditing()
        view.typingAttributes = base
    }

    nonisolated public static func returnAction(for modifiers: NSEvent.ModifierFlags) -> ReturnAction {
        modifiers.contains(.shift) || modifiers.contains(.option) ? .newline : .submit
    }

    static func contentHeight(of view: NSTextView, width: CGFloat) -> CGFloat {
        guard let container = view.textContainer, let layout = view.layoutManager else { return minHeight }
        let contentWidth = max(1, width - view.textContainerInset.width * 2)
        container.widthTracksTextView = false
        container.containerSize = CGSize(width: contentWidth, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height
        container.widthTracksTextView = true
        return ceil(used) + view.textContainerInset.height * 2
    }

    static func measuredHeight(of view: NSTextView, width: CGFloat) -> CGFloat {
        let full = contentHeight(of: view, width: width)
        return min(max(full, minHeight), maxHeight)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let view = scroll.documentView as? NSTextView else { return nil }
        let candidate = proposal.width ?? scroll.bounds.width
        guard candidate.isFinite, candidate > 1 else { return nil }
        let width = candidate
        if abs(view.frame.width - width) > 0.5 { view.frame.size.width = width }
        let full = Self.contentHeight(of: view, width: width)
        if abs(view.frame.height - max(full, 1)) > 0.5 { view.frame.size.height = max(full, 1) }
        let height = min(max(full, Self.minHeight), Self.maxHeight)
        return CGSize(width: width, height: height)
    }

    final class ComposerTextView: NSTextView {
        var focusChanged: ((Bool) -> Void)?
        var mentionHandler: ((NSRange) -> Void)?
        var addFiles: (([URL]) -> Void)?
        var addImageData: ((Data) -> Void)?
        var dragTargetChanged: ((Bool) -> Void)?
        var placeholderText = "" {
            didSet { if oldValue != placeholderText { needsDisplay = true } }
        }
        private var refreshScheduled = false
        private var dragActive = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard string.isEmpty, !placeholderText.isEmpty, !hasMarkedText() else { return }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font ?? ComposerField.baseFont,
                .foregroundColor: NSColor.placeholderTextColor
            ]
            let origin = CGPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
                                 y: textContainerInset.height)
            (placeholderText as NSString).draw(at: origin, withAttributes: attributes)
        }

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            scheduleFocusRefresh()
            return accepted
        }

        override func resignFirstResponder() -> Bool {
            let accepted = super.resignFirstResponder()
            scheduleFocusRefresh()
            return accepted
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window {
                NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
                NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleFocusRefresh()
            guard let window else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(keyWindowChanged(_:)), name: name, object: window)
            }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window,
                      window.firstResponder === window || window.firstResponder == nil else { return }
                window.makeFirstResponder(self)
            }
        }

        @objc private func keyWindowChanged(_ note: Notification) { scheduleFocusRefresh() }

        static func ownsFocus(inKeyWindow: Bool, responder: NSResponder?, textView: NSTextView) -> Bool {
            inKeyWindow && responder === textView
        }

        func scheduleFocusRefresh() {
            guard !refreshScheduled else { return }
            refreshScheduled = true
            // AppKit switches the first responder before the key-window state settles.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshScheduled = false
                self.focusChanged?(Self.ownsFocus(inKeyWindow: self.window?.isKeyWindow == true,
                                                  responder: self.window?.firstResponder, textView: self))
            }
        }

        override func keyDown(with event: NSEvent) {
            // Handle Shift/Option+Return before key binding dispatch so the modifier
            // comes from the actual event even when NSApp.currentEvent is unavailable.
            if !hasMarkedText(), event.keyCode == 36 || event.keyCode == 76,
               event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                insertText("\n", replacementRange: selectedRange())
                return
            }
            super.keyDown(with: event)
        }

        override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            if item.action == #selector(paste(_:)), isEditable, Self.hasDraggableContent(.general) { return true }
            return super.validateUserInterfaceItem(item)
        }

        override func paste(_ sender: Any?) {
            let pasteboard = NSPasteboard.general
            if pasteAttachment(from: pasteboard) { return }
            if pasteboard.availableType(from: [.string]) != nil { pasteAsPlainText(sender) }
            else { super.paste(sender) }
        }

        @discardableResult func pasteAttachment(from pasteboard: NSPasteboard) -> Bool {
            guard isEditable else { return false }
            let urls = Self.fileURLs(from: pasteboard)
            if !urls.isEmpty, let addFiles { addFiles(urls); return true }
            // Browser and screenshot apps may include alt text or the source URL as well.
            if let addImageData, let data = Self.imageData(from: pasteboard) { addImageData(data); return true }
            return false
        }

        static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
            (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        }

        private static let preferredImageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]

        private static func imageTypes(from pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
            let available = pasteboard.types ?? []
            return preferredImageTypes.filter { available.contains($0) } + available.filter { type in
                !preferredImageTypes.contains(type) && UTType(type.rawValue)?.conforms(to: .image) == true
            }
        }

        static func imageData(from pasteboard: NSPasteboard) -> Data? {
            for type in imageTypes(from: pasteboard) {
                if let data = pasteboard.data(forType: type), !data.isEmpty { return data }
            }
            return nil
        }

        static func hasDraggableContent(_ pasteboard: NSPasteboard) -> Bool {
            pasteboard.availableType(from: [.fileURL]) != nil || !imageTypes(from: pasteboard).isEmpty
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard Self.hasDraggableContent(sender.draggingPasteboard) else { return super.draggingEntered(sender) }
            dragActive = true
            dragTargetChanged?(true)
            return .copy
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            Self.hasDraggableContent(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            if dragActive { dragActive = false; dragTargetChanged?(false) }
        }

        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
            Self.hasDraggableContent(sender.draggingPasteboard) || super.prepareForDragOperation(sender)
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let pasteboard = sender.draggingPasteboard
            if dragActive || Self.hasDraggableContent(pasteboard) {
                dragActive = false
                dragTargetChanged?(false)
            }
            let urls = Self.fileURLs(from: pasteboard)
            if !urls.isEmpty { addFiles?(urls); return true }
            if let data = Self.imageData(from: pasteboard) { addImageData?(data); return true }
            return super.performDragOperation(sender)
        }
    }

    public final class Coordinator: NSObject, NSTextViewDelegate {
        fileprivate var owner: ComposerField
        weak var textView: ComposerTextView?
        weak var scrollView: NSScrollView?
        var lastText = ""
        var lastStyledText: String?
        var lastFocusRequest = 0
        private var styling = false

        fileprivate init(_ owner: ComposerField) { self.owner = owner }

        func invalidateSize() {
            textView?.invalidateIntrinsicContentSize()
            scrollView?.invalidateIntrinsicContentSize()
        }

        public func textDidBeginEditing(_ notification: Notification) {
            (notification.object as? ComposerTextView)?.scheduleFocusRefresh()
        }

        public func textDidEndEditing(_ notification: Notification) {
            (notification.object as? ComposerTextView)?.scheduleFocusRefresh()
        }

        public func textDidChange(_ notification: Notification) {
            guard !styling, let view = notification.object as? ComposerTextView else { return }
            let value = view.string
            if owner.text != value { owner.text = value }
            if !view.hasMarkedText() {
                let caret = view.selectedRange()
                if caret.length == 0,
                   let location = ComposerText.mentionLocation(previous: lastText, current: value, caret: caret.location) {
                    view.mentionHandler?(NSRange(location: location, length: 1))
                }
                lastText = value
                styling = true
                ComposerField.applyMarkdown(to: view)
                styling = false
                lastStyledText = value
                invalidateSize()
            } else {
                lastStyledText = nil
            }
            view.needsDisplay = true
        }

        public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let modifiers = NSApp.currentEvent?.modifierFlags ?? []
                if ComposerField.returnAction(for: modifiers) == .newline {
                    textView.insertText("\n", replacementRange: textView.selectedRange())
                } else {
                    owner.actions.submit()
                }
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                textView.insertText("\n", replacementRange: textView.selectedRange())
                return true
            }
            return false
        }
    }
}
