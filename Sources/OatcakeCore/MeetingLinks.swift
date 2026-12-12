// Links in the Markdown Oatcake shows (summaries, drafts for sharing, briefs and Ask's answers):
// transcript times like [12:34] become links that jump to that moment, a link to a meeting folder
// opens the meeting, and in what a model wrote for Ask, a web link is shown as text.

import Foundation

/// A link that jumps to a transcript time.
public let stampScheme = "oatcake-stamp"

/**
 * Turns [12:34] into a link to that moment. Not in code, where the link's Markdown would show; not
 * in a longer link's text or address, inline or a reference to a definition ("[see [12:34]][ref]"),
 * where it would make a link inside a link; and not a reference link named like a time, written on
 * a line of its own ("[12:34]: https://…") and used elsewhere, which stays the link it was written
 * as. A line like one with no address after it ("[12:34]: Agreed.") is a time: as a definition,
 * Markdown would hide it.
 */
public func linkStamps(_ markdown: String) -> String {
    let text = Markup(markdown)
    let count = text.bytes.count
    // Where a time is left as it is: code, then the text and target of each link.
    var left = text.code()
    // Reference links' definitions, by label; one named like a time only with an address after it.
    var definitions: [String: String] = [:]
    var named = Set<String>()
    for line in text.lines where line.lowerBound < count && !left[line.lowerBound] {
        guard let definition = text.definition(line) else { continue }
        let label = text.string(definition.label), address = text.string(definition.address)
        if text.timeEnd(at: definition.label.lowerBound - 1) == definition.label.upperBound {
            guard definition.angled || address.range(of: #"^[a-z][a-z0-9+.-]*:\S"#, options: [.regularExpression, .caseInsensitive]) != nil
            else { continue }
            named.insert(label)
        }
        if definitions[labelKey(label)] == nil { definitions[labelKey(label)] = address }
    }
    var opens: [Int] = []
    var i = 0
    while i < count {
        if left[i] {
            i += 1
            continue
        }
        switch text.bytes[i] {
        case .backslash:
            i += 2
            continue
        case .openBracket:
            opens.append(i)
        case .closeBracket:
            if let open = opens.popLast(), let link = text.link(open, i, defined: definitions) {
                // Its own "[" too: a time that is a link's whole text ("[12:34][ref]") is that link's.
                for k in open..<link.end { left[k] = true }
                i = link.end
                continue
            }
        default:
            break
        }
        i += 1
    }
    var out: [UInt8] = []
    out.reserveCapacity(count + count / 4)
    i = 0
    while i < count {
        if !left[i], text.bytes[i] == .backslash {
            // An escaped "[" starts no time.
            out += text.bytes[i..<min(i + 2, count)]
            i += 2
        } else if !left[i], let close = text.timeEnd(at: i), text[close + 1] != .openParen, !named.contains(text.string((i + 1)..<close)) {
            let time = text.bytes[(i + 1)..<close]
            out += [.openBracket] + time + Array("](\(stampScheme):".utf8) + time + [.closeParen]
            i = close + 1
        } else {
            out.append(text.bytes[i])
            i += 1
        }
    }
    return String(decoding: out, as: UTF8.self)
        // Two times side by side ("[01:02][01:22]") keep a space between them.
        .replacingOccurrences(of: #"(\(\#(stampScheme):[^)]*\))(?=\[)"#, with: "$1 ", options: .regularExpression)
}

/// A link target that's a meeting folder (relative to the Meetings folder), or nil for anything else.
public func meetingPath(from url: URL) -> String? {
    guard url.scheme == nil else { return nil }
    var rel = url.absoluteString.components(separatedBy: "#")[0]
    rel = rel.removingPercentEncoding ?? rel
    rel = rel.replacingOccurrences(of: #"^\./"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"/+$"#, with: "", options: .regularExpression)
    if rel.range(of: #"\.(md|json)$"#, options: [.regularExpression, .caseInsensitive]) != nil {
        rel = rel.split(separator: "/").dropLast().joined(separator: "/")
    }
    return rel.isEmpty ? nil : rel
}

/// The time a link to a meeting carries ("…#12:34"): where in its transcript to open it.
public func meetingStamp(from url: URL) -> String? {
    guard let stamp = url.fragment, stamp.range(of: #"^\d{1,2}:\d\d(:\d\d)?$"#, options: .regularExpression) != nil else { return nil }
    return stamp
}

/**
 * Ask's answers come from a model that has read whatever was said on your calls, so a web link in
 * one is shown as plain text rather than made clickable, however Markdown writes it: inline, with a
 * title or its address in angle brackets, as a reference to a definition, as an address alone in
 * angle brackets, or as an image (which loses its "!"), and in another link's text too. Links to
 * meetings open in Oatcake. One the model wrote itself reads "Leads sync · Oct 29", like dates
 * elsewhere, whatever its text was; the ones Oatcake made from the model's citations (they carry a
 * time) keep theirs. `now` and `locale` are for that date (meetingLinkText).
 */
public func answerMarkdown(_ markdown: String, now: Date = Date(), locale: Locale = .autoupdatingCurrent) -> String {
    let text = Markup(markdown)
    let count = text.bytes.count
    // Reference links' definitions, each label as Markdown matches them to its address. Their lines
    // are left as they are: Markdown never shows them.
    var definitions: [String: String] = [:]
    var definitionLines = [Bool](repeating: false, count: count)
    for line in text.lines {
        guard let definition = text.definition(line) else { continue }
        let label = labelKey(text.string(definition.label))
        if definitions[label] == nil { definitions[label] = text.string(definition.address) }
        for k in line { definitionLines[k] = true }
    }
    // Each link as Markdown reads it. A link inside another's text is the link (an image is no link
    // here), and the "[" of the other is then only text: it's escaped in what's written, so it stays
    // text once the link inside it is.
    var links: [MarkdownLink] = []
    var opens: [Int] = []
    var unopened: [Int] = []
    func isImage(_ open: Int) -> Bool { text[open - 1] == .bang && !text.escaped(open - 1) }
    var i = 0
    while i < count {
        if definitionLines[i] {
            i += 1
            continue
        }
        switch text.bytes[i] {
        case .backslash:
            i += 2
            continue
        case .openBracket:
            opens.append(i)
        case .lessThan:
            if let end = text.autolinkEnd(from: i) {
                let address = (i + 1)..<(end - 1)
                links.append(MarkdownLink(whole: i..<end, text: address, address: text.string(address)))
                i = end
                continue
            }
        case .closeBracket:
            guard let open = opens.popLast(), let found = text.link(open, i, defined: definitions) else { break }
            let image = isImage(open)
            links.append(MarkdownLink(whole: (image ? open - 1 : open)..<found.end, text: (open + 1)..<i, address: found.address,
                                      reference: found.reference, image: image))
            if !image {
                unopened += opens.filter { !isImage($0) }
                opens.removeAll { !isImage($0) }
            }
            i = found.end
            continue
        default:
            break
        }
        i += 1
    }
    let sorted = links.sorted { $0.whole.lowerBound < $1.whole.lowerBound }
    /// What a link is shown as instead of what was written, or nil to keep that: a web link as its
    /// text and its address, and what a link to a meeting says.
    func written(_ link: MarkdownLink) -> String? {
        let href = link.address
        if href.range(of: #"^[a-z][a-z0-9+.-]*:"#, options: [.regularExpression, .caseInsensitive]) != nil {
            // Its text as it's shown: an address in angle brackets in it, or an image, is text too.
            let words = shown(link.text)
            return words == href ? words : "\(words) (\(href))"
        }
        guard !link.image, let url = URL(string: href), meetingStamp(from: url) == nil, let rel = meetingPath(from: url),
              let label = meetingLinkText(rel, now: now, locale: locale) else { return nil }
        // Only its text changes: where it goes stays as it was written.
        return link.reference.map { "[\(label)][\($0)]" } ?? "[\(label)]" + text.string((link.text.upperBound + 1)..<link.whole.upperBound)
    }
    /// What's in `range` as it's shown: each link in it as `written` has it (one kept as it was written
    /// has what's in its text shown in turn), and each "[" that opens no link escaped.
    func shown(_ range: Range<Int>) -> String {
        var first = 0, last = sorted.count
        while first < last {
            let middle = (first + last) / 2
            if sorted[middle].whole.lowerBound < range.lowerBound { first = middle + 1 } else { last = middle }
        }
        var edits: [(range: Range<Int>, with: String)] = []
        var taken: [Range<Int>] = []
        for link in sorted[first...] {
            guard link.whole.lowerBound < range.upperBound else { break }
            guard link.whole.lowerBound >= (taken.last?.upperBound ?? range.lowerBound), link.whole.upperBound <= range.upperBound else { continue }
            taken.append(link.whole)
            edits.append(written(link).map { (link.whole, $0) } ?? (link.text, shown(link.text)))
        }
        edits += unopened.filter { open in range.contains(open) && !taken.contains { $0.contains(open) } }.map { ($0..<$0, "\\") }
        var out = "", done = range.lowerBound
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            out += text.string(done..<edit.range.lowerBound) + edit.with
            done = edit.range.upperBound
        }
        return out + text.string(done..<range.upperBound)
    }
    return shown(0..<count)
}

/// A link in Markdown, as answerMarkdown finds it: where it is, its text, where it goes, and the
/// label it's written with when it's a reference to a definition.
private struct MarkdownLink {
    var whole: Range<Int>
    var text: Range<Int>
    var address: String
    var reference: String?
    var image = false
}

/// A reference link's label as Markdown matches it to a definition: capitals, and the space in and around it, don't count.
private func labelKey(_ label: String) -> String {
    label.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
}

/**
 * Markdown as its bytes, for finding its code and its links: every character Markdown marks them
 * with is ASCII, so none is part of a letter written in more than one byte. Reading past either end
 * gives 0, which is none of them.
 */
private struct Markup {
    let bytes: [UInt8]

    init(_ markdown: String) { bytes = Array(markdown.utf8) }

    subscript(_ i: Int) -> UInt8 { bytes.indices.contains(i) ? bytes[i] : 0 }

    func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    /// Each line, without its line break.
    var lines: [Range<Int>] {
        var lines: [Range<Int>] = [], start = 0
        for (i, byte) in bytes.enumerated() where byte == .newline {
            lines.append(start..<i)
            start = i + 1
        }
        lines.append(start..<bytes.count)
        return lines
    }

    /// Whether the character at `i` is escaped by a backslash before it (and not by one that is itself escaped).
    func escaped(_ i: Int) -> Bool {
        var j = i - 1
        while self[j] == .backslash { j -= 1 }
        return (i - 1 - j) % 2 == 1
    }

    /// Which characters are code: a fenced block's, its fences and all, and a span's in backticks,
    /// which can run on past a line break but not past the end of a paragraph.
    func code() -> [Bool] {
        var code = [Bool](repeating: false, count: bytes.count)
        var fence: (mark: UInt8, length: Int)?
        for line in lines {
            if let open = fence {
                if closes(line, open) { fence = nil }
            } else if let opened = opensFence(line) {
                fence = opened
            } else {
                continue
            }
            for i in line.lowerBound..<min(line.upperBound + 1, bytes.count) { code[i] = true }
        }
        var i = 0
        while i < bytes.count {
            if code[i] || bytes[i] != .backtick {
                i += bytes[i] == .backslash && !code[i] ? 2 : 1
                continue
            }
            // A span ends at the next run of as many backticks; with none, they're only backticks.
            let run = backticks(at: i)
            var j = i + run, end: Int?
            while j < bytes.count, !code[j], !blankLine(after: j) {
                guard bytes[j] == .backtick else {
                    j += 1
                    continue
                }
                if backticks(at: j) == run {
                    end = j + run
                    break
                }
                j += backticks(at: j)
            }
            if let end { for k in i..<end { code[k] = true } }
            i = end ?? i + run
        }
        return code
    }

    private func backticks(at i: Int) -> Int {
        var j = i
        while self[j] == .backtick { j += 1 }
        return j - i
    }

    /// Whether a line break at `i` ends a paragraph: the next line is blank, or there is none.
    private func blankLine(after i: Int) -> Bool {
        guard bytes[i] == .newline else { return false }
        var j = i + 1
        while self[j] == .space || self[j] == .tab || self[j] == .carriageReturn { j += 1 }
        return j >= bytes.count || bytes[j] == .newline
    }

    /// Where a line's text starts, past its indent and a quote's ">".
    private func start(of line: Range<Int>) -> Int {
        var i = line.lowerBound
        while i < line.upperBound, [.space, .tab, .greaterThan].contains(bytes[i]) { i += 1 }
        return i
    }

    /// The fence a line opens a code block with: three backticks or tildes or more ("```swift").
    private func opensFence(_ line: Range<Int>) -> (mark: UInt8, length: Int)? {
        let i = start(of: line), mark = self[i]
        guard mark == .backtick || mark == .tilde else { return nil }
        var j = i
        while j < line.upperBound, bytes[j] == mark { j += 1 }
        // A backtick fence's language has no backtick in it: "```a```" is code within a line.
        guard j - i >= 3, mark == .tilde || !bytes[j..<line.upperBound].contains(.backtick) else { return nil }
        return (mark, j - i)
    }

    /// Whether a line ends a code block that `fence` opened: as many of its marks or more, and nothing after them.
    private func closes(_ line: Range<Int>, _ fence: (mark: UInt8, length: Int)) -> Bool {
        let i = start(of: line)
        var j = i
        while j < line.upperBound, bytes[j] == fence.mark { j += 1 }
        return j - i >= fence.length && bytes[j..<line.upperBound].allSatisfy { $0 == .space || $0 == .tab || $0 == .carriageReturn }
    }

    /// Where the "]" is of a time in brackets that starts at `i`: "[12:34]", "[3:09]", "[1:02:03]".
    func timeEnd(at i: Int) -> Int? {
        guard self[i] == .openBracket, (1...2).contains(digits(at: i + 1)) else { return nil }
        var j = i + 1 + digits(at: i + 1)
        guard self[j] == .colon, digits(at: j + 1) == 2 else { return nil }
        j += 3
        if self[j] == .colon {
            guard digits(at: j + 1) == 2 else { return nil }
            j += 3
        }
        return self[j] == .closeBracket ? j : nil
    }

    private func digits(at i: Int) -> Int {
        var j = i
        while (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self[j]) { j += 1 }
        return j - i
    }

    /// Spaces and tabs from `i`, and one line break among them at most.
    private func skipSpace(_ i: inout Int) {
        var breaks = 0
        while self[i] == .space || self[i] == .tab || self[i] == .carriageReturn || (self[i] == .newline && breaks == 0) {
            if self[i] == .newline { breaks += 1 }
            i += 1
        }
    }

    /**
     * An inline link's target, from the "(" after its text: its address (without angle brackets
     * round it) and where the target ends, past its ")". An address can have brackets in pairs in
     * it, and a title after it in quotes or brackets. Nil when it isn't one: a space in the address,
     * say, or no ")".
     */
    func target(from paren: Int) -> (address: Range<Int>, end: Int)? {
        guard self[paren] == .openParen else { return nil }
        var i = paren + 1
        skipSpace(&i)
        let address: Range<Int>
        if self[i] == .lessThan {
            var j = i + 1
            while j < bytes.count, ![.greaterThan, .lessThan, .newline].contains(bytes[j]) { j += bytes[j] == .backslash ? 2 : 1 }
            guard self[j] == .greaterThan else { return nil }
            address = (i + 1)..<j
            i = j + 1
        } else {
            var j = i, depth = 0
            while j < bytes.count, bytes[j] > .space, bytes[j] != 0x7f {
                if bytes[j] == .openParen { depth += 1 }
                if bytes[j] == .closeParen {
                    if depth == 0 { break }
                    depth -= 1
                }
                j += bytes[j] == .backslash ? 2 : 1
            }
            guard depth == 0, j <= bytes.count else { return nil }
            address = i..<j
            i = j
        }
        let afterAddress = i
        skipSpace(&i)
        if i > afterAddress, let close = closer(self[i]) {
            // A title ends in its paragraph.
            var j = i + 1
            while j < bytes.count, bytes[j] != close, !blankLine(after: j) { j += bytes[j] == .backslash ? 2 : 1 }
            guard self[j] == close else { return nil }
            i = j + 1
            skipSpace(&i)
        }
        return self[i] == .closeParen ? (address, i + 1) : nil
    }

    /// What closes a link's title that opens with this.
    private func closer(_ byte: UInt8) -> UInt8? {
        switch byte {
        case .quote, .apostrophe: byte
        case .openParen: .closeParen
        default: nil
        }
    }

    /// Where the "]" is of a reference link's label that starts at `i`, the "[" after its text: no
    /// other brackets in it, and no more than a thousand characters.
    func labelEnd(from i: Int) -> Int? {
        guard self[i] == .openBracket else { return nil }
        var j = i + 1
        while j < bytes.count, j - i <= 1_000, bytes[j] != .closeBracket {
            if bytes[j] == .openBracket { return nil }
            j += bytes[j] == .backslash ? 2 : 1
        }
        return self[j] == .closeBracket && j - i <= 1_000 ? j : nil
    }

    /**
     * The link whose text is between the "[" at `open` and the "]" at `close`, when they make one:
     * an inline link, or a reference to a definition (`defined`: their addresses, by labelKey) as
     * "[text][label]", "[text][]" or "[text]". Where it ends, where it goes, and a reference's label.
     */
    func link(_ open: Int, _ close: Int, defined: [String: String]) -> (end: Int, address: String, reference: String?)? {
        if let target = target(from: close + 1) { return (target.end, string(target.address), nil) }
        // Most Markdown has no definitions, and every time in brackets would otherwise be looked up.
        guard !defined.isEmpty else { return nil }
        let words = string((open + 1)..<close)
        if let end = labelEnd(from: close + 1) {
            // A label that names nothing makes no link, and the text before it is then no link either.
            let label = end == close + 2 ? words : string((close + 2)..<end)
            return defined[labelKey(label)].map { (end + 1, $0, label) }
        }
        return defined[labelKey(words)].map { (close + 1, $0, words) }
    }

    /**
     * A reference link's definition, when that's what a line is: "[label]: address" with the address
     * in angle brackets or not, then a title or not, and nothing more. Its label and its address. Only
     * one on a line of its own, not in a list or a quote.
     */
    func definition(_ line: Range<Int>) -> (label: Range<Int>, address: Range<Int>, angled: Bool)? {
        var i = line.lowerBound
        while i < line.upperBound, i - line.lowerBound < 3, bytes[i] == .space { i += 1 }
        guard i < line.upperBound, let close = labelEnd(from: i), close < line.upperBound, self[close + 1] == .colon,
              bytes[(i + 1)..<close].contains(where: { $0 > .space }) else { return nil }
        func isSpace(_ j: Int) -> Bool { j < line.upperBound && [.space, .tab, .carriageReturn].contains(bytes[j]) }
        var j = close + 2
        while isSpace(j) { j += 1 }
        let address: Range<Int>, angled = self[j] == .lessThan && j < line.upperBound
        if angled {
            var end = j + 1
            while end < line.upperBound, bytes[end] != .greaterThan, bytes[end] != .lessThan { end += 1 }
            guard end < line.upperBound, bytes[end] == .greaterThan else { return nil }
            address = (j + 1)..<end
            j = end + 1
        } else {
            var end = j
            while end < line.upperBound, !isSpace(end) { end += 1 }
            guard end > j else { return nil }
            address = j..<end
            j = end
        }
        let afterAddress = j
        while isSpace(j) { j += 1 }
        if j < line.upperBound {
            guard j > afterAddress, let closing = closer(bytes[j]) else { return nil }
            var end = j + 1
            while end < line.upperBound, bytes[end] != closing { end += bytes[end] == .backslash ? 2 : 1 }
            guard end < line.upperBound else { return nil }
            j = end + 1
            while isSpace(j) { j += 1 }
            guard j >= line.upperBound else { return nil }
        }
        return ((i + 1)..<close, address, angled)
    }

    /// The end, past its ">", of an address in angle brackets ("<https://example.com>") from its "<":
    /// a scheme of 2 to 32 letters, digits and "+.-", a colon, and no space or "<" before the ">".
    func autolinkEnd(from i: Int) -> Int? {
        func isLetter(_ byte: UInt8) -> Bool { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte | 0x20) }
        guard self[i] == .lessThan, isLetter(self[i + 1]) else { return nil }
        var j = i + 2
        while isLetter(self[j]) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self[j]) || [.plus, .dot, .hyphen].contains(self[j]) { j += 1 }
        guard (2...32).contains(j - i - 1), self[j] == .colon else { return nil }
        j += 1
        while j < bytes.count, bytes[j] > .space, bytes[j] != 0x7f, bytes[j] != .lessThan, bytes[j] != .greaterThan { j += 1 }
        return self[j] == .greaterThan ? j + 1 : nil
    }
}

private extension UInt8 {
    static let backslash = UInt8(ascii: "\\"), openBracket = UInt8(ascii: "["), closeBracket = UInt8(ascii: "]")
    static let openParen = UInt8(ascii: "("), closeParen = UInt8(ascii: ")"), lessThan = UInt8(ascii: "<"), greaterThan = UInt8(ascii: ">")
    static let backtick = UInt8(ascii: "`"), tilde = UInt8(ascii: "~"), colon = UInt8(ascii: ":"), bang = UInt8(ascii: "!")
    static let quote = UInt8(ascii: "\""), apostrophe = UInt8(ascii: "'"), plus = UInt8(ascii: "+"), dot = UInt8(ascii: "."), hyphen = UInt8(ascii: "-")
    static let space = UInt8(ascii: " "), tab = UInt8(ascii: "\t"), newline = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")
}
