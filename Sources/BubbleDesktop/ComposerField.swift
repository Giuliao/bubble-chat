import AppKit
import SwiftUI

/// A stable AppKit field and native field editor. Unrelated chat updates must not reset the selection.
@MainActor public struct ComposerField: NSViewRepresentable {
    @Binding private var text: String
    @Binding private var focused: Bool
    private let placeholder: String
    private let submit: () -> Void

    public init(text: Binding<String>, focused: Binding<Bool>, placeholder: String, submit: @escaping () -> Void) {
        _text = text; _focused = focused; self.placeholder = placeholder; self.submit = submit
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSTextField {
        let field = Self.makeField(text: text)
        field.delegate = context.coordinator
        field.focusChanged = { [weak coordinator = context.coordinator] focused in
            guard let coordinator, coordinator.owner.focused != focused else { return }
            coordinator.owner.focused = focused
        }
        return field
    }

    static func makeField(text: String) -> Field {
        let field = Field(string: text)
        field.isEditable = true; field.isSelectable = true
        field.isBordered = false; field.isBezeled = false; field.drawsBackground = false
        field.focusRingType = .none; field.cell?.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.setAccessibilityLabel("消息")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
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

    final class Field: NSTextField {
        var focusChanged: ((Bool) -> Void)?
        private var refreshScheduled = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            defer { scheduleFocusRefresh() }
            super.mouseDown(with: event)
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

        static func ownsFocus(inKeyWindow: Bool, responder: NSResponder?, field: NSTextField, editor: NSText?) -> Bool {
            guard inKeyWindow, let responder else { return false }
            return responder === field || (editor != nil && responder === editor)
        }

        func scheduleFocusRefresh() {
            guard !refreshScheduled else { return }
            refreshScheduled = true
            // AppKit switches to its shared field editor before updating firstResponder.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshScheduled = false
                self.focusChanged?(Self.ownsFocus(inKeyWindow: self.window?.isKeyWindow == true,
                                                  responder: self.window?.firstResponder, field: self, editor: self.currentEditor()))
            }
        }
    }

    public final class Coordinator: NSObject, NSTextFieldDelegate {
        fileprivate var owner: ComposerField
        fileprivate init(_ owner: ComposerField) { self.owner = owner }
        public func controlTextDidBeginEditing(_ notification: Notification) {
            (notification.object as? Field)?.scheduleFocusRefresh()
        }
        public func controlTextDidEndEditing(_ notification: Notification) {
            (notification.object as? Field)?.scheduleFocusRefresh()
        }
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
