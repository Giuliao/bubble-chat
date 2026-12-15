import Foundation

/// Lightweight, line-oriented Markdown highlighting for the chat composer.
/// It never rewrites the text: every span is a UTF-16 range of the original input.
public enum ComposerMarkdown {
    public enum Token: Equatable, Sendable {
        case strong, emphasis, strike, inlineCode, codeBlock, codeFence, heading, link, marker
    }

    public struct Span: Equatable, Sendable {
        public let range: NSRange
        public let token: Token
        public init(range: NSRange, token: Token) { self.range = range; self.token = token }
    }

    private static let fenceLine = try! NSRegularExpression(pattern: #"^(`{3,}|~{3,})"#)
    private static let headingLine = try! NSRegularExpression(pattern: #"^( {0,3})(#{1,6})([ \t]+|$)"#)
    private static let quotePrefix = try! NSRegularExpression(pattern: #"^[ \t]*(?:>[ \t]?)+"#)
    private static let listPrefix = try! NSRegularExpression(pattern: #"^([ \t]*)([-*+]|\d{1,9}[.)])([ \t]+)"#)
    private static let inlineCode = try! NSRegularExpression(pattern: #"`([^`\n]+)`"#)
    private static let link = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(([^\)\n]+)\)"#)
    private static let strike = try! NSRegularExpression(pattern: #"~~([^\n]+?)~~"#)
    private static let strongStar = try! NSRegularExpression(pattern: #"\*\*([^\n]+?)\*\*"#)
    private static let strongUnderscore = try! NSRegularExpression(pattern: #"__([^\n]+?)__"#)
    private static let emphasisStar = try! NSRegularExpression(pattern: #"(?<!\*)\*(?!\*)([^*\n]+?)\*(?!\*)"#)
    private static let emphasisUnderscore = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_])_(?!_)([^_\n]+?)_(?![A-Za-z0-9_])"#)

    public static func spans(in source: String) -> [Span] {
        let ns = source as NSString
        let length = ns.length
        guard length > 0 else { return [] }
        var output: [Span] = []
        var fence: Character?
        var start = 0
        while start <= length {
            var end = start
            while end < length, ns.character(at: end) != 10 { end += 1 }
            let content = NSRange(location: start, length: end - start)
            let line = ns.substring(with: content)
            let fenceKind = fenceLine.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))
                .flatMap { firstCharacter(of: line, at: $0.range) }
            if let active = fence {
                if let fenceKind, fenceKind == active {
                    append(&output, content, .codeFence)
                    fence = nil
                } else {
                    append(&output, content, .codeBlock)
                }
            } else if let fenceKind {
                fence = fenceKind
                append(&output, content, .codeFence)
            } else {
                appendLineSpans(line: line, content: content, to: &output)
            }
            if end >= length { break }
            start = end + 1
        }
        return output.sorted {
            $0.range.location == $1.range.location
                ? $0.range.length < $1.range.length
                : $0.range.location < $1.range.location
        }
    }

    private static func firstCharacter(of line: String, at range: NSRange) -> Character? {
        guard range.length > 0, let index = Range(range, in: line)?.lowerBound else { return nil }
        return line[index]
    }

    private static func appendLineSpans(line: String, content: NSRange, to output: inout [Span]) {
        let lineLength = (line as NSString).length
        guard lineLength > 0 else { return }

        if let match = headingLine.firstMatch(in: line, range: NSRange(location: 0, length: lineLength)) {
            append(&output, shifted(match.range(at: 2), by: content.location), .marker)
            let textStart = NSMaxRange(match.range)
            if textStart < lineLength {
                append(&output, shifted(NSRange(location: textStart, length: lineLength - textStart), by: content.location), .heading)
            }
            return
        }

        var inlineStart = 0
        if let match = listPrefix.firstMatch(in: line, range: NSRange(location: 0, length: lineLength)) {
            append(&output, shifted(match.range, by: content.location), .marker)
            inlineStart = NSMaxRange(match.range)
        } else if let match = quotePrefix.firstMatch(in: line, range: NSRange(location: 0, length: lineLength)) {
            append(&output, shifted(match.range, by: content.location), .marker)
            inlineStart = NSMaxRange(match.range)
        }

        let region = NSRange(location: inlineStart, length: lineLength - inlineStart)
        guard region.length > 0 else { return }
        var occupied: [NSRange] = []
        func overlaps(_ range: NSRange) -> Bool {
            occupied.contains { NSIntersectionRange($0, range).length > 0 }
        }
        func addPair(_ regex: NSRegularExpression, contentGroup: Int, token: Token) {
            for match in regex.matches(in: line, range: region) {
                let full = match.range
                guard !overlaps(full) else { continue }
                occupied.append(full)
                let inner = match.range(at: contentGroup)
                let prefix = inner.location - full.location
                if prefix > 0 {
                    append(&output, shifted(NSRange(location: full.location, length: prefix), by: content.location), .marker)
                }
                append(&output, shifted(inner, by: content.location), token)
                let suffix = NSMaxRange(full) - NSMaxRange(inner)
                if suffix > 0 {
                    append(&output, shifted(NSRange(location: NSMaxRange(inner), length: suffix), by: content.location), .marker)
                }
            }
        }

        addPair(inlineCode, contentGroup: 1, token: .inlineCode)

        for match in link.matches(in: line, range: region) {
            let full = match.range
            guard !overlaps(full) else { continue }
            occupied.append(full)
            let label = match.range(at: 1)
            let destination = match.range(at: 2)
            let open = NSRange(location: full.location, length: label.location - full.location)
            let middle = NSRange(location: NSMaxRange(label), length: destination.location - NSMaxRange(label))
            let close = NSRange(location: NSMaxRange(destination), length: NSMaxRange(full) - NSMaxRange(destination))
            append(&output, shifted(open, by: content.location), .marker)
            append(&output, shifted(label, by: content.location), .link)
            append(&output, shifted(middle, by: content.location), .marker)
            append(&output, shifted(destination, by: content.location), .marker)
            append(&output, shifted(close, by: content.location), .marker)
        }

        addPair(strike, contentGroup: 1, token: .strike)
        addPair(strongStar, contentGroup: 1, token: .strong)
        addPair(strongUnderscore, contentGroup: 1, token: .strong)
        addPair(emphasisStar, contentGroup: 1, token: .emphasis)
        addPair(emphasisUnderscore, contentGroup: 1, token: .emphasis)
    }

    private static func shifted(_ range: NSRange, by offset: Int) -> NSRange {
        NSRange(location: range.location + offset, length: range.length)
    }

    private static func append(_ output: inout [Span], _ range: NSRange, _ token: Token) {
        guard range.length > 0 else { return }
        output.append(Span(range: range, token: token))
    }
}
