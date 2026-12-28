import Foundation
import OatcakeCore
import SwiftUI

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
        // With the scope as it is now: the menu may be changed while the model is still on its way.
        let turn = AskTurn(question: question, about: .meetings(beside: meeting, scope: scope))
        turns.append(turn)
        run(turn, config: config, downloads: downloads, meetings: meetings, meaning: meaning)
    }

    /// What a question waits for while the model loads, which the first question during a call
    /// usually does: it isn't loaded when the call starts, so a call nobody asks about costs nothing.
    nonisolated static let loadingStep = "Loading the language model"

    /// A question asked on the call's screen, about `call`: the call as far as it had got when it
    /// was asked. It carries on if the call ends meanwhile, and its answer joins the conversation.
    func sendDuringCall(_ question: String, call: CallSoFar, config: Config, downloads: ModelDownloads, meetings: Meetings) {
        show(meetingOpen: false)
        let turn = AskTurn(question: question, about: .call(call))
        turns.append(turn)
        run(turn, config: config, downloads: downloads, meetings: meetings)
    }

    /// Try again, for a question that couldn't be answered: the same question about the same thing,
    /// answered where it is in the conversation, with the settings as they are now. `call`: the call it
    /// was about, as far as it has got since.
    func askAgain(_ id: UUID, call: CallSoFar? = nil, config: Config, downloads: ModelDownloads, meetings: Meetings, meaning: MeaningSearch? = nil) {
        guard let turn = turns.askAgain(id, call: call) else { return }
        run(turn, config: config, downloads: downloads, meetings: meetings, meaning: meaning)
    }

    /// A folder or meeting has been renamed or moved: the answers' links go to where it is now, and so
    /// do those of an answer still being written, one about a call saved since included.
    func moved(_ remap: @escaping (String) -> String) {
        savedCalls = savedCalls.mapValues { (remap($0.meeting), $0.start) }
        turns.moved(remap)
        if let cited = activeCitation { activeCitation = AskCitation(path: remap(cited.path), stamp: cited.stamp) }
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

    /// Has `turn`, a question in the conversation, answered from what it's about and the conversation
    /// before it, saying meanwhile what it's doing.
    private func run(_ turn: AskTurn, config: Config, downloads: ModelDownloads, meetings: Meetings, meaning: MeaningSearch? = nil) {
        let id = turn.id, history = turns.history(before: id)
        tasks[id] = Task {
            do {
                // The first question may find the model still on its way.
                let waiting = Task {
                    while !Task.isCancelled {
                        if let status = downloads.modelDownloadStatus { update(id) { $0.step = status } }
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
                defer { waiting.cancel() }
                try await downloads.ensureModel()
                waiting.cancel()
                let step: @Sendable (String) -> Void = { step in
                    Task { @MainActor in self.update(id) { $0.step = step } }
                }
                // Where it is by now: a meeting or folder may have been renamed while the model was on its way.
                let about = turns.first { $0.id == id }?.about ?? turn.about
                let said = switch about {
                case .meetings(let meeting, let scope):
                    try await OatcakeCore.ask(config, meeting: meeting, question: turn.question, history: history, meetings: meetings, scope: scope,
                                              meaning: meaning, onStep: step)
                case .call(let call):
                    try await askDuringCall(config, call: call, question: turn.question, history: history, onStep: step, loading: { step(Self.loadingStep) })
                }
                update(id) { turn in
                    // First what has moved since it was asked, then a call saved since: that's kept as where its meeting is now.
                    turn.answer = savedCalls.reduce(turn.answerNow(said)) { answer, saved in
                        pointCallLinks(answer, from: saved.key, to: saved.value.meeting, after: saved.value.start)
                    }
                }
            } catch {
                if !Task.isCancelled { logFailure(.models, "Answering a question", error) }
                let message = error.localizedDescription
                update(id) { if Task.isCancelled || isCancellation(error) { $0.stopped = true } else { $0.error = message } }
            }
            tasks.removeValue(forKey: id)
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
