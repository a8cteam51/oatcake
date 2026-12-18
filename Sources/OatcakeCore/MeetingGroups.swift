// The meetings with one tag, or in one category, whatever folders they're in: what the sidebar lists
// under Categories and Tags, and what the meeting list shows for a row chosen there. Which meetings
// have a tag or are in a category is said once, here, for those rows and for `tag:` and `category:`
// in search (SearchQuery.admits), so a row and a search for the same name never differ.

import Foundation

/// A tag or a category whose meetings are listed together: a row under Tags or Categories in the sidebar.
public enum MeetingGroup: Hashable, Sendable {
    case tag(String)
    case category(String)

    /// The tag or the category itself, as it's written.
    public var name: String {
        switch self {
        case .tag(let name), .category(let name): name
        }
    }

    /// Whether this is the group `other` is: both tags or both categories, and the same one whatever
    /// its capitals and accents (sameTag). A tag and a category with one name are two groups.
    public func isSame(as other: MeetingGroup) -> Bool {
        switch (self, other) {
        case (.tag(let a), .tag(let b)), (.category(let a), .category(let b)): sameTag(a, b)
        default: false
        }
    }
}

/// A group in use, with how many meetings are in it.
public struct GroupCount: Equatable, Sendable {
    public var group: MeetingGroup
    public var meetings: Int
}

extension TreeNode {
    /// Whether the meeting has `tag`: the whole tag ("plan" isn't "planning"), whatever its capitals
    /// and accents.
    public func hasTag(_ tag: String) -> Bool { tags.contains { sameTag($0, tag) } }

    /// Whether the meeting's category is `category`: the whole of it, whatever its capitals and accents.
    public func isInCategory(_ category: String) -> Bool { self.category.map { sameTag($0, category) } == true }

    public func isIn(_ group: MeetingGroup) -> Bool {
        switch group {
        case .tag(let tag): hasTag(tag)
        case .category(let category): isInCategory(category)
        }
    }
}

/// The meetings in `tree` that are in `group`, from every folder, newest first: what the meeting list
/// shows for it.
public func groupMeetings(_ group: MeetingGroup, in tree: TreeNode) -> [TreeNode] {
    tree.allMeetings.filter { $0.isIn(group) }.sorted(by: newestFirst)
}

/// The tags in use as tagsInUse lists and spells them, each with how many meetings have it.
public func tagGroups(_ tree: TreeNode) -> [GroupCount] {
    aToZ(tagCounts(tree)).map { GroupCount(group: .tag($0.tag), meetings: $0.meetings) }
}

/// The categories in use as categoriesInUse lists and spells them, each with how many meetings are in it.
public func categoryGroups(_ tree: TreeNode) -> [GroupCount] {
    aToZ(tagCounts(tree) { $0.category.map { [$0] } ?? [] }).map { GroupCount(group: .category($0.tag), meetings: $0.meetings) }
}

/// `group` as it's spelt among `groups` (those in use), or nil when it isn't one of them: no meeting
/// has it any more. A group that's kept (the one the meeting list shows) is looked up again when the
/// meetings change, as a tag spelt two ways is listed in the spelling most of its meetings have.
public func groupInUse(_ group: MeetingGroup, among groups: [GroupCount]) -> MeetingGroup? {
    groups.first { $0.group.isSame(as: group) }?.group
}
