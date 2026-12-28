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
    aToZ(tagCounts(tree)).map(\.tag)
}

/// Tags or categories with their counts, A to Z: the order those in use are listed in wherever they
/// are (completing one being typed, the sidebar's Tags and Categories).
func aToZ(_ counts: [(tag: String, meetings: Int)]) -> [(tag: String, meetings: Int)] {
    counts.sorted { $0.tag.localizedStandardCompare($1.tag) == .orderedAscending }
}

/// Each tag the meetings in `tree` have, spelt as tagsInUse spells it, with how many meetings have it.
/// `tags`: what's counted for a meeting, which for categoriesInUse is its category.
func tagCounts(_ tree: TreeNode, _ tags: (TreeNode) -> [String] = \.tags) -> [(tag: String, meetings: Int)] {
    var spellings: [String: [String: Int]] = [:]
    for meeting in tree.allMeetings {
        for tag in tags(meeting) { spellings[foldedForSearch(tag), default: [:]][tag, default: 0] += 1 }
    }
    return spellings.values.compactMap { counts in
        counts.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { ($0.key, counts.values.reduce(0, +)) }
    }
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

// Suggested tags: with a summary of a whole meeting, the model is asked for a few tags to file it
// under, as one more task after the same transcript (summarise, as chapters are). They're kept in
// meeting.json (MeetingMeta.suggestedTags) until each is added or dismissed in the meeting's header,
// or the next summary's take their place: nothing is tagged until you choose a suggestion.

/// The most tags suggested with a summary.
let maxSuggestedTags = 3

/// The longest tag the model may suggest, in characters. One typed by hand may be longer; one the
/// model writes that's longer than this is a sentence, not a tag.
let longestSuggestedTag = 40

/// The most tags in use the model is given to reuse, so the request stays small whatever the library holds.
let tagsGivenToReuse = 30

/**
 * The tags in use the model is given to reuse with a meeting's summary: those most of the meetings in
 * `tree` have first (tied ones A to Z), spelt as tagsInUse spells them, `tagsGivenToReuse` at most.
 * Not those the meeting has (`had`), which aren't suggested, nor any it couldn't suggest back.
 */
func tagsToReuse(_ tree: TreeNode, leaving had: [String]) -> [String] {
    let open = tagCounts(tree).filter { used in suggestableTag(used.tag) != nil && !had.contains { sameTag($0, used.tag) } }
    let ordered = open.sorted { $0.meetings != $1.meetings ? $0.meetings > $1.meetings : $0.tag.localizedStandardCompare($1.tag) == .orderedAscending }
    return ordered.prefix(tagsGivenToReuse).map(\.tag)
}

/**
 * What the model is asked for a meeting's tags, after it has been given the transcript. The app reads
 * the reply back, so this isn't for changing in Settings. `known`: the tags in use (tagsToReuse),
 * written as a JSON list, each as JSON writes a string: a tag can't break that, whatever is in it (a
 * backslash, say), as it can a list with commas.
 */
func tagsTask(reusing known: [String]) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    let written = known.compactMap { tag in (try? encoder.encode(tag)).map { String(decoding: $0, as: UTF8.self) } }
    let reuse = written.isEmpty ? ""
        : "\nThe tags already in use, most used first: [\(written.joined(separator: ", "))]. Where one of them fits, use it, spelt exactly as it is there."
    return """
        Suggest at most \(maxSuggestedTags) tags to file this meeting under, so it can be found later with others like it: each one to three words for the kind of meeting, or the client, project or subject it was about, not the people in it. Fewer, or none, if nothing fits well.\(reuse)
        Reply as JSON: {"tags": [...]}.
        """
}

/// The shape the suggested tags come back in.
let tagsSchema = #"{"type":"object","properties":{"tags":{"type":"array","items":{"type":"string"}}},"required":["tags"]}"#

/// A tag the model suggested, as normalisedTag keeps a typed one; nil when that leaves nothing, or
/// when it's longer than `longestSuggestedTag`, a word for nothing ("none"), or has a control or
/// format character in it, which could hide some of it or turn it round on screen.
func suggestableTag(_ said: String) -> String? {
    guard let tag = normalisedTag(said), tag.count <= longestSuggestedTag, !wordsForNothing.contains(tag.lowercased()),
          !tag.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
    return tag
}

/**
 * The tags to suggest from the model's JSON, or nil when the reply isn't that JSON at all. What the
 * model sends is text from a stranger: each tag goes through what a typed one does (normalisedTag,
 * and once whatever its capitals and accents, spelt as a tag in use is) and suggestableTag; none the
 * meeting has (`had`) is kept; and only the first `maxSuggestedTags` of what's left.
 */
