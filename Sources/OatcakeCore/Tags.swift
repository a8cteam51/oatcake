// Tags: words a meeting is filed under as well as its folder, so a kind of call ("renewal") can be
// found across clients' folders. They're kept in meeting.json (MeetingMeta.tags) and listed from the
// meetings, so a tag goes when its last meeting drops it. Search finds a tag's meetings with
// `tag:` (SearchQuery).

import Foundation

/**
 * A tag as it's kept: no "#" in front (typing "#renewal" tags a meeting "renewal"), no space at either
 * end, one space for each run of them inside, and no double quotes, which a search for it couldn't
 * have (SearchQuery reads them as the ends of a phrase). nil when that leaves nothing.
 */
public func normalisedTag(_ typed: String) -> String? {
    let tag = typed.replacingOccurrences(of: #"["“”]"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmed
        .replacingOccurrences(of: #"^#+\s*"#, with: "", options: .regularExpression)
    return tag.isEmpty ? nil : tag
}

/// Whether two tags are the same one: their capitals and accents don't matter, as they don't to
/// `tag:` in search (SearchQuery), so "Café" and "cafe" are one tag.
public func sameTag(_ a: String, _ b: String) -> Bool { foldedForSearch(a) == foldedForSearch(b) }

/**
 * `tags` with `typed` added at the end, as normalisedTag keeps it, unless it's there already in any
 * capitals (it stays as it was first typed) or nothing's left of it. `known`: the tags in use in other
 * meetings (tagsInUse), whose capitals a tag typed in others takes, so one tag isn't two spellings.
 */
public func addingTag(_ typed: String, to tags: [String], spelledAs known: [String] = []) -> [String] {
    guard let tag = normalisedTag(typed), !tags.contains(where: { sameTag($0, tag) }) else { return tags }
    return tags + [known.first { sameTag($0, tag) } ?? tag]
}

/// A meeting's tags as meeting.json has them, as they're kept: each one normalised, and once whatever
/// its capitals, in their order. A file edited by hand can have them otherwise.
public func keptTags(_ tags: [String]?) -> [String] {
    (tags ?? []).reduce(into: [String]()) { $0 = addingTag($1, to: $0) }
}

/**
 * Every tag the meetings in `tree` have, once each whatever its capitals and accents, A to Z: what
 * a tag being typed is completed from. One spelt more than one way (by hand, in meeting.json) is
 * spelt as most of its meetings have it, and on a tie as the spelling that sorts first.
 */
public func tagsInUse(_ tree: TreeNode) -> [String] {
    var spellings: [String: [String: Int]] = [:]
    for meeting in tree.allMeetings {
        for tag in meeting.tags { spellings[foldedForSearch(tag), default: [:]][tag, default: 0] += 1 }
    }
    return spellings.values.compactMap { counts in counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

/// The tags in use that complete `typed`: those that start with it first, then those with it anywhere
/// else, whatever the capitals and accents, and none the meeting has already. None until something's
/// typed.
public func tagSuggestions(_ typed: String, from known: [String], leaving had: [String]) -> [String] {
    guard let typed = normalisedTag(typed).map(foldedForSearch) else { return [] }
    let open = known.filter { tag in !had.contains { sameTag($0, tag) } && foldedForSearch(tag).contains(typed) }
    return open.filter { foldedForSearch($0).hasPrefix(typed) } + open.filter { !foldedForSearch($0).hasPrefix(typed) }
}

/// What search is given to find a tag's meetings: `tag:renewal`, or `tag:"q3 review"` for one with a
/// space in it.
public func tagSearch(_ tag: String) -> String {
    tag.contains(where: \.isWhitespace) ? "tag:\"\(tag)\"" : "tag:\(tag)"
}
