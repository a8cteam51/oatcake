import Foundation
@testable import OatcakeCore
import Testing

@MainActor @Suite struct JobBookTests {
    private let meeting = "Team/2026-11-05 1400 Weekly sync"

    /// Something in everything the book keeps, all of it about one meeting in the Team folder, or (a
    /// call waiting in Who's who) to be saved into that folder.
    private func filled() -> (book: JobBook, summary: UUID, draft: UUID) {
        let book = JobBook()
        let (summary, draft) = (UUID(), UUID())
        book.summarising = [meeting]
        book.summaryErrors = [meeting: "The model stopped before it finished."]
        book.regenerating = [meeting: .summary]
        book.regeneratingWith = [meeting: .picked("Board meeting")]
        book.changing = [meeting: "Make it shorter"]
        book.carryingOn = [meeting: JobBook.CarriedOnJob(part: "rec-2")]
        book.carriedOnWaiting = [(meeting, JobBook.CarriedOnJob(part: "rec-3", only: .summary))]
        book.summaryJobs = [summary: meeting]
        book.todoProblems = [meeting: "The model’s reply had no to-dos in it."]
        book.drafting = [meeting]
        book.draftErrors = [meeting: "The model stopped before it finished."]
        book.draftRequests = [meeting: "For the client"]
        book.draftJobs = [draft: meeting]
        book.reviewDrafts = ["rec-4": ReviewDraft(title: "Planning", folder: "Team", voices: ["Voice 1": .init(name: "Jane Doe")])]
        return (book, summary, draft)
    }

    /// Everything the book keeps, by name, found by reflection rather than listed here: one added to
    /// the book later is in it too.
    private func kept(_ book: JobBook) -> [(name: String, value: Any)] {
        Mirror(reflecting: book).children.compactMap { child in
            // The observation registrar, which @Observable adds.
            guard let label = child.label, !label.hasPrefix("_$") else { return nil }
            // @Observable keeps each property as `_name`.
            return (label.hasPrefix("_") ? String(label.dropFirst()) : label, child.value)
        }
    }

    /// Every string in a value, wherever it is: a set's, a dictionary's keys and values, a tuple's, a
    /// struct's fields, an enum's payload.
    private func strings(in value: Any) -> [String] {
        if let string = value as? String { return [string] }
        return Mirror(reflecting: value).children.flatMap { strings(in: $0.value) }
    }

    /// Moves `from` to `to`, and checks that each path the book keeps, anywhere, has followed, and
    /// that nothing else has changed or gone.
    private func checkMove(_ book: JobBook, from: String, to: String) {
        let before = kept(book).map { (name: $0.name, strings: strings(in: $0.value)) }
        book.moved { remapped($0, from: from, to: to) }
        let after = Dictionary(uniqueKeysWithValues: kept(book).map { ($0.name, strings(in: $0.value)) })
        for (name, strings) in before {
            #expect(after[name]?.sorted() == strings.map { remapped($0, from: from, to: to) }.sorted(),
                    "\(name) wasn’t taken along when \(from) moved to \(to)")
        }
    }

    /// A folder renamed or moved takes along everything kept for the meetings in it, and a call
    /// waiting to be saved into it is saved where it is now.
    @Test func everythingKeptFollowsAFolderThatMoves() {
        let (book, _, _) = filled()
        // Reflection sees what the book keeps, under these names: if it saw nothing, every check here
        // would pass with nothing to check.
        #expect(Set(kept(book).map(\.name)).isSuperset(of: ["summarising", "carriedOnWaiting", "reviewDrafts"]))
        // Only what's filled is checked: something kept that `filled` leaves out, or puts somewhere
        // the move doesn't reach, would pass whether `moved` takes it along or not.
        for (name, value) in kept(book) {
            #expect(strings(in: value).contains { remapped($0, from: "Team", to: "Clients/Team") != $0 },
                    "JobBookTests.filled puts nothing in the Team folder into \(name), so this can’t tell whether it moves")
        }
        // A folder whose name only starts the same stays where it is.
        book.summarising.insert("Team 51/2026-11-06 0900 Planning")
        checkMove(book, from: "Team", to: "Clients/Team")
        #expect(book.summarising == ["Clients/Team/2026-11-05 1400 Weekly sync", "Team 51/2026-11-06 0900 Planning"])
        #expect(book.reviewDrafts["rec-4"]?.folder == "Clients/Team")
    }

    /// A meeting renamed takes along what's kept for it, and nothing else moves.
    @Test func everythingKeptFollowsAMeetingThatsRenamed() {
        let (book, _, _) = filled()
        checkMove(book, from: meeting, to: "Team/2026-11-05 1400 Budget review")
        #expect(book.summaryErrors["Team/2026-11-05 1400 Budget review"] == "The model stopped before it finished.")
        #expect(book.reviewDrafts["rec-4"]?.folder == "Team")
    }

    /// A summary or draft being written finds its meeting where it is now, and where it began once it's over.
    @Test func aJobFindsItsMeetingWhereverItHasGone() {
        let (book, summary, draft) = filled()
        book.moved { remapped($0, from: "Team", to: "Clients/Team") }
        #expect(book.meetingNow(summary, else: meeting) == "Clients/Team/2026-11-05 1400 Weekly sync")
        #expect(book.meetingNow(draft, else: meeting) == "Clients/Team/2026-11-05 1400 Weekly sync")
        book.summaryJobs.removeValue(forKey: summary)
        #expect(book.meetingNow(summary, else: meeting) == meeting)
        #expect(book.meetingNow(UUID(), else: meeting) == meeting)
    }
}