func suggestedTags(_ reply: String, known: [String], leaving had: [String]) -> [String]? {
    struct Reply: Decodable { var tags: [String] }
    guard let said = (try? parseJsonObject(Reply.self, reply))?.tags else { return nil }
    let tags = said.compactMap(suggestableTag).reduce(into: [String]()) { $0 = addingTag($1, to: $0, spelledAs: known) }
    return Array(tags.filter { tag in !had.contains { sameTag($0, tag) } }.prefix(maxSuggestedTags))
}

/// Asks the model for tags for the transcript that `messages` end with. A request that fails, or a
/// reply that isn't the JSON asked for, is nil, no answer: the summary this is asked alongside is
/// never held up or lost for them.
func askForTags(_ model: LocalChat, _ messages: [ChatMessage], think: Bool, room: Int, known: [String], leaving had: [String]) async -> [String]? {
    do {
        return suggestedTags(try await model.complete(messages, schema: tagsSchema, think: think, maxTokens: room), known: known, leaving: had)
    } catch {
        logFailure(.calls, "Asking for a meeting's tags", error)
        return nil
    }
}

/// Keeps a summary's suggested tags in the meeting, in place of those still waiting (none, if it
/// suggested none). nil, when tags weren't asked for or the reply couldn't be read, leaves those
/// waiting as they are. The summary is written by now, and a meeting.json that can't be changed only
/// means the suggestions aren't changed.
func writeSuggestedTags(_ tags: [String]?, meetings: Meetings, meeting rel: String) {
    guard let tags else { return }
    orLog(.calls, "Keeping a meeting's suggested tags") { try meetings.suggestTags(rel, tags) }
}

extension Meetings {
    /// Keeps tags suggested for a meeting in its meeting.json, in place of any suggested before that
    /// are still there, so they don't pile up with each summary: none it's tagged with by now, whose
    /// tags are left as they are.
    func suggestTags(_ rel: String, _ suggested: [String]) throws {
        _ = try changeTagLists(rel) { _, kept in kept = keptTags(suggested) }
    }

    /// Clicking a suggestion: tags the meeting with it, as addTag tags it with a typed one (`known`
    /// being the tags in use, for its capitals), and takes it out of the suggestions, in one change.
    /// Returns the meeting's tags and suggestions afterwards.
    @discardableResult
    public func addSuggestedTag(_ rel: String, _ tag: String, spelledAs known: [String] = []) throws -> (tags: [String], suggested: [String]) {
        try changeTagLists(rel) { tags, suggested in
            tags = addingTag(tag, to: tags, spelledAs: known)
            suggested.removeAll { sameTag($0, tag) }
        }
    }

    /// Takes a suggestion away without tagging the meeting. It isn't remembered: a summary written
    /// again may suggest it again. Returns the meeting's tags and suggestions afterwards.
    @discardableResult
    public func dismissSuggestedTag(_ rel: String, _ tag: String) throws -> (tags: [String], suggested: [String]) {
        try changeTagLists(rel) { _, suggested in suggested.removeAll { sameTag($0, tag) } }
    }

    /**
     * Writes back what `change` makes of a meeting's tags and its suggested tags, each read afresh from
     * its meeting.json as they're kept (keptTags), under the locks every change to the file takes
     * (changeMeetingJSON): a suggestion stored as the MCP server or another window changes the meeting
     * isn't lost, and neither is their change. A suggestion the meeting is tagged with is left out.
     * Each list is written only when it changed, and an empty one as no key; one of another type,
     * from a hand edit, isn't written over.
     */
    private func changeTagLists(_ rel: String, _ change: (inout [String], inout [String]) -> Void) throws -> (tags: [String], suggested: [String]) {
        try changeMeetingJSON(rel) { meta in
            func kept(_ key: String) throws -> [String] {
                let stored = meta[key] is NSNull ? nil : meta[key]
                guard stored == nil || stored is [String] else { throw OatcakeError("This meeting's tags in meeting.json can't be read") }
                return keptTags(stored as? [String])
            }
            let before = (tags: try kept("tags"), suggested: try kept("suggestedTags"))
            var (tags, suggested) = before
            change(&tags, &suggested)
            suggested.removeAll { tag in tags.contains { sameTag($0, tag) } }
            for (key, now, was) in [("tags", tags, before.tags), ("suggestedTags", suggested, before.suggested)] where now != was {
                if now.isEmpty { meta.removeValue(forKey: key) } else { meta[key] = now }
            }
            return (tags, suggested)
        }
    }
}
