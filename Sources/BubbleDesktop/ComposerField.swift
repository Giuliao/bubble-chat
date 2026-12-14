import AppKit
import SwiftUI

/// A stable AppKit field and native field editor. Unrelated chat updates must not reset the selection.
@MainActor public struct ComposerField: NSViewRepresentable {
    @Binding private var text: String
    private let placeholder: String
    private let submit: () -> Void

    public init(text: Binding<String>, placeholder: String, submit: @escaping () -> Void) {
        _text = text; self.placeholder = placeholder; self.submit = submit
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSTextField {
        let field = Field(string: text)
        field.isEditable = true; field.isSelectable = true
        field.isBordered = false; field.isBezeled = false; field.drawsBackground = false
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.setAccessibilityLabel("消息")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    public func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.owner = self
        if field.placeholderString != placeholder { field.placeholderString = placeholder }
        Self.sync(text, to: field)
    }

    static func sync(_ text: String, to field: NSTextField) {
        if let editor = field.currentEditor() as? NSTextView {
            if editor.string == text || editor.hasMarkedText() { return }
            let range = editor.selectedRange()
            field.stringValue = text
            if editor.string != text { editor.string = text }
            let length = (text as NSString).length
            let start = min(range.location, length)
            editor.setSelectedRange(NSRange(location: start, length: min(range.length, length - start)))
        } else if field.stringValue != text { field.stringValue = text }
    }

    private final class Field: NSTextField {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window,
                      window.firstResponder === window || window.firstResponder == nil else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    public final class Coordinator: NSObject, NSTextFieldDelegate {
        fileprivate var owner: ComposerField
        fileprivate init(_ owner: ComposerField) { self.owner = owner }
        public func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let value = field.currentEditor()?.string ?? field.stringValue
            if owner.text != value { owner.text = value }
        }
        public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
            owner.submit(); return true
        }
    }
}
