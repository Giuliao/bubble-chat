import AppKit
import SwiftUI
import ChatCore
import BubbleDesktop

struct MarkdownMessage: View, Equatable {
    let source: String
    var streaming = false
    var onQuote: ((String) -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.source == rhs.source && lhs.streaming == rhs.streaming }

    var body: some View {
        Group {
            if streaming {
                Text(verbatim: source).font(.system(size: 14))
            } else {
                let groups = Self.group(ChatMarkdown(source).blocks)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(groups.indices, id: \.self) { index in
                        switch groups[index][0].kind {
                        case .cell: table(groups[index])
                        case let .code(language): code(groups[index][0], language: language)
                        default: SelectableMessageText(Self.prose(groups[index], color: colorScheme == .dark ? .darkAqua : .aqua),
                                                       onQuote: onQuote)
                        }
                    }
                }
            }
        }.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private static func group(_ blocks: [ChatMarkdown.Block]) -> [[ChatMarkdown.Block]] {
        var groups: [[ChatMarkdown.Block]] = []
        for block in blocks {
            if case let .cell(table, _, _, _) = block.kind,
               let previous = groups.last?.first, case .cell(table, _, _, _) = previous.kind {
                groups[groups.count - 1].append(block)
            } else if let previous = groups.last?.first, isProse(previous.kind), isProse(block.kind) {
                groups[groups.count - 1].append(block)
            } else { groups.append([block]) }
        }
        return groups
    }

    private static func isProse(_ kind: ChatMarkdown.Kind) -> Bool {
        switch kind { case .paragraph, .heading: return true; default: return false }
    }

    private static func prose(_ blocks: [ChatMarkdown.Block], color: NSAppearance.Name) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let label = color == .darkAqua ? NSColor(white: 0.87, alpha: 1) : NSColor(white: 0.12, alpha: 1)
        for (index, block) in blocks.enumerated() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 2; paragraph.paragraphSpacing = 7
            paragraph.firstLineHeadIndent = CGFloat(block.quoteDepth * 8 + max(0, block.listDepth - 1) * 12)
            paragraph.headIndent = paragraph.firstLineHeadIndent
            let level: Int? = { if case let .heading(level) = block.kind { return level }; return nil }()
            let size = CGFloat(level.map { max(14, 22 - 2 * $0) } ?? 14)
            let prefix = String(repeating: "│ ", count: min(4, block.quoteDepth)) + (block.marker.map { $0 + " " } ?? "")
            let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: label, .paragraphStyle: paragraph]
            if !prefix.isEmpty { result.append(NSAttributedString(string: prefix, attributes: base)) }
            for run in block.text.runs {
                let style = run.inlinePresentationIntent ?? []
                var attributes = base
                let weight: NSFont.Weight = style.contains(.stronglyEmphasized) ? .bold : (level == nil ? .regular : .semibold)
                let font = style.contains(.code) ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
                attributes[.font] = style.contains(.emphasized) ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font
                if style.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if let link = run.link { attributes[.link] = link }
                result.append(NSAttributedString(string: String(block.text[run.range].characters), attributes: attributes))
            }
            if index + 1 < blocks.count { result.append(NSAttributedString(string: "\n", attributes: base)) }
        }
        return result
    }

    private func code(_ block: ChatMarkdown.Block, language: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let language, !language.isEmpty { Text(verbatim: language).font(.caption2).foregroundStyle(.secondary) }
            ScrollView(.horizontal) {
                Text(String(block.text.characters).trimmingSuffixNewline).font(.system(size: 12, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: false)
            }
        }.padding(8).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
    }

    private func table(_ cells: [ChatMarkdown.Block]) -> some View {
        let rows = Dictionary(grouping: cells) { block in
            if case let .cell(_, row, _, header) = block.kind { return header ? -1 : row }
            return 0
        }
        return ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(rows.keys.sorted(), id: \.self) { row in
                    GridRow {
                        ForEach(Array((rows[row] ?? []).enumerated()), id: \.offset) { _, cell in
                            Text(cell.text).font(.system(size: 12, weight: row == -1 ? .semibold : .regular))
                                .fixedSize().padding(.vertical, 3)
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                }
            }.padding(8)
        }.background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
    }
}

private extension String {
    var trimmingSuffixNewline: String { hasSuffix("\n") ? String(dropLast()) : self }
}
