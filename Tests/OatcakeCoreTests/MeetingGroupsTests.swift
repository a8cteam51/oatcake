import Foundation
@testable import OatcakeCore
import Testing

@Suite struct MeetingGroupsTests {
    /// A meeting on a day of November 2026, so the newest is the one with the highest day.
    private func meeting(_ path: String, day: Int, tags: [String] = [], category: String? = nil) -> TreeNode {
        var node = TreeNode(name: (path as NSString).lastPathComponent, path: path, kind: .meeting, tags: tags, category: category)
        node.startedAt = gregorian.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 10))
        return node
    }

    /// Meetings in two folders, one inside the other, and at the top level: a tag in two spellings,
    /// one with an accent, a category with a space, and a tag and a category with one name.
    private var tree: TreeNode {
        TreeNode(name: "Meetings", path: "", kind: .folder, children: [
            TreeNode(name: "Clients", path: "Clients", kind: .folder, children: [
                TreeNode(name: "Acme", path: "Clients/Acme", kind: .folder, children: [
                    meeting("Clients/Acme/a", day: 3, tags: ["Renewal", "Café"], category: "Acme renewal"),
                    meeting("Clients/Acme/b", day: 9, tags: ["renewal"], category: "acme RENEWAL"),
                ]),
                meeting("Clients/c", day: 5, tags: ["Renewal", "planning"], category: "Hiring"),
            ]),
            meeting("d", day: 7, tags: ["cafe", "plan"], category: "Renewal"),
            meeting("e", day: 1),
        ])
    }

    /// A tag's meetings come from every folder, newest first, whatever its capitals and accents, and
    /// only for the whole tag; a category's the same. A tag and a category with one name stay apart.
    @Test func meetingsInAGroupFromEveryFolder() {
        #expect(groupMeetings(.tag("renewal"), in: tree).map(\.path) == ["Clients/Acme/b", "Clients/c", "Clients/Acme/a"])
        #expect(groupMeetings(.tag("CAFE"), in: tree).map(\.path) == ["d", "Clients/Acme/a"])
        // "plan" isn't "planning".
        #expect(groupMeetings(.tag("plan"), in: tree).map(\.path) == ["d"])
        #expect(groupMeetings(.category("Acme renewal"), in: tree).map(\.path) == ["Clients/Acme/b", "Clients/Acme/a"])
        #expect(groupMeetings(.category("hiring"), in: tree).map(\.path) == ["Clients/c"])
        #expect(groupMeetings(.category("Renewal"), in: tree).map(\.path) == ["d"])
        #expect(groupMeetings(.tag("nothing"), in: tree).isEmpty && groupMeetings(.category("nothing"), in: tree).isEmpty)
        // Two at the same time are in the meeting list's order (newestFirst), as a folder's are.
        let twins = TreeNode(name: "Meetings", path: "", kind: .folder, children: [
            meeting("a", day: 2, tags: ["x"]), meeting("b", day: 2, tags: ["x"]),
        ])
        #expect(groupMeetings(.tag("x"), in: twins).map(\.path) == ["b", "a"])
    }

    /// A row in the sidebar and a search for the same name find the same meetings: what a tag's or a
    /// category's chip searches for (tagSearch, categorySearch) admits exactly the group's meetings.
    @Test func aGroupIsWhatItsSearchFinds() {
        for row in tagGroups(tree) + categoryGroups(tree) {
            let search = switch row.group {
            case .tag(let tag): SearchQuery(tagSearch(tag))
            case .category(let category): SearchQuery(categorySearch(category))
            }
            let found = tree.allMeetings.filter(search.admits).map(\.path)
            #expect(Set(groupMeetings(row.group, in: tree).map(\.path)) == Set(found), "\(row.group)")
            #expect(row.meetings == found.count, "\(row.group)")
        }
    }

    /// The sidebar's rows: the tags and the categories in use, in the order and the spelling
    /// tagsInUse and categoriesInUse give them, each with how many meetings.
    @Test func groupsInUseWithTheirCounts() {
        let tags = tagGroups(tree)
        #expect(tags.map(\.group) == tagsInUse(tree).map(MeetingGroup.tag))
        // Each spelt as most of its meetings spell it, and counted whatever their spelling.
        #expect(tags == [GroupCount(group: .tag("Café"), meetings: 2), GroupCount(group: .tag("plan"), meetings: 1),
                         GroupCount(group: .tag("planning"), meetings: 1), GroupCount(group: .tag("Renewal"), meetings: 3)])
        let categories = categoryGroups(tree)
        #expect(categories.map(\.group) == categoriesInUse(tree).map(MeetingGroup.category))
        #expect(categories.map(\.meetings) == [2, 1, 1])
        #expect(tagGroups(TreeNode(name: "Meetings", path: "", kind: .folder)).isEmpty)
        #expect(categoryGroups(TreeNode(name: "Meetings", path: "", kind: .folder)).isEmpty)
    }

    /// A group that's kept is found again among those in use in the spelling it's listed in now, and
    /// isn't once no meeting has it. A tag is never found among categories, or the other way round.
    @Test func aKeptGroupIsLookedUpAgain() {
        let tags = tagGroups(tree), categories = categoryGroups(tree)
        #expect(groupInUse(.tag("renewal"), among: tags) == .tag("Renewal"))
        #expect(groupInUse(.tag("CAFE"), among: tags) == .tag("Café"))
        #expect(groupInUse(.tag("launch"), among: tags) == nil)
        #expect(groupInUse(.category("HIRING"), among: categories) == .category("Hiring"))
        #expect(groupInUse(.category("renewal"), among: tags) == nil && groupInUse(.tag("Hiring"), among: categories) == nil)
        #expect(groupInUse(.tag("renewal"), among: []) == nil)
        #expect(MeetingGroup.tag("Café").isSame(as: .tag("cafe")) && !MeetingGroup.tag("Renewal").isSame(as: .category("Renewal")))
        #expect(MeetingGroup.tag("Café").name == "Café" && MeetingGroup.category("Acme renewal").name == "Acme renewal")
    }

    /// From the Meetings folder as it's read: a hand-edited meeting.json's tags and category are kept
    /// as the app keeps them, so its meeting is in the group a row names.
    @Test func groupsFromMeetingsOnDisk() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        try folder.write("Clients/Acme/2026-11-03 1000 Renewal", .summary, "x", meta: ##"{"title":"Renewal","tags":["#Q3  Review","café"],"category":" Acme   renewal "}"##)
        try folder.write("2026-11-05 1000 Planning", .summary, "x", meta: #"{"title":"Planning","tags":["q3 review","Cafe"],"category":"acme renewal"}"#)
        try folder.write("2026-11-07 1000 Other", .summary, "x", meta: #"{"title":"Other"}"#)
        let tree = Meetings(root: folder.root).tree()
        #expect(tagGroups(tree).map(\.meetings) == [2, 2] && categoryGroups(tree).map(\.meetings) == [2])
        let review = try #require(groupInUse(.tag("Q3 REVIEW"), among: tagGroups(tree)))
        #expect(groupMeetings(review, in: tree).map(\.path) == ["2026-11-05 1000 Planning", "Clients/Acme/2026-11-03 1000 Renewal"])
        let acme = try #require(groupInUse(.category("ACME RENEWAL"), among: categoryGroups(tree)))
        #expect(groupMeetings(acme, in: tree).map(\.path) == ["2026-11-05 1000 Planning", "Clients/Acme/2026-11-03 1000 Renewal"])
    }
}
