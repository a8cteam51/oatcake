// Where a summary's points come from. Each point the model writes ends with the time of the
// transcript line it rests on, "[12:34]", which the window makes a link to that line. And what you
// wrote yourself is copied in by Oatcake, word for word, under a heading of its own at the end
// ("Your notes"), so it's told apart from what the model wrote. Neither is left to the model: its
// reply is text from a stranger, so a time is kept only as the time of a line in the transcript,
// and the section is written, taken off and put back here.

import Foundation

// MARK: - The time each point rests on

/// Said after the summary's instructions, whichever they are (Oatcake's own, yours or a
/// template's), for a transcript that has times. The times are read back and checked here, so this
/// isn't for changing in Settings.
let summaryTimesFormat = """
    Give each point its source: end every bullet point, or every sentence where the summary isn't in bullet points, with the time of the transcript line it rests on, in square brackets as the transcript writes it, like [12:34]. Use only a time that starts a line of the transcript above, and give a point no time rather than guess one. Put no times in headings.
    """

/// The same for a call done in parts, where the model joins notes that have their times already.
let mergeTimesFormat = "Keep the [mm:ss] time each point in the notes ends with, with that point, and add no times of your own."

/// The same for Change Summary…, said after its task.
let changeTimesFormat = "- Keep each [mm:ss] time that's in the summary with its point. End a point you add with the time of the transcript line it rests on, in the same form, or with no time rather than a guess."

/// A time as a summary writes it and the window makes a link of it: "[12:34]", with the space before
/// it, and not the text of a link ("[12:34](…)").
private let timeInSummary = try! NSRegularExpression(pattern: "([ \\t]*)\\[(\(stampForm))\\](?!\\()")

/// Several times in one pair of brackets, "[12:34, 15:02]" or "[12:34–12:50]": what a model writes
/// for a point that rests on more than one line.
private let timesTogether = try! NSRegularExpression(pattern: "\\[(\(stampForm)(?:\\s*(?:,|;|&|and|to|–|—|-)\\s*\(stampForm))+)\\](?!\\()")

private let oneTime = try! NSRegularExpression(pattern: stampForm)

/// `text` with each match of `regex` replaced by what `replacement` makes of its groups.
private func replacing(_ regex: NSRegularExpression, in text: String, _ replacement: ([String?]) -> String) -> String {
    var out = text
    for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
        guard let range = Range(match.range, in: out) else { continue }
        out.replaceSubrange(range, with: replacement(groups(match, in: text)))
    }
    return out
}

