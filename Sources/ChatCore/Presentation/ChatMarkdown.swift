import Foundation

/// Native Markdown blocks and table cells for the chat and desktop renderers.
public struct ChatMarkdown {
    public enum Kind: Equatable { case paragraph, heading(Int), code(String?), cell(table: Int, row: Int, column: Int, header: Bool) }
    public struct Block {
        public let kind: Kind
        public var text: AttributedString
        public let quoteDepth: Int
        public let listDepth: Int
        public let marker: String?
        public var tableColumnCount: Int? = nil
    }
    public let blocks: [Block]

    public init(_ source: String) {
        self.init(parsed: try? AttributedString(markdown: source), fallback: source)
    }

    init(parsed: AttributedString?, fallback: String = "") {
        guard let parsed, !parsed.characters.isEmpty else {
            blocks = [.init(kind: .paragraph, text: AttributedString(fallback), quoteDepth: 0, listDepth: 0, marker: nil)]
            return
        }
        var output: [Block] = [], previous: Int?, seenItems = Set<Int>()
        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            let identity = components.first?.identity
            var kind = Kind.paragraph, quoteDepth = 0, listDepth = 0, marker: String?
            var column: Int?, columnCount: Int?, row = 0, isHeader = false
            for (index, component) in components.enumerated() {
                switch component.kind {
                case let .header(level): kind = .heading(level)
                case let .codeBlock(languageHint): kind = .code(languageHint)
                case .blockQuote: quoteDepth += 1
                case let .listItem(ordinal):
                    listDepth += 1
                    if listDepth == 1, previous != identity, seenItems.insert(component.identity).inserted {
                        let ordered = components.dropFirst(index + 1).first?.kind == .orderedList
                        marker = ordered ? "\(ordinal)." : "•"
                    }
                case let .tableCell(index): column = index
                case let .tableRow(index): row = index
                case .tableHeaderRow: isHeader = true
                case let .table(columns):
                    if let column { kind = .cell(table: component.identity, row: row, column: column, header: isHeader) }
                    columnCount = columns.count
                default: break
                }
            }
            var text = AttributedString(parsed[run.range])
            text.presentationIntent = nil
            text.imageURL = nil // keep the alt text; never load remote media
            if let url = run.link {
                let scheme = url.scheme?.lowercased()
                if run.imageURL != nil || (scheme != "https" && scheme != "http") || url.host == nil { text.link = nil }
            }
            if run.inlinePresentationIntent?.contains(.lineBreak) == true || run.inlinePresentationIntent?.contains(.softBreak) == true {
                text = AttributedString("\n")
            }
            if output.isEmpty || previous != identity {
                output.append(.init(kind: kind, text: text, quoteDepth: quoteDepth, listDepth: listDepth, marker: marker, tableColumnCount: columnCount))
            } else {
                output[output.count - 1].text += text
            }
            previous = identity
        }
        blocks = output
    }
}
