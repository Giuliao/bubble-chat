import Foundation

/// A desktop-only representation: no URLs, attachments, HTML rendering, or view dependencies.
public struct BubbleText: Equatable {
    public struct Style: Equatable {
        public fileprivate(set) var headingLevel: Int?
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

    public let string: String
    public let runs: [Run]

    init(plain text: String) {
        string = text
        runs = []
    }

    private init(runs: [Run]) {
        self.runs = runs
        string = runs.map(\.text).joined()
    }

    static func markdown(_ source: String) -> Self {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        guard let parsed = try? AttributedString(markdown: source, options: options) else { return Self(plain: source) }
        if parsed.characters.isEmpty {
            // Empty code fences have no text to reveal; unsupported HTML blocks remain literal.
            return Self(plain: source.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") ? source : "")
        }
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
                case .table: return Self(plain: source)
                default: break
                }
            }

            if currentBlock != components.first?.identity {
                if !out.isEmpty { append("\n") }
                currentBlock = components.first?.identity
                if quoteDepth > 0 { append(String(repeating: "│ ", count: quoteDepth)) }
                if let item = listItems.first {
                    let indent = String(repeating: "  ", count: listItems.count - 1)
                    if seenListItems.insert(item.id).inserted { append(indent + (ordered ? "\(item.ordinal). " : "• ")) }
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
        return Self(runs: out)
    }
}
