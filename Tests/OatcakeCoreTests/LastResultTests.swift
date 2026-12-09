import Foundation
@testable import OatcakeCore
import Testing

/// What a view keeps of what it last worked out (LastResult): the meeting list's order, kept while
/// arrow keys move through the list, and worked out again as soon as the meetings change.
@Suite struct LastResultTests {
    /// A made-up library: `folders` folders of `each` meetings, every third without a start time
    /// (an import whose date is in its folder's name), with some at the same minute.
    func library(folders: Int = 40, each: Int = 50) -> TreeNode {
        let start = gregorian.date(from: DateComponents(year: 2024, month: 1, day: 1, hour: 9))!
        var root = TreeNode(name: "Meetings", path: "", kind: .folder)
        for f in 0..<folders {
            var folder = TreeNode(name: "Project \(f)", path: "Project \(f)", kind: .folder)
            for m in 0..<each {
                let date = gregorian.date(byAdding: .hour, value: (m * folders + f) * 7 % 9_000, to: start)!
                let c = gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let name = String(format: "%04d-%02d-%02d %02d%02d Weekly sync %d", c.year!, c.month!, c.day!, c.hour!, c.minute!, m % 5)
                var meeting = TreeNode(name: name, path: "\(folder.path)/\(name)", kind: .meeting)
                meeting.title = "Weekly sync with John Doe"
                if m % 3 != 0 { meeting.startedAt = date }
                folder.children.append(meeting)
            }
            root.children.append(folder)
        }
        return root
    }

    /// The order the meeting list shows every meeting in.
    func listed(_ folder: TreeNode?) -> [TreeNode] {
        guard let folder else { return [] }
        return (folder.path.isEmpty ? folder.allMeetings : folder.meetings).sorted(by: newestFirst)
    }

    @Test func givesWhatTheWorkGivesAndWorksItOutOnlyWhenWhatItsFromChanges() {
        let kept = LastResult<TreeNode?, [TreeNode]>()
        var worked = 0
        func rows(_ folder: TreeNode?) -> [TreeNode] {
            kept(folder) { worked += 1; return listed($0) }
        }
        var tree = library()
        #expect(tree.allMeetings.count == 2_000)
        #expect(rows(tree) == listed(tree))
        // The body drawn again for an arrow key: the same tree, not sorted again.
        #expect(rows(tree) == listed(tree))
        #expect(worked == 1)

        // A meeting's time changes (its meeting.json was edited): sorted again, to the new order.
        tree.children[3].children[7].startedAt = gregorian.date(from: DateComponents(year: 2030, month: 1, day: 1))
        #expect(rows(tree) == listed(tree))
        #expect(rows(tree).first?.path == tree.children[3].children[7].path)
        #expect(worked == 2)

        // Renamed, which can change its place among meetings at the same time.
        tree.children[3].children[7].name = "0000 renamed"
        #expect(rows(tree) == listed(tree))
        #expect(worked == 3)

        // Another folder, then nothing (the Meetings folder not read yet), then the first again.
        let folder = tree.find("Project 5")
        #expect(rows(folder) == listed(folder))
        #expect(rows(nil).isEmpty)
        #expect(rows(tree) == listed(tree))
        #expect(worked == 6)

        // The same meetings read again into a tree of their own: equal, so not sorted again.
        var reread = library()
        reread.children[3].children[7].startedAt = tree.children[3].children[7].startedAt
        reread.children[3].children[7].name = "0000 renamed"
        #expect(rows(reread) == listed(tree))
        #expect(worked == 6)
    }
}
