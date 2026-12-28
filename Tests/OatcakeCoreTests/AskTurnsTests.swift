import Foundation
@testable import OatcakeCore
import Testing

@Suite struct AskTurnsTests {
    private let sync = "Team/2026-11-05 1400 Weekly sync", review = "Design (Q4)/2026-11-06 1000 Review"

    private func turn(_ question: String, _ about: AskSubject? = nil, answer: String? = nil, error: String? = nil) -> AskTurn {
        var turn = AskTurn(question: question, about: about ?? .meetings(beside: sync, scope: .folder("Team")))
        turn.answer = answer
        turn.error = error
        return turn
    }

    /// A rename or move of a meeting, or of a folder over it: the links go to where it is now, at the
    /// time they had, and nothing else in the answer changes.
    @Test func linksFollowAMove() {
        let answer = citationLinks("Booked [M1 12:34], as in [M2] and [M2 1:02:03]. See [the site](https://example.com/Team/x).", sources: [sync, review])
        func moved(_ from: String, _ to: String) -> String { movedLinks(answer, { remapped($0, from: from, to: to) }) }
        /// Where each link goes, as the app reads it.
        func places(_ answer: String) -> [String] {
            answer.matches(of: /\]\(([^)]+)\)/).compactMap { URL(string: String($0.1)) }.compactMap { url in
                meetingPath(from: url).map { "\($0) \(meetingStamp(from: url) ?? "-")" }
            }
        }
        #expect(places(answer) == ["\(sync) 12:34", "\(review) -", "\(review) 1:02:03"])
        // Renamed, to a name with what a link has to encode.
        let renamed = "Team/2026-11-05 1400 Weekly (50%) #1"
        #expect(places(moved(sync, renamed)) == ["\(renamed) 12:34", "\(review) -", "\(review) 1:02:03"])
        #expect(places(moved(review, "Team/2026-11-06 1000 Review")) == ["\(sync) 12:34", "Team/2026-11-06 1000 Review -", "Team/2026-11-06 1000 Review 1:02:03"])
        // The folder over it renamed, and one over that moved.
        #expect(places(moved("Design (Q4)", "Clients/Design")) == ["\(sync) 12:34", "Clients/Design/2026-11-06 1000 Review -", "Clients/Design/2026-11-06 1000 Review 1:02:03"])
        #expect(moved(sync, renamed).hasPrefix("Booked [12:34](") && moved(sync, renamed).hasSuffix("[the site](https://example.com/Team/x)."))
        // A folder whose name only starts the same, and a call that isn't a meeting yet.
        #expect(moved("Tea", "Coffee") == answer)
        let onCall = "At [02:05](\(callPath("2026-12-03T14-00-00-000Z"))#02:05)."
        #expect(movedLinks(onCall) { remapped($0, from: "Team", to: "Clients/Team") } == onCall)
    }

    /// The whole conversation follows: the answers given, the one still being written, and what a
    /// question that failed was asked about.
    @Test func conversationFollowsAMove() {
        let link = { (path: String) in "[12:34](\(meetingHref(path))#12:34)" }
        var turns = [turn("Who?", answer: link(sync)), turn("When?", error: "It failed."), turn("Why?")]
        turns.moved { remapped($0, from: "Team", to: "Clients/Team") }
        turns.moved { remapped($0, from: "Clients/Team/2026-11-05 1400 Weekly sync", to: "Clients/Team/2026-11-05 1400 Sync") }
        let now = "Clients/Team/2026-11-05 1400 Sync"
        #expect(turns[0].answer == link(now))
        #expect(turns[1].about == .meetings(beside: now, scope: .folder("Clients/Team")))
        // Its meetings were read where they were when it was asked.
        #expect(turns[2].answerNow(link(sync)) == link(now))
        // Asked again, it's read where it is now, and only what moves after that counts: here the old
        // place has gone to another meeting.
        turns[2].error = "It failed."
        let again = turns.askAgain(turns[2].id)
        #expect(again?.about == .meetings(beside: now, scope: .folder("Clients/Team")))
        #expect(again?.answerNow(link(sync)) == link(sync))
    }

    /// Try again asks the same question where it is, without adding it twice, and with only what came
    /// before it as the conversation so far.
    @Test func askedAgain() throws {
        // A first question that failed.
        var turns = [turn("Who?", error: "It failed.")]
        var again = turns.askAgain(turns[0].id)
        let first = try #require(again)
        #expect(turns.count == 1 && turns[0].running && first.id == turns[0].id && first.question == "Who?" && first.about == turns[0].about)
        #expect(turns.history(before: first.id).isEmpty)
        // One on its way, or answered, isn't asked again.
        again = turns.askAgain(first.id)
        #expect(again == nil)
        turns[0].answer = "Jane Doe."
        again = turns.askAgain(first.id)
        #expect(again == nil && turns[0].answer == "Jane Doe.")

        // A follow-up that failed, with another asked after it.
        turns += [turn("When?", error: "It failed."), turn("Why?", answer: "The budget.")]
        again = turns.askAgain(turns[1].id)
        let followUp = try #require(again)
        #expect(turns.map(\.question) == ["Who?", "When?", "Why?"] && turns[1].running)
        #expect(turns.history(before: followUp.id) == [AskExchange(question: "Who?", answer: "Jane Doe.")])

        // About a call: as far as it has got now, when that's known.
        let start = Date(timeIntervalSince1970: 0)
        let asked = CallSoFar(recording: "rec-1", title: "Supplier call", startedAt: start, elapsed: 60, lines: [], notes: [])
        var later = asked
        later.elapsed = 600
        turns = [turn("What’s been said?", .call(asked), error: "It failed.")]
        again = turns.askAgain(turns[0].id)
        #expect(again?.about == .call(asked))
        turns[0].error = "It failed."
        again = turns.askAgain(turns[0].id, call: later)
        #expect(again?.about == .call(later))
    }

    /// The field asks for a follow-up only when there's something to follow.
    @Test func followsUp() {
        var stopped = turn("Who?")
        stopped.stopped = true
        #expect(![AskTurn]().canFollowUp && ![turn("Who?", error: "It failed."), stopped].canFollowUp)
        #expect([turn("Who?")].canFollowUp && [turn("Who?", answer: "Jane Doe."), turn("When?", error: "It failed.")].canFollowUp)
    }
}
