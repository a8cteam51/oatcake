// Links in the Markdown Oatcake shows (summaries, drafts for sharing, briefs and Ask's answers):
// transcript times like [12:34] become links that jump to that moment, a link to a meeting folder
// opens the meeting, and in what a model wrote for Ask, a web link is shown as text.

import Foundation

/// A link that jumps to a transcript time.
public let stampScheme = "oatcake-stamp"

/// Turns [12:34] into a link to that moment (not inside an existing link's text).
public func linkStamps(_ markdown: String) -> String {
    markdown.replacingOccurrences(of: #"\[(\d{1,2}:\d\d(?::\d\d)?)\](?!\()"#, with: "[$1](\(stampScheme):$1)", options: .regularExpression)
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

/// A Markdown link: its text (an escaped "]" and all) and its target, which has no space or ")".
/// Made once: Ask's answers are drawn again with each change to the window around them.
private let markdownLink = try! NSRegularExpression(pattern: #"\[((?:[^\]\\]|\\.)*)\]\(([^)\s]*)\)"#)

/**
 * Ask's answers come from a model that has read whatever was said on your calls, so a web link in
 * one is shown as plain text rather than made clickable. Links to meetings open in Oatcake. One the
 * model wrote itself reads "Leads sync · Oct 29", like dates elsewhere, whatever its text was; the
 * ones Oatcake made from the model's citations (they carry a time) keep theirs. `now` and `locale`
 * are for that date (meetingLinkText).
 */
public func answerMarkdown(_ markdown: String, now: Date = Date(), locale: Locale = .autoupdatingCurrent) -> String {
    var out = markdown
    for match in markdownLink.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).reversed() {
        guard let whole = Range(match.range, in: markdown), let textRange = Range(match.range(at: 1), in: markdown),
              let hrefRange = Range(match.range(at: 2), in: markdown) else { continue }
        let text = String(markdown[textRange]), href = String(markdown[hrefRange])
        let replacement: String
        if href.range(of: #"^[a-z][a-z0-9+.-]*:"#, options: [.regularExpression, .caseInsensitive]) != nil {
            replacement = text == href ? text : "\(text) (\(href))"
        } else if let url = URL(string: href), meetingStamp(from: url) == nil, let rel = meetingPath(from: url),
                  let label = meetingLinkText(rel, now: now, locale: locale) {
            replacement = "[\(label)](\(href))"
        } else {
            continue
        }
        out.replaceSubrange(Range(NSRange(whole, in: markdown), in: out)!, with: replacement)
    }
    return out
}
