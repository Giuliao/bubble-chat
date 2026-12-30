import Foundation

/// A desktop-only representation: no URLs, attachments, HTML rendering, or view dependencies.
public struct BubbleText: Equatable {
    public struct Style: Equatable {
        public fileprivate(set) var headingLevel: Int?
        public fileprivate(set) var listMarker = false
        public fileprivate(set) var lead = false
        public fileprivate(set) var bold = false
        public fileprivate(set) var italic = false
        public fileprivate(set) var code = false
        public fileprivate(set) var link = false
        public fileprivate(set) var strike = false
    }

    public struct Run: Equatable {
        public let text: String
        public let style: Style
    }

    public struct Table: Equatable {
        public struct Cell: Equatable {
            public let range: NSRange
        }
        public let rows: [[Cell]]
        public let columns: Int
    }

    public let string: String
    public let runs: [Run]
    public let table: Table?

    init(plain text: String) {
        string = text
        runs = []; table = nil
    }

    private init(runs: [Run], table: Table? = nil) {
        self.runs = runs; self.table = table
        string = runs.map(\.text).joined()
    }

    private static func renderTable(_ parsed: AttributedString) -> Self? {
        let blocks = ChatMarkdown(parsed: parsed).blocks
        guard let first = blocks.first, case let .cell(id, _, _, _) = first.kind,
              let count = first.tableColumnCount, count > 0,
              blocks.allSatisfy({ if case let .cell(table, _, _, _) = $0.kind { return table == id }; return false }) else { return nil }
        var grouped: [Int: [Int: AttributedString]] = [:]
        for block in blocks {
            guard case let .cell(_, row, column, header) = block.kind else { continue }
            grouped[header ? -1 : row, default: [:]][column] = block.text
        }
        var runs: [Run] = [], rows: [[Table.Cell]] = [], offset = 0
        func append(_ text: String, _ style: Style = Style()) {
            runs.append(Run(text: text, style: style)); offset += text.utf16.count
        }
        for key in grouped.keys.sorted() {
            if !rows.isEmpty { append("\n") }
            var cells: [Table.Cell] = []
            for column in 0..<count {
                if column > 0 { append("\t") }
                let start = offset
                if let value = grouped[key]?[column] {
                    for run in value.runs {
                        let inline = run.inlinePresentationIntent ?? []
                        var style = Style()
                        style.bold = key == -1 || inline.contains(.stronglyEmphasized)
                        style.italic = inline.contains(.emphasized); style.code = inline.contains(.code)
                        style.strike = inline.contains(.strikethrough); style.link = run.link != nil
                        append(String(value[run.range].characters), style)
                    }
                }
                cells.append(.init(range: NSRange(location: start, length: offset - start)))
            }
            rows.append(cells)
        }
        return Self(runs: runs, table: Table(rows: rows, columns: count))
    }

    /// A paragraph can contain a heading directly followed by a table. Split on the
    /// already-parsed table identity, so neither missing blank lines nor literal pipes
    /// (for example inside code) can turn the whole paragraph into raw Markdown.
    static func markdown(_ source: String) -> [Self] {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        guard let parsed = try? AttributedString(markdown: source, options: options) else { return [Self(plain: source)] }
        if parsed.characters.isEmpty {
            // Empty code fences have no text to reveal; unsupported HTML blocks remain literal.
            return source.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") ? [Self(plain: source)] : []
        }
        var pieces: [Self] = []
        var start = parsed.startIndex
        var tableID: Int?
        func append(until end: AttributedString.Index) {
            guard start < end else { return }
            let block = AttributedString(parsed[start..<end])
            let piece = tableID.flatMap { _ in renderTable(block) } ?? renderText(block)
            if !piece.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pieces.append(piece) }
        }
        for run in parsed.runs {
            let id = run.presentationIntent?.components.first { if case .table = $0.kind { return true }; return false }?.identity
            if id != tableID {
                append(until: run.range.lowerBound)
                start = run.range.lowerBound; tableID = id
            }
        }
        append(until: parsed.endIndex)
        return pieces
    }

    private static func renderText(_ parsed: AttributedString) -> Self {
        var out: [Run] = []
        var currentBlock: Int?
        var seenListItems = Set<Int>()
        func append(_ text: String, _ style: Style = Style()) {
            if !text.isEmpty { out.append(Run(text: text, style: style)) }
        }
        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            var style = Style()
            let inline = run.inlinePresentationIntent ?? []
            style.bold = inline.contains(.stronglyEmphasized)
            style.italic = inline.contains(.emphasized)
            style.code = inline.contains(.code)
            style.strike = inline.contains(.strikethrough)
            style.link = run.link != nil && run.imageURL == nil

            var listItems: [(id: Int, ordinal: Int)] = []
            var ordered = false, quoteDepth = 0, blockCode = false
            for component in components {
                switch component.kind {
                case let .header(level): style.headingLevel = level
                case .codeBlock: style.code = true; blockCode = true
                case .blockQuote: quoteDepth += 1
                case let .listItem(ordinal): listItems.append((component.identity, ordinal))
                case .orderedList, .unorderedList:
                    if listItems.count == 1 { ordered = component.kind == .orderedList }
                default: break
                }
            }

            if currentBlock != components.first?.identity {
                if !out.isEmpty { append("\n") }
                currentBlock = components.first?.identity
                if quoteDepth > 0 { append(String(repeating: "│ ", count: quoteDepth)) }
                if let item = listItems.first {
                    let indent = String(repeating: "  ", count: listItems.count - 1)
                    if seenListItems.insert(item.id).inserted {
                        var marker = Style(); marker.listMarker = true
                        append(indent + (ordered ? "\(item.ordinal). " : "• "), marker)
                    }
                    else { append(indent + "  ") }
                }
            }
            var text = String(parsed[run.range].characters)
            if inline.contains(.softBreak) || inline.contains(.lineBreak) {
                text = "\n" + String(repeating: "│ ", count: quoteDepth)
            } else if blockCode, text.last == "\n" {
                text.removeLast() // Foundation supplies one extra terminating newline per code block.
            }
            append(text, style)
        }
        // Only promote a complete sentence explicitly emphasized by the author, never an ordinary opener.
        if out.count > 1, out[0].style.bold, !out[0].style.code, out[0].style.headingLevel == nil,
           out[0].text.count <= 48, let end = out[0].text.last, "。！？.!?".contains(end),
           !out[1].style.bold {
            var lead = out[0].style; lead.lead = true
            out[0] = Run(text: out[0].text, style: lead)
            if !out[1].text.hasPrefix("\n") {
                let following = out[1]
                let body = String(following.text.drop(while: { $0 == " " || $0 == "\t" }))
                out.replaceSubrange(1...1, with: [Run(text: "\n", style: Style())]
                    + (body.isEmpty ? [] : [Run(text: body, style: following.style)]))
            }
        }
        return Self(runs: out)
    }
}