/// One line of a summary with each of its times kept as `keep` writes it, or taken out where that's
/// nil. A line that loses a time loses what only held the time too: brackets round it, a dash before it.
private func line(_ line: String, keepingTimes keep: (String) -> String?) -> String {
    // "[12:34, 15:02]" is two times: each is kept or dropped on its own.
    let apart = replacing(timesTogether, in: line) { found in
        let inside = found[1] ?? ""
        return oneTime.matches(in: inside, range: NSRange(inside.startIndex..., in: inside))
            .compactMap { Range($0.range, in: inside).map { "[\(inside[$0])]" } }.joined(separator: " ")
    }
    var dropped = false
    let checked = replacing(timeInSummary, in: apart) { found in
        if let kept = keep(found[2] ?? "") { return (found[1] ?? "") + kept }
        dropped = true
        return ""
    }
    guard dropped else { return checked }
    let tidied = checked.replacingOccurrences(of: #"[ \t]*\(\s*\)"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"[ \t]+[—–-][ \t]*$"#, with: "", options: .regularExpression)
    // A time that opened the line leaves its space behind.
    return line.first?.isWhitespace == false ? String(tidied.drop { $0 == " " || $0 == "\t" }) : tidied
}

/// The times a summary gives, in seconds.
func times(in summary: String) -> Set<Double> {
    var found = Set<Double>()
    for row in summary.components(separatedBy: "\n") {
        _ = line(row) { stamp in
            found.insert(seconds(stamp))
            return nil
        }
    }
    return found
}

/**
 * A summary as the model wrote it, with its times checked against the transcript it's about. A
 * time is kept only when a line of the transcript starts at it, written as that line writes it.
 * Any other is taken out and its point stays: it's never moved to a line nearby, which would say
 * the point rests on words it may not. `kept` are times that stay whatever the transcript says: the
 * ones a summary had before Change Summary…, which are yours if they aren't a line's.
 */
func checkedTimes(_ summary: String, in transcript: String, keeping kept: Set<Double> = []) -> String {
    let lines = Dictionary(parseTranscript(transcript).map { ($0.at, $0.stamp) }, uniquingKeysWith: { first, _ in first })
    return summary.components(separatedBy: "\n").map { row in
        line(row) { stamp in
            let at = seconds(stamp)
            return lines[at].map { "[\($0)]" } ?? (kept.contains(at) ? "[\(stamp)]" : nil)
        }
    }.joined(separator: "\n")
}

private let todoTime = try! NSRegularExpression(pattern: " — \\[(\(stampForm))\\]$")

/// The to-dos the model wrote (todoLines), without a time past the last line of the transcript: the
/// call had ended, so nothing was agreed then. The to-do stays. A time within the call is kept even
/// when no line starts at it, as it opens the transcript at the line before.
func todosWithinCall(_ todos: [String], _ transcript: String) -> [String] {
    let last = parseTranscript(transcript).map(\.at).max() ?? -1
    return todos.map { line in
        guard let time = firstMatch(todoTime, line), let stamp = time[1], seconds(stamp) > last else { return line }
        return String(line.dropLast(" — [\(stamp)]".count))
    }
}

// MARK: - A summary without its times

/// A time as it's taken out of a summary: in brackets, several in one pair ("[12:34–15:00]",
/// "[12:34, 15:02]"), or made a link of by the window. Not the text of a web link.
private let timeToken = try! NSRegularExpression(
    pattern: "\\[\(stampForm)(?:\\s*(?:,|;|&|and|to|–|—|-)\\s*\(stampForm))*\\](?:\\(\(stampScheme):[^)\\s]*\\)|(?!\\())")

/// Code, where a time is part of what's quoted and stays: a fenced block (to the end of the text when
/// it isn't closed), and a span in backticks.
private let codeBlock = try! NSRegularExpression(pattern: "^[ \\t]*(```|~~~)[^\\n]*\\n.*?(?:^[ \\t]*\\1[ \\t]*$|\\z)",
                                                 options: [.anchorsMatchLines, .dotMatchesLineSeparators])
private let codeSpan = try! NSRegularExpression(pattern: "(`+)[^`\\n][^\\n]*?\\1")

/// Between times that go together: "[12:34]–[15:00]", "[12:34], [15:02]", "[12:34] and [15:02]". To
/// the very end (\z, not $, which also matches before a line break): times on two lines aren't one group.
private let betweenTimes = try! NSRegularExpression(pattern: #"^[ \t]*(?:[,;&–—-]|and|to)?[ \t]*\z"#)
/// What can come before a line's words: its indent, a heading's #s, a quote's >, a list's marker (as
/// Markdown writes it, or as the window draws it) and a to-do's box.
private let lineOpening = try! NSRegularExpression(pattern: #"^[ \t]*(?:#{1,6}[ \t]+)?(?:>[ \t]*)*(?:(?:[-*+•◦]|\d+[.)])[ \t]+)?(?:\[[ xX]\][ \t]+)?$"#)
/// After a time that opens a line: its space, and what set it off from the words ("[12:34] — Venue").
private let separatorAfter = try! NSRegularExpression(pattern: #"^[ \t]*(?:[,;:—–-][ \t]*)?"#)
/// After a time that ends a point: nothing, or the point's closing punctuation.
private let endOfPoint = try! NSRegularExpression(pattern: #"^[ \t]*(?:[).,;:!?]|$)"#)
/// Before a time that ends a point: a comma, or a dash with a space before it ("Jane Doe — [12:34]").
private let separatorBefore = try! NSRegularExpression(pattern: #"(?:[ \t]*[,;]|[ \t]+[—–-])[ \t]*$"#)

/// Where Markdown has code: its fenced blocks, and the spans in backticks outside them.
private func codeRanges(_ markdown: String) -> [NSRange] {
    let whole = NSRange(markdown.startIndex..., in: markdown)
    let blocks = codeBlock.matches(in: markdown, range: whole).map(\.range)
    var outside: [NSRange] = [], from = 0
    for block in blocks + [NSRange(location: whole.length, length: 0)] {
        outside.append(NSRange(location: from, length: block.location - from))
        from = NSMaxRange(block)
    }
    return blocks + outside.flatMap { codeSpan.matches(in: markdown, range: $0).map(\.range) }
}

/**
 * What to cut from `text` to take out the times at `times` (each a time's whole Markdown, or a link
 * the window drew), so that what's left reads as if they'd never been there. Times side by side, or
 * with only a dash, a comma or "and" between them, go as one. With each goes what only held it:
 * brackets with nothing else in them, the comma or dash before it at the end of a point, and its
 * space. One that opens a line takes the space or separator after it instead, so a list's marker, a
 * to-do's box and a heading's #s stay as they were. Words are the writer's and stay, even one that
 * only pointed at the time ("at [12:34]" leaves "at"): the model ends each point with its time, so
 * only a line edited by hand reads that way, and a word left over does less harm than one taken
 * that was meant. Pure, so the window's own text can be cut by it as Markdown is (withoutTimes).
 */
public func timeCuts(_ text: String, at times: [NSRange]) -> [NSRange] {
    let ns = text as NSString
    /// Where `regex` matches between `from` and `to`, which its ^ and $ are held to.
    func match(_ regex: NSRegularExpression, _ from: Int, _ to: Int) -> NSRange? {
        regex.firstMatch(in: text, range: NSRange(location: from, length: to - from))?.range
    }
    func isSpace(_ at: Int) -> Bool { at >= 0 && at < ns.length && (ns.character(at: at) == 0x20 || ns.character(at: at) == 0x09) }

    var groups: [NSRange] = []
    for time in times.sorted(by: { $0.location < $1.location }) {
        if let last = groups.last, time.location >= NSMaxRange(last), match(betweenTimes, NSMaxRange(last), time.location) != nil {
            groups[groups.count - 1] = NSUnionRange(last, time)
        } else {
            groups.append(time)
        }
    }
    var cuts: [NSRange] = []
    for group in groups {
        var lineStart = 0, lineEnd = 0
        ns.getLineStart(&lineStart, end: nil, contentsEnd: &lineEnd, for: group)
        var start = group.location, end = NSMaxRange(group)
        // Brackets with only the time in them, "([12:34])" or "( [12:34] )", go with it.
        while true {
            var before = start, after = end
            while before > lineStart, isSpace(before - 1) { before -= 1 }
            while after < lineEnd, isSpace(after) { after += 1 }
            guard before > lineStart, after < lineEnd, ns.character(at: before - 1) == 0x28, ns.character(at: after) == 0x29 else { break }
            start = before - 1
            end = after + 1
        }
        if match(lineOpening, lineStart, start) != nil {
            end += match(separatorAfter, end, lineEnd)?.length ?? 0
        } else if match(endOfPoint, end, lineEnd) != nil, let separator = match(separatorBefore, lineStart, start) {
            start = separator.location
        } else {
            while start > lineStart, isSpace(start - 1) { start -= 1 }
        }
        // Two times apart that aren't one group ("[12:34]: [15:00]") can each reach into the other's cut.
        if let last = cuts.last, start <= NSMaxRange(last) {
            cuts[cuts.count - 1] = NSUnionRange(last, NSRange(location: start, length: end - start))
        } else {
            cuts.append(NSRange(location: start, length: end - start))
        }
    }
    return cuts
}

/// A summary without its times, for a reader they mean nothing to: someone who wasn't on the call
/// (a draft for sharing, and Copy and Share with Include times when copying or sharing turned off),
/// or the model writing from summaries alone (a brief), which would cite them as if it had read the
/// transcript. A time in code is quoted, not cited, and stays.
public func withoutTimes(_ summary: String) -> String {
    let code = codeRanges(summary)
    let times = timeToken.matches(in: summary, range: NSRange(summary.startIndex..., in: summary)).map(\.range)
        .filter { time in !code.contains { NSIntersectionRange($0, time).length > 0 } }
    let out = NSMutableString(string: summary)
    for cut in timeCuts(summary, at: times).reversed() { out.deleteCharacters(in: cut) }
    return out as String
}

// MARK: - Your notes

/// The heading your notes go under at the end of a summary.
public let yourNotesHeading = "## Your notes"

/// That heading as it's looked for: at any level, in any case, bold or with a colon, so a section
/// whose heading you've restyled is still your notes.
private let yourNotesLine = try! NSRegularExpression(pattern: #"^(#{1,6})[ \t]+\**your notes:?\**:?[ \t]*$"#,
                                                     options: [.anchorsMatchLines, .caseInsensitive])

/**
 * A summary as its two parts: what the model wrote (with your edits), and its "Your notes" section,
 * which is everything from that heading to the end ("" when there's none). To the end, because
 * notes can have headings of their own, so the next heading doesn't say where they stop. Put side
 * by side again, the two are the summary exactly.
 */
func summaryParts(_ summary: String) -> (body: String, yourNotes: String) {
    guard let found = yourNotesLine.firstMatch(in: summary, range: NSRange(summary.startIndex..., in: summary)),
          let heading = Range(found.range, in: summary) else { return (summary, "") }
    return (String(summary[..<heading.lowerBound]), String(summary[heading.lowerBound...]))
}

private func withoutSpaceAtEnd(_ text: String) -> String {
    text.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
}

/**
 * A summary without its "Your notes" section: what leaves the meeting for other people (Copy,
 * Share, dragging a meeting out, the draft for sharing), and what the model and other apps are
 * given wherever they get your notes beside it or were never given them (Ask, a brief, Change
 * Summary…, the MCP server). Your notes are private, and they're in notes.md. A summary with no
 * such section comes back as it is.
 */
public func withoutYourNotes(_ summary: String) -> String {
    let parts = summaryParts(summary)
    guard !parts.yourNotes.isEmpty else { return summary }
    let body = withoutSpaceAtEnd(parts.body)
    return body.isEmpty ? "" : body + "\n"
}

/**
 * A summary with your notes (notes.md as it is) under their own heading at its end, word for word:
 * only the title block older versions opened the file with is left off. A meeting with no notes
 * gets no section, and nor does a summary with nothing in it: the notes alone would pass for one,
 * and the meeting would stop offering to write it.
 */
func withYourNotes(_ summary: String, notes: String) -> String {
    let own = stripHeader(notes).replacingOccurrences(of: #"^(?:[ \t]*\n)+|\s+$"#, with: "", options: .regularExpression)
    guard !own.isEmpty, !summary.trimmed.isEmpty else { return summary }
    return withoutSpaceAtEnd(summary) + "\n\n\(yourNotesHeading)\n\n\(own)\n"
}

/// A summary with everything but its "Your notes" section changed by `change`: renaming speakers
/// leaves your notes as they are there, as it leaves notes.md.
func outsideYourNotes(_ summary: String, _ change: (String) -> String) -> String {
    let parts = summaryParts(summary)
    return change(parts.body) + parts.yourNotes
}

/**
 * The model's summary without a section it headed "Your notes" itself. That heading is Oatcake's:
 * under it are your words, copied, never the model's account of them. The model's section runs to
 * its next heading of the same level or above, so a topic it wrote after it is kept.
 */
func withoutNotesSectionOfModels(_ reply: String) -> String {
    var kept: [String] = []
    /// The level of the "Your notes" heading whose section is being passed over.
    var skipping: Int?
    for row in reply.components(separatedBy: "\n") {
        if let found = firstMatch(yourNotesLine, row), let level = found[1]?.count {
            skipping = min(skipping ?? level, level)
            continue
        }
        if let level = skipping {
            guard row.range(of: "^#{1,\(level)}[ \\t]", options: .regularExpression) != nil else { continue }
            skipping = nil
        }
        kept.append(row)
    }
    return kept.joined(separator: "\n")
}
