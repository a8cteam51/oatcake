// A conversation with Ask, as its column keeps it: each question with what became of it.

import Foundation

/// What a question was asked about, kept so that Try again asks the same.
public enum AskSubject: Sendable, Equatable {
    /// The meeting open beside it, if one was, and which of the others it could draw on.
    case meetings(beside: String?, scope: AskScope)
    /// The call being recorded, as far as it had got.
    case call(CallSoFar)
}

public struct AskTurn: Identifiable {
    public let id = UUID()
    public var question: String
    public var about: AskSubject
    public var answer: String?
    public var error: String?
    public var stopped = false
    public var step: String?
    public var startedAt = Date()
    /// The renames and moves since it was asked, while its answer is still on its way: the answer
    /// links to where its meetings were when they were read.
    fileprivate var moves: [(String) -> String] = []

    public init(question: String, about: AskSubject) {
        self.question = question
        self.about = about
    }

    public var running: Bool { answer == nil && error == nil && !stopped }

    /// `said`, the answer that has come, with its links going to where each meeting is now.
    public func answerNow(_ said: String) -> String { moves.reduce(said) { movedLinks($0, $1) } }
}

extension [AskTurn] {
    /// The next question will follow on from something: an answer, or a question whose answer is on
    /// its way. One that failed or was stopped left nothing to follow.
    public var canFollowUp: Bool { contains { $0.answer != nil || $0.running } }

    /// What had been asked and answered before the question `id`: its own turn, and any asked after it, aren't.
    public func history(before id: UUID) -> [AskExchange] {
        prefix { $0.id != id }.compactMap { turn in turn.answer.map { AskExchange(question: turn.question, answer: $0) } }
    }

    /// Try again: the question `id`, which failed, is on its way once more, where it is in the
    /// conversation. `call`: the call it was about, as far as it has got since. nil, with nothing
    /// changed, for one that didn't fail.
    public mutating func askAgain(_ id: UUID, call: CallSoFar? = nil) -> AskTurn? {
        guard let i = firstIndex(where: { $0.id == id }), self[i].error != nil else { return nil }
        self[i].error = nil
        self[i].step = nil
        self[i].startedAt = Date()
        self[i].moves = []
        if let call { self[i].about = .call(call) }
        return self[i]
    }

    /// The model is here for the question `id`: what to read for it, where that is by now, which has
    /// the moves made while it waited. Only what moves from here on is left for its answer's links:
    /// another meeting may have an old name since. nil for a question that has gone.
    public mutating func beginReading(_ id: UUID) -> AskSubject? {
        guard let i = firstIndex(where: { $0.id == id }) else { return nil }
        self[i].moves = []
        return self[i].about
    }

    /// A meeting or folder has been renamed or moved: `remap` gives a path's new place. The links in
    /// the answers go there, those in the one on its way will (answerNow), and Try again asks about it there.
    public mutating func moved(_ remap: @escaping (String) -> String) {
        for i in indices {
            if let answer = self[i].answer { self[i].answer = movedLinks(answer, remap) }
            if self[i].running { self[i].moves.append(remap) }
            if case .meetings(let beside, let scope) = self[i].about {
                self[i].about = .meetings(beside: beside.map(remap), scope: scope.moved(remap))
            }
        }
    }
}

extension AskScope {
    /// The same scope once a folder has been renamed or moved: `remap` gives a path's new place.
    public func moved(_ remap: (String) -> String) -> AskScope {
        if case .folder(let path) = self { .folder(remap(path)) } else { self }
    }
}

/// An answer, or a brief, with each link to a meeting going to its new place, as `remap` gives it, at the time it
/// has. What a link says stays as it was written, and so does every other link.
public func movedLinks(_ answer: String, _ remap: (String) -> String) -> String {
    let link = try! NSRegularExpression(pattern: #"\]\(([^()#\s]+)(#[^()\s]*)?\)"#)
    var out = answer
    // From the end, so the places of those before it stay where they were.
    for match in link.matches(in: answer, range: NSRange(answer.startIndex..., in: answer)).reversed() {
        let href = Range(match.range(at: 1), in: answer)!
        guard let path = answer[href].removingPercentEncoding, case let now = remap(path), now != path else { continue }
        out.replaceSubrange(Range(match.range(at: 1), in: out)!, with: meetingHref(now))
    }
    return out
}
