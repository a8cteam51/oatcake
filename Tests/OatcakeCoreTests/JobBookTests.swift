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
        book.held = [UUID(): meeting]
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

    /**
     * A folder renamed in Finder while a summary is being written for a meeting in it, and while a
     * call waits in Who's who to be saved into it. Followed as the app follows what macOS tells
     * (renamesToFollow, then what a rename in Oatcake does: the book's `moved`, and the calls'
     * Recordings.folderMoved), the summary is written where the meeting is now and the call is saved
     * there. Not followed, as before, the summary can't be written, and the call makes the old folder again.
     */
    @Test func whatsKeptFollowsAFolderRenamedInFinder() throws {
        let meetings = TestMeetings()
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-data-\(UUID().uuidString)")
        defer {
            meetings.remove()
            try? FileManager.default.removeItem(at: data)
        }
        let recordings = data.appendingPathComponent("recordings"), id = "2026-11-10T14-00-00-000Z"
        try meetings.write(meeting, .transcript, "**[00:01] John Doe:** Morning all.\n")
        let call = recordings.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: call, withIntermediateDirectories: true)
        try writeAtomic(call.appendingPathComponent("call.json"), try encodeJSON(CallInfo(title: "Planning", folder: "Team", startedAt: "2026-11-10T14:00:00Z")))
        let analysis = Analysis(title: "Planning", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:25:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 3, text: "Morning all.")], speakers: [],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try writeAtomic(call.appendingPathComponent("analysis.json"), try encodeJSON(analysis))
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = meetings.root.path
        let book = JobBook(), job = UUID()
        book.summaryJobs[job] = meeting
        book.summarising = [meeting]
        book.reviewDrafts[id] = ReviewDraft(title: "Planning", folder: "Team", voices: [:])
        let shown = Meetings(root: meetings.root).tree()
        let fm = FileManager.default
        try fm.moveItem(at: meetings.root.appendingPathComponent("Team"), to: meetings.root.appendingPathComponent("Clients"))
        let draft = SummaryDraft(summary: "## Budget\nAgreed.\n", todo: "")
        #expect(throws: OatcakeError.self) { try writeSummary(draft, config: config, meeting: book.meetingNow(job, else: meeting)) }
        #expect(!fm.fileExists(atPath: meetings.root.appendingPathComponent("Team").path))

        // What macOS tells of it (FolderWatcherTests.aFolderRenamedWithinIsToldWithWhereItWent).
        let told = [Renamed(from: "Team", to: "Clients")]
        for rename in renamesToFollow(told, to: Meetings(root: meetings.root).tree(), from: shown) {
            book.moved { remapped($0, from: rename.from, to: rename.to) }
            Recordings.folderMoved(from: rename.from, to: rename.to, recordings: recordings)
        }
        let now = "Clients/2026-11-05 1400 Weekly sync"
        #expect(book.summarising == [now])
        try writeSummary(draft, config: config, meeting: book.meetingNow(job, else: meeting))
        #expect(try Meetings(root: meetings.root).read(now).summary == "## Budget\nAgreed.\n")
        // Saved from Who's who (its screen's folder), or by itself (call.json's): into the folder where it is now.
        let rec = try #require(Recordings.get(id, recordings: recordings))
        #expect(rec.folder == "Clients" && book.reviewDrafts[id]?.folder == "Clients")
        let saved = try saveMeeting(config, rec, decisions: [:], folder: book.reviewDrafts[id]?.folder ?? "", data: data)
        #expect(saved.hasPrefix("Clients/"))
        #expect(!fm.fileExists(atPath: meetings.root.appendingPathComponent("Team").path))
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

    /// A summary of the whole meeting is of the parts whose own summaries aren't still to come: those
    /// waiting at its end are left to theirs, or they'd be summarised twice. One waiting before a part
    /// that isn't is still taken in, or the part after it would be left out of every summary.
    @Test func aWholeSummaryLeavesOutThePartsWaiting() {
        let parts = ["rec-1", "rec-2", "rec-3"], other = "Team/2026-11-06 0900 Planning"
        let book = JobBook()
        #expect(book.partsToSummarise(of: parts, at: meeting, only: nil) == 3)
        // The first summary failed, or Regenerate Summary was chosen, while the later parts wait.
        book.carriedOnWaiting = [(meeting, .init(part: "rec-3")), (other, .init(part: "rec-1"))]
        #expect(book.partsToSummarise(of: parts, at: meeting, only: nil) == 2)
        #expect(book.partsToSummarise(of: parts, at: meeting, only: .summary) == 2)
        #expect(book.partsToSummarise(of: parts, at: meeting, only: .todos) == 2)
        book.carriedOnWaiting = [(meeting, .init(part: "rec-2")), (meeting, .init(part: "rec-3"))]
        #expect(book.partsToSummarise(of: parts, at: meeting, only: nil) == 1)
        book.carriedOnWaiting = [(meeting, .init(part: "rec-2"))]
        #expect(book.partsToSummarise(of: parts, at: meeting, only: nil) == 3)
        // One waiting only for its summary to be written again: its to-dos have nobody else to list them.
        book.carriedOnWaiting = [(meeting, .init(part: "rec-3", only: .summary))]
        #expect(book.partsToSummarise(of: parts, at: meeting, only: .summary) == 2)
        #expect(book.partsToSummarise(of: parts, at: meeting, only: .todos) == 3)
        // Never none: a meeting whose recordings aren't known is one part.
        #expect(book.partsToSummarise(of: [], at: meeting, only: nil) == 1)
        #expect(book.partsToSummarise(of: ["rec-3"], at: meeting, only: .summary) == 1)
    }

    /// Who's who offers the people on the invite until a voice that will be saved under their name has
    /// it: a name left on a voice since merged, marked as several people or left out holds nobody back.
    @Test func invitedUntilNamed() {
        let invited = ["Jane Doe", "John Smith", "Joe Bloggs", "Richard Roe"]
        func offered(_ voices: [String: ReviewDraft.Voice]) -> [String] {
            ReviewDraft(title: "Planning", folder: "", voices: voices).unnamed(of: invited)
        }
        #expect(offered(["1": .init(name: " jane doe "), "2": .init(name: "")]) == ["John Smith", "Joe Bloggs", "Richard Roe"])
        #expect(offered(["1": .init(name: "Jane Doe", leftOut: true)]) == invited)
        #expect(offered(["1": .init(name: "Jane Doe", mixed: true)]) == invited)
        // Merged into a voice with no name yet, and into yours.
        #expect(offered(["1": .init(name: "Jane Doe", into: "2"), "2": .init(name: ""), "3": .init(name: "John Smith", into: me)]) == invited)
        // The voice it was merged into has the name.
        #expect(offered(["1": .init(name: "Jane Doe", into: "2"), "2": .init(name: "Jane Doe")]) == ["John Smith", "Joe Bloggs", "Richard Roe"])
    }
}
