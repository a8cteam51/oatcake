// Categories: what a meeting is about, for the calls about one subject to draw on each other. A
// call's brief also reads the latest other meeting in its category (callBrief), and Ask can look
// through a category's meetings (AskScope.category). A meeting has one or none, and only you give it
// one: the model is never asked for it. It's kept in meeting.json (MeetingMeta.category) and listed
// from the meetings, as tags are (Tags.swift), which it's kept and compared like. Search finds a
// category's meetings with `category:` (SearchQuery).

import Foundation

/**
 * A category as it's kept: as a tag is (normalisedTag), and two are the same one when two tags would
 * be (sameTag). nil for none, or when nothing's left of it. `known`: the categories in use in other
 * meetings (categoriesInUse), whose spelling one typed in other capitals takes, so one category isn't
 * two spellings.
 */
public func keptCategory(_ category: String?, spelledAs known: [String] = []) -> String? {
    guard let category = category.flatMap(normalisedTag) else { return nil }
    return known.first { sameTag($0, category) } ?? category
}

/// Every category the meetings in `tree` have, once each whatever its capitals and accents, A to Z,
/// each spelt as tagsInUse would spell it: what a category being typed is completed from (tagSuggestions).
/// `besides`: the meeting at this path isn't counted, for the spelling its own category is held to when
/// it's typed again: its other meetings', not the one it has now.
public func categoriesInUse(_ tree: TreeNode, besides path: String? = nil) -> [String] {
    tagCounts(tree) { $0.path == path ? [] : $0.category.map { [$0] } ?? [] }.map(\.tag).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

/// What search is given to find a category's meetings: `category:acme`, or `category:"acme renewal"`
/// for one with a space in it.
public func categorySearch(_ category: String) -> String {
    category.contains(where: \.isWhitespace) ? "category:\"\(category)\"" : "category:\(category)"
}

/**
 * The category a call starts with: the one the latest saved meeting of its series has (latestMeeting),
 * so the calls of a series stay in the category one of them was given. nil is none, as it is for a
 * call with no series (a one-off event, or no event at all), which has only the category you give it.
 * Asked wherever a calendar call's recording starts, as suggestedSummaryTemplate is.
 */
public func suggestedCategory(for title: String, series: String?, in tree: TreeNode?) -> String? {
    guard let series, let tree else { return nil }
    return latestMeeting(titled: title, series: series, in: tree)?.category
}

/**
 * The other meetings in a call's category, newest first (their paths): those in `category` that
 * aren't among the call's own `earlier` ones (earlierMeetings), which its brief reads already. None
 * for a call with no category.
 */
public func categoryMeetings(in tree: TreeNode, category: String?, besides earlier: [String]) -> [String] {
    guard let category = keptCategory(category) else { return [] }
    let own = Set(earlier)
    return tree.allMeetings.filter { meeting in !own.contains(meeting.path) && meeting.category.map { sameTag($0, category) } == true }
        .sorted(by: newestFirst).map(\.path)
}

/**
 * What giving every meeting in `folder`, and in the folders inside it, the category `category` would
 * change (nil takes theirs away): the meetings it isn't theirs already (their paths), and how many of
 * those have another category now, which goes. For the question asked before it's done
 * (Meetings.setCategory(of:)).
 */
public func categoryChange(in folder: TreeNode, to category: String?) -> (meetings: [String], replacing: Int) {
    let category = keptCategory(category)
    let changed = folder.allMeetings.filter { meeting in
        guard let category else { return meeting.category != nil }
        return meeting.category.map { sameTag($0, category) } != true
    }
    return (changed.map(\.path), changed.filter { $0.category != nil }.count)
}

extension Meetings {
    /**
     * Gives a meeting the category `typed`, as keptCategory keeps it (`known` being the categories in
     * use, for its spelling), in place of any it has, or takes its category away (nil, or nothing left
     * of what's typed). Written to its meeting.json as it is now, with the file's other keys kept and
     * under the locks every change to it takes (changeMeetingJSON), as a tag is. Returns its category
     * afterwards.
     */
    @discardableResult
    public func setCategory(_ rel: String, _ typed: String?, spelledAs known: [String] = []) throws -> String? {
        try changeMeetingJSON(rel) { meta in
            // A category of another type, from a hand edit, isn't written over: it'd be lost.
            guard meta["category"] == nil || meta["category"] is NSNull || meta["category"] is String else {
                throw OatcakeError("This meeting's category in meeting.json can't be read")
            }
            let category = keptCategory(typed, spelledAs: known)
            if let category { meta["category"] = category } else { meta.removeValue(forKey: "category") }
            return category
        }
    }

    /**
     * Gives each of the meetings at `paths` the category `category`, or takes theirs away (nil): a
     * folder's Apply Category to All Meetings (categoryChange). Each is its own change to its
     * meeting.json (setCategory), written whole or not at all. One whose meeting.json can't be read or
     * written is left as it is, and the rest still change. Returns the paths of those left.
     */
    public func setCategory(of paths: [String], to category: String?, spelledAs known: [String] = []) -> [String] {
        paths.filter { path in
            do {
                try setCategory(path, category, spelledAs: known)
                return false
            } catch {
                return true
            }
        }
    }
}
