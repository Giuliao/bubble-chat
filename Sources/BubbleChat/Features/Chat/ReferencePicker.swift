import AppKit
import SwiftUI
import ChatCore

@MainActor
final class ReferencePickerModel: ObservableObject {
    @Published var query = ""
    @Published var results: [ChatAttachment] = []
    @Published var highlighted = 0
    private var searchGeneration = UUID()

    func refresh(history: ReferenceHistory) {
        let token = UUID()
        searchGeneration = token
        let current = query
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                history.suggestions(query: current)
            }.value
            guard let self, self.searchGeneration == token else { return }
            self.results = found
            if self.highlighted >= found.count { self.highlighted = max(0, found.count - 1) }
        }
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        highlighted = max(0, min(results.count - 1, highlighted + delta))
    }

    var highlightedItem: ChatAttachment? {
        guard !results.isEmpty else { return nil }
        return results[max(0, min(results.count - 1, highlighted))]
    }
}

/// Borderless AppKit search field so arrow/return/escape keys work inside a popover
/// without relying on SwiftUI focus state.
struct PickerSearchField: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void
    var onMove: (Int) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> PickerTextField {
        let field = PickerTextField(frame: .zero)
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12)
        field.placeholderString = "搜索文件名或路径…"
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.stringValue = text
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("搜索文件引用")
        return field
    }

    func updateNSView(_ field: PickerTextField, context: Context) {
        context.coordinator.owner = self
        if field.stringValue != text { field.stringValue = text }
    }

    final class PickerTextField: NSTextField {
        private var focused = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !focused, let window else { return }
            focused = true
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        fileprivate var owner: PickerSearchField
        init(_ owner: PickerSearchField) { self.owner = owner }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if owner.text != field.stringValue { owner.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)):
                owner.onMove(1); return true
            case #selector(NSResponder.moveUp(_:)):
                owner.onMove(-1); return true
            case #selector(NSResponder.insertNewline(_:)):
                owner.onSubmit(); return true
            case #selector(NSResponder.cancelOperation(_:)):
                owner.onCancel(); return true
            default:
                return false
            }
        }
    }
}

/// Popover opened by typing `@` in the composer. Searches the last referenced
/// directory, shows recent references first, and can hand off to a file chooser.
struct ReferencePicker: View {
    @ObservedObject var composer: Composer
    let accent: Color
    let chooseFiles: () -> Void
    @StateObject private var model = ReferencePickerModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "at").font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
                PickerSearchField(text: $model.query,
                                  onSubmit: { pickHighlighted() },
                                  onMove: { model.move($0) },
                                  onCancel: { composer.cancelMention() })
                if !model.query.isEmpty {
                    Button { model.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain).accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Divider()
            if model.results.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                            resultRow(item, index: index)
                        }
                    }
                }
                .accessibilityLabel("文件引用候选")
            }
            HStack(spacing: 8) {
                Button { chooseFiles() } label: {
                    Label("选择文件或文件夹…", systemImage: "folder")
                        .font(.system(size: 11, weight: .medium))
                }.buttonStyle(.plain).foregroundStyle(accent)
                Spacer()
                Text("↑↓ 选择 · ↵ 引用 · esc 取消").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(width: 410, height: 330)
        .onAppear {
            model.query = ""
            model.refresh(history: composer.referenceHistorySnapshot)
        }
        .onChange(of: model.query) { _ in
            model.highlighted = 0
            model.refresh(history: composer.referenceHistorySnapshot)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(emptyTitle)
                .font(.callout)
            Text(emptyDetail)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.vertical, 4)
    }

    private var emptyTitle: String {
        if !model.query.trimmingCharacters(in: .whitespaces).isEmpty { return "没有匹配的文件" }
        return composer.referenceDirectory == nil ? "还没有可搜索的目录" : "还没有最近引用"
    }

    private var emptyDetail: String {
        if let directory = composer.referenceDirectory {
            return "当前搜索目录：\((directory.path as NSString).abbreviatingWithTildeInPath)。也可以点下方按钮直接选择文件或文件夹。"
        }
        return "先选择一个文件或文件夹，之后这里会记住所在目录，下一次输入 @ 就能按名字搜索项目里的文件。"
    }

    private func resultRow(_ item: ChatAttachment, index: Int) -> some View {
        Button { composer.chooseReference(item) } label: {
            HStack(spacing: 8) {
                if item.kind == .image {
                    AttachmentThumbnail(url: item.url, width: 24, height: 24)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                        .resizable().frame(width: 18, height: 18)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(parentDisplay(item)).font(.system(size: 10)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(item.label).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(index == model.highlighted ? accent.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { model.highlighted = index } }
        .accessibilityLabel("\(item.label) \(item.name)，\(parentDisplay(item))")
    }

    private func parentDisplay(_ item: ChatAttachment) -> String {
        let parent = (item.path as NSString).deletingLastPathComponent
        return (parent as NSString).abbreviatingWithTildeInPath
    }

    private func pickHighlighted() {
        guard let item = model.highlightedItem else { return }
        composer.chooseReference(item)
    }
}
