import Foundation
import OatcakeCore
import SwiftUI

struct AskTurn: Identifiable {
    let id = UUID()
    var question: String
    var answer: String?
    var error: String?
    var stopped = false
    var step: String?
    var startedAt = Date()
    var running: Bool { answer == nil && error == nil && !stopped }
}

/// A time in an answer that was clicked: the meeting it's in and the moment in its transcript.
struct AskCitation: Equatable {
    var path: String
    var stamp: String
}

/// One conversation for as long as the app is open. It carries on as you move between meetings, so
/// following a link in an answer doesn't lose it. From Home there's no open meeting to start with.
@MainActor @Observable
final class AskChat {
    var turns: [AskTurn] = []
    /// Ask's column is open. It shows on Home and beside a meeting, and stays open (out of sight) on
    /// the screens without Ask, so it's there again on the way back.
    var open = false {
        didSet { if open != oldValue { openChanged?(oldValue) } }
    }
    /// What this conversation's questions look through (the menu under Ask's title): This meeting
    /// when it starts beside a meeting, the folder on a folder's page, All meetings from Home. It
    /// isn't kept from one launch to the next.
    var scope = AskScope.everything
    /// The time in an answer last clicked, which its chip and the transcript line it opened show.
    /// It goes with New chat, and when another link in an answer is clicked.
    var activeCitation: AskCitation?
    /// Told when the column opens or closes, with whether it was open: the window may need the
    /// meeting list folded away, or back (AppModel).
    @ObservationIgnored var openChanged: ((_ was: Bool) -> Void)?
    /// The column was opened, and its field takes the keyboard once it's there: not each time the
    /// column is made again, which moving between Home and a meeting does.
    @ObservationIgnored var wantsKeyboard = false
    private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Calls asked about that have been saved since, recording → meeting, and how far into it the call
    /// starts (more of a meeting, Carry On Recording): an answer still being written when its call was
    /// saved gets the meeting's links when it's done, not the call's, which go nowhere once the call
    /// has ended.
    @ObservationIgnored private var savedCalls: [String: (meeting: String, start: Double)] = [:]

    var running: AskTurn? { turns.first(where: \.running) }

    /// Opens the column. A conversation that hasn't begun starts on the scope for where you are (the
    /// folder, on a folder's page); one under way keeps the one it has.
    func show(meetingOpen: Bool, folder: String? = nil) {
        guard !open else { return }
        if turns.isEmpty { scope = .starting(meetingOpen: meetingOpen, folder: folder) }
        wantsKeyboard = true
        open = true
    }

    func send(_ question: String, meeting: String?, config: Config, downloads: ModelDownloads, meetings: Meetings, meaning: MeaningSearch? = nil) {
        // Shown first, so a question asked from the menu with the column closed starts on its scope.
        show(meetingOpen: meeting != nil)
        // As it is now: the menu may be changed while the model is still on its way.
        let scope = scope
        run(question, downloads: downloads) { history, step, _ in
            try await OatcakeCore.ask(config, meeting: meeting, question: question, history: history, meetings: meetings, scope: scope,
                                      meaning: meaning, onStep: step)
        }
    }

    /// What a question waits for while the model loads, which the first question during a call
    /// usually does: it isn't loaded when the call starts, so a call nobody asks about costs nothing.
    static let loadingStep = "Loading the language model"

    /// A question asked on the call's screen, about `call`: the call as far as it had got when it
    /// was asked. It carries on if the call ends meanwhile, and its answer joins the conversation.
    func sendDuringCall(_ question: String, call: CallSoFar, config: Config, downloads: ModelDownloads) {
        show(meetingOpen: false)
        run(question, downloads: downloads) { history, step, loading in
            try await askDuringCall(config, call: call, question: question, history: history, onStep: step, loading: loading)
        }
    }

    /// A folder or meeting has been renamed or moved: an answer still being written about a call saved
    /// since gets links to where that meeting is now.
    func moved(_ remap: (String) -> String) {
        savedCalls = savedCalls.mapValues { (remap($0.meeting), $0.start) }
    }

    /// The call a conversation asked about has been saved as `meeting`: the times in its answers go
    /// to that meeting now, as they would had it been asked about there. `start`: it was more of the
    /// meeting (Carry On Recording), and its times there are on from that.
    func callSaved(_ recording: String, as meeting: String, after start: Double = 0) {
        savedCalls[recording] = (meeting, start)
        for i in turns.indices {
            if let answer = turns[i].answer { turns[i].answer = pointCallLinks(answer, from: recording, to: meeting, after: start) }
        }
        if let cited = activeCitation, callRecording(inPath: cited.path) == recording {
            activeCitation = AskCitation(path: meeting, stamp: start > 0 ? clock(seconds(cited.stamp) + start) : cited.stamp)
        }
    }

    /// Adds a question and has `answer` answer it, with the conversation so far, a way to say what it's
    /// doing, and one to say the model is being loaded first.
    private func run(_ question: String, downloads: ModelDownloads,
                     answer: @escaping @MainActor ([AskExchange], @escaping @Sendable (String) -> Void, @escaping @Sendable () -> Void) async throws -> String) {
        let history = turns.compactMap { turn in turn.answer.map { AskExchange(question: turn.question, answer: $0) } }
        let turn = AskTurn(question: question)
        turns.append(turn)
        tasks[turn.id] = Task {
            do {
                // The first question may find the model still on its way.
                let waiting = Task {
                    while !Task.isCancelled {
                        if let status = downloads.modelDownloadStatus { update(turn.id) { $0.step = status } }
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
                defer { waiting.cancel() }
                try await downloads.ensureModel()
                waiting.cancel()
                let said = try await answer(history, { step in
                    Task { @MainActor in self.update(turn.id) { $0.step = step } }
                }, {
                    Task { @MainActor in self.update(turn.id) { $0.step = Self.loadingStep } }
                })
                let pointed = savedCalls.reduce(said) { answer, saved in pointCallLinks(answer, from: saved.key, to: saved.value.meeting, after: saved.value.start) }
                update(turn.id) { $0.answer = pointed }
            } catch {
                let message = error.localizedDescription
                update(turn.id) { if Task.isCancelled || isCancellation(error) { $0.stopped = true } else { $0.error = message } }
            }
            tasks.removeValue(forKey: turn.id)
        }
    }

    func cancel() {
        if let running { tasks[running.id]?.cancel() }
    }

    /// Starts again by the same rule as opening: This meeting beside a meeting, the folder on a
    /// folder's page, All meetings from Home.
    func newChat(meetingOpen: Bool, folder: String? = nil) {
        turns = []
        scope = .starting(meetingOpen: meetingOpen, folder: folder)
        activeCitation = nil
        open = true
    }

    private func update(_ id: UUID, _ change: (inout AskTurn) -> Void) {
        if let i = turns.firstIndex(where: { $0.id == id }) { change(&turns[i]) }
    }
}
