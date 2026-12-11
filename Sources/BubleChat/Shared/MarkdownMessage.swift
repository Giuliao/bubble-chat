import SwiftUI
import ChatCore

struct MarkdownMessage: View, Equatable {
    let source: String
    var streaming = false

    var body: some View {
        Group {
            if streaming {
                Text(verbatim: source).font(.system(size: 14))
            } else {
                let groups = Self.group(ChatMarkdown(source).blocks)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(groups.indices, id: \.self) { index in
                        if case .cell = groups[index][0].kind { table(groups[index]) }
                        else { block(groups[index][0]) }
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
            } else { groups.append([block]) }
        }
        return groups
    }

    private func block(_ block: ChatMarkdown.Block) -> some View {
        HStack(alignment: .top, spacing: 6) {
            if let marker = block.marker { Text(verbatim: marker).font(.system(size: 14)).foregroundStyle(.secondary) }
            styled(block)
        }
        .padding(.leading, CGFloat(max(0, block.listDepth - (block.marker == nil ? 0 : 1))) * 12)
        .padding(.leading, CGFloat(min(4, block.quoteDepth)) * 9)
        .overlay(alignment: .leading) {
            if block.quoteDepth > 0 { Capsule().fill(.secondary.opacity(0.45)).frame(width: 2) }
        }
    }

    @ViewBuilder private func styled(_ block: ChatMarkdown.Block) -> some View {
        switch block.kind {
        case let .heading(level):
            Text(block.text).font(.system(size: CGFloat(max(14, 22 - level * 2)), weight: .semibold))
                .accessibilityAddTraits(.isHeader)
        case let .code(language):
            VStack(alignment: .leading, spacing: 4) {
                if let language, !language.isEmpty { Text(verbatim: language).font(.caption2).foregroundStyle(.secondary) }
                ScrollView(.horizontal) {
                    Text(String(block.text.characters).trimmingSuffixNewline).font(.system(size: 12, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }.padding(8).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        default:
            Text(block.text).font(.system(size: 14)).lineSpacing(2)
        }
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
