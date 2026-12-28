// Recordings after the call: analysing them, checking who's who, saving them as meetings and
// writing their summaries.

import AppKit
import OatcakeCore
import SwiftUI

struct JobProgress: Equatable {
    /// Where the analysis has got to; nil before it has said ("Starting"). How far into the stage it
    /// is, is kept apart (Jobs.fractions).
    var stage: AnalysisStage?
    var error: String?
    /// What kind of failure `error` is.
    var failure: AnalysisFailure?
    /// Waiting for another recording's analysis to finish: they're done one at a time.
    var waiting = false
    /// Its names are waiting for the language model, which works for one job at a time (ModelServer).
    var waitingForModel = false
}

@MainActor @Observable
final class Jobs {
    /// What this part asks of the app around it.
    var app = AppServices()
    /// The language model: summaries wait for it, and name suggestions start it downloading.
    private let downloads: ModelDownloads
    /// A recording has been saved as this meeting (its path), by Who's who or by itself. `start`: it
    /// was added to the end of the meeting (Carry On Recording), this many seconds in; 0 when it's
    /// the meeting.
    var callSaved: @MainActor (_ recording: String, _ meeting: String, _ start: Double) -> Void = { _, _, _ in }
    /// Whether a recording is a call being recorded now, so not one to transcribe yet.
    var isLive: @MainActor (_ recording: String) -> Bool = { _ in false }
    private var config: Config { app.config() }
    private func toast(_ text: String, isError: Bool = false) { app.toast(text, isError) }
    private func refresh() { app.refresh() }

    var pending: [Recording] = []
    /// Recordings saved as meetings without checking who's who, whose voices can still be named.
    var unchecked: [Recording] = []
    var progress: [String: JobProgress] = [:]
    /// How far each recording is into the stage it's at (0 to 1), as the analysis last said, and that
    /// stage. Kept apart from `progress`: it changes many times a stage, and only the recording's own
    /// screen shows it, so the rows under Who's who, which show the step, aren't drawn again for each.
    var fractions: [String: (stage: AnalysisStage, fraction: Double)] = [:]
    /// What's kept by a meeting's path, or holds one: summaries and drafts being written, why they
    /// failed, what Try again asks for, and Who's who's screens (JobBook says what each is). Kept in
    /// the core, where a test checks that all of it follows a rename or move, and read and written here
    /// as before; anything new kept by path goes there too. Each is still observed on its own: a view
    /// that reads one isn't drawn again when another changes.
    private let book = JobBook()
    var summarising: Set<String> { get { book.summarising } set { book.summarising = newValue } }
    var summaryErrors: [String: String] { get { book.summaryErrors } set { book.summaryErrors = newValue } }
    var regenerating: [String: SummaryPart] { get { book.regenerating } set { book.regenerating = newValue } }
    var regeneratingWith: [String: SummaryTemplateChoice] { get { book.regeneratingWith } set { book.regeneratingWith = newValue } }
    var changing: [String: String] { get { book.changing } set { book.changing = newValue } }
    var carryingOn: [String: CarriedOnJob] { get { book.carryingOn } set { book.carryingOn = newValue } }
    private var carriedOnWaiting: [(path: String, job: CarriedOnJob)] {
        get { book.carriedOnWaiting }
        set { book.carriedOnWaiting = newValue }
    }
    private var summaryJobs: [UUID: String] { get { book.summaryJobs } set { book.summaryJobs = newValue } }
    var todoProblems: [String: String] { get { book.todoProblems } set { book.todoProblems = newValue } }
    var drafting: Set<String> { get { book.drafting } set { book.drafting = newValue } }
    var draftErrors: [String: String] { get { book.draftErrors } set { book.draftErrors = newValue } }
    var draftRequests: [String: String] { get { book.draftRequests } set { book.draftRequests = newValue } }
    private var draftJobs: [UUID: String] { get { book.draftJobs } set { book.draftJobs = newValue } }
    var reviewDrafts: [String: ReviewDraft] { get { book.reviewDrafts } set { book.reviewDrafts = newValue } }
    /// Summaries being written of a transcript that has since had its voices named (a meeting saved
    /// without checking who's who): what the model is writing has the old names, so it's asked again.
    private var staleSummaries = Set<UUID>()
    /// Summaries and drafts being written (summaryJobs' and draftJobs' keys) that are waiting their
    /// turn for the language model, which works for one job at a time (ModelServer): they say so.
    private var waitingForModel = Set<UUID>()
    func summaryWaitsForModel(_ path: String) -> Bool { summaryJobs.contains { $0.value == path && waitingForModel.contains($0.key) } }
    func draftWaitsForModel(_ path: String) -> Bool { draftJobs.contains { $0.value == path && waitingForModel.contains($0.key) } }

    /// One of those jobs as the model's queue sees it, doing `doing`: it notes while it waits.
    private func modelJob(_ job: UUID, _ doing: String) -> ModelJob {
        ModelJob(doing: doing) { wait in
            Task { @MainActor in
                if wait == .over { self.waitingForModel.remove(job) } else { self.waitingForModel.insert(job) }
            }
        }
    }
    /// Jobs regenerating a meeting's to-dos that are followed by its summary: a voice was left out meanwhile.
    private var summaryAgain = Set<UUID>()
    /// Summaries of a transcript just regenerated that are followed by a draft for sharing: the meeting had one.
    private var draftsToFollow = Set<UUID>()
    /// Names typed (or anything else set) in Who's who that haven't been saved.
    var hasNamesTyped: Bool { reviewDrafts.values.contains(where: \.edited) }
    /// Meetings being written from a call now that the work is off the main thread: quitting part-way
    /// would leave one half written.
    var saving = 0
    /// The recordings those are written from, whose working folders Discard… leaves alone meanwhile.
    private var savingRecordings = Set<String>()
    /// Discard…'s question, by recording, while it's asked: taken back once the recording is being
    /// saved as a meeting, when it isn't one to discard any more.
    private var discardQuestions: [String: Confirmation.ID] = [:]
    private var analysing = Set<String>()
    /// The analysis helper running for each recording, and the work around it (which goes on to
    /// suggest names), so discarding a recording stops both.
    private var helpers: [String: ChildProcess.Handle] = [:]
    private var analyses: [String: Task<Void, Never>] = [:]
    private var autoStarted = Set<String>()
    /// One analysis helper at a time: each loads the speech models, so several at once (recordings
    /// left from before a quit, back-to-back calls) would hold several copies of them.
    private var helperBusy = false
    private var helperQueue: [CheckedContinuation<Void, Never>] = []
    /// One at a time: two clear-ups at once could both be writing the same meeting's audio.
    private let tidying = DispatchQueue(label: "oatcake.tidy-saved", qos: .utility)
    /// Clear-ups under way or waiting their turn: one may be writing a call's kept audio into its
    /// meeting, which quitting would cut short.
    private(set) var tidyingRuns = 0

    /// Where your to-dos go when Settings › To-dos has Add my to-dos to Reminders on.
    private let macReminders: MacReminders
    /// The script or Shortcut set in Settings › Storage, run for one meeting after another in the order
    /// they're ready, so two runs never write into its log, or into whatever it keeps, at once.
    private var afterSaveRuns: Task<Void, Never>?
    /// Those runs, from when each is queued until it ends.
    private(set) var afterSaveQueued = 0

    init(downloads: ModelDownloads, reminders: MacReminders) {
        self.downloads = downloads
        macReminders = reminders
    }

    /// Whether any call is being analysed now.
    var isAnalysingAny: Bool { !analysing.isEmpty }

    /// A summary of a whole meeting is being written, rather than of a part carried on.
    var isWritingMeetingSummary: Bool { summarising.contains { carryingOn[$0] == nil } }

    /// A part carried on still to have its own summary written: being written, waiting for another of
    /// its meeting's, or failed. Kept on disk too (expectCarriedOnSummary), so it's written after a quit.
    var hasPartsOwed: Bool { carryingOn.values.contains { $0.only == nil } || carriedOnWaiting.contains { $0.job.only == nil } }

    /// Recordings waiting to be processed start straight away, in the background, one at a time. So
    /// does the last step of one that a quit cut short (names, then saving by itself).
    func startWaiting() {
        for rec in pending where !autoStarted.contains(rec.id) && !analysing.contains(rec.id) {
            if rec.state == .recorded {
                autoStarted.insert(rec.id)
                analyse(rec.id)
            } else if rec.state == .processed, Recordings.lastStepPending(rec) {
                autoStarted.insert(rec.id)
                analysing.insert(rec.id)
                analyses[rec.id] = Task { await finish(rec, AnalysisProgress(done: true)) }
            }
        }
    }

    /// A call has ended and is to be transcribed now. A read of the recordings that began before it
    /// started may have taken it for one waiting, and tried to start it then (which `analyse` refused):
    /// that try doesn't keep this one from starting.
    func callEnded(_ id: String) { autoStarted.remove(id) }

    /// A folder or meeting has been renamed or moved: `remap` gives a path's new place.
    func moved(_ remap: (String) -> String) { book.moved(remap) }

    func analyse(_ id: String) {
        // Not a call still being recorded: until its recorder has said it's there, its folder looks
        // like one waiting, and the analysis would finish it off (finishInterrupted), stopping the recorder.
        guard let rec = Recordings.get(id), !analysing.contains(id), !isLive(id) else { return }
        analysing.insert(id)
        progress[id] = JobProgress(stage: progress[id]?.stage)
        analyses[id] = Task {
            let outcome = await runHelper(rec)
            await finish(rec, outcome)
        }
    }

    /// Waits for the helper before this one to finish, saying so in the meantime. Decided here rather
    /// than when the job is made: several started in one go are only queued as each reaches this.
    private func helperTurn(_ id: String) async {
        guard helperBusy else {
            helperBusy = true
            return
        }
        progress[id]?.waiting = true
        await withCheckedContinuation { helperQueue.append($0) }
    }

    private func helperDone() {
        if helperQueue.isEmpty { helperBusy = false } else { helperQueue.removeFirst().resume() }
    }

    /// Runs the analysis helper, when its turn comes, and says how it went.
    private func runHelper(_ rec: Recording) async -> AnalysisProgress? {
        let id = rec.id
        await helperTurn(id)
        defer { helperDone() }
        // Discarded while it waited.
        guard Recordings.get(id) != nil, !Task.isCancelled else { return nil }
        progress[id]?.waiting = false
        // Settings › Models is fetching the speech models: this helper would fetch the same files into
        // the same folders beside it.
        if downloads.isFetchingSpeech {
            progress[id] = JobProgress(stage: .downloadingModels)
            await downloads.waitForSpeechDownload()
            guard Recordings.get(id) != nil, !Task.isCancelled else { return nil }
        }
        // Counted as fetching from here, not from its first line: Settings could start a download
        // beside it while it reads the recording. Its first stage line corrects this.
        if SpeechModels.needsDownload(rec.asrModel(config), jargon: config.jargon) { downloads.callFetchingSpeech(id, true) }
        // A recorder that went without meta.json when one couldn't be written: there may be room now.
        Recordings.finishInterrupted(rec)
        // Steps arrive as they happen; the outcome is read from the full output once it exits. Started
        // without a SOCKS proxy that the speech models' download would misread (#391).
        let result = try? await ChildProcess.run(Bundle.main.executableURL!, [HelperMode.analyse, rec.dir.path],
                                                 environment: ShellEnvironment.speechModelEnvironment(), onStart: { process in
            Task { @MainActor in
                // Discarded before its handle got here, so Discard couldn't stop it: it's stopped now.
                guard self.analysing.contains(id) else {
                    process.terminate()
                    return
                }
                self.helpers[id] = process
            }
        }, onLine: { line in
            guard let p = try? JSONDecoder().decode(AnalysisProgress.self, from: Data(line.utf8)), p.stage != nil else { return }
            Task { @MainActor in self.apply(id, p) }
        })
        helpers.removeValue(forKey: id)
        downloads.callFetchingSpeech(id, false)
        let outcome = (result?.stdout ?? "").split(separator: "\n").reversed()
            .compactMap { try? JSONDecoder().decode(AnalysisProgress.self, from: Data($0.utf8)) }
            .first { $0.done == true || $0.error != nil }
        if let outcome { return outcome }
        if result?.status == 0, FileManager.default.fileExists(atPath: rec.dir.appendingPathComponent("analysis.json").path) {
            return AnalysisProgress(done: true)
        }
        // Not one stopped because its recording was discarded. A helper that said why has logged it.
        if let result, analysing.contains(id) { logFailure(.calls, "Analysing a recording: the helper stopped", exitStatus(result.status)) }
        let detail = result.map { $0.stderr.trimmed.isEmpty ? "" : ": " + String($0.stderr.trimmed.suffix(300)) } ?? ""
        return AnalysisProgress(error: "Analysis stopped (code \(result?.status ?? -1))\(detail)", failure: .helperStopped)
    }

    /// What's left once the helper is done: step 5, then saving the call by itself if Settings says
    /// so, then saying how it went.
    private func finish(_ rec: Recording, _ outcome: AnalysisProgress?) async {
        let id = rec.id
        // A meeting's transcript regenerated is never saved with a voice unnamed, whatever After a call
        // says: it waits for Who's who, as a call left to wait does, unless every voice is known.
        let review = config.afterCall == .review || rec.regenerates != nil
        // Its voices are named from the transcript it's to replace, where they talk when those people
        // did (nameVoicesFromBefore). Here rather than in the helper, as it reads the Meetings folder.
        if outcome?.done == true, rec.regenerates != nil, Recordings.get(id) != nil, !Task.isCancelled {
            let root = config.meetingsRoot
            await offTaskThreads { nameVoicesFromBefore(rec, meetingsRoot: root) }
        }
        // Step 5, here rather than in the helper: the language model is the app's to run. A model
        // that's still downloading isn't waited for; the names can be typed. Saving the transcript only
        // asks nothing of the model: the call is saved without its guesses anyway (suggestedDecisions),
        // and waiting for them held the save up. Naming its voices later starts without them.
        if outcome?.done == true, Recordings.get(id) != nil, !Task.isCancelled, hasUnnamedVoices(rec.dir) {
            if let chosenModel = downloads.chosenModel, !(await LocalModels.isReady(chosenModel)) { downloads.downloadModel(chosenModel) }
            if config.afterCall != .saveTranscript || rec.regenerates != nil {
                progress[id] = JobProgress(stage: .suggestingNames)
                let asking = ModelJob(doing: "suggesting names for the voices in “\(rec.title)”") { wait in
                    Task { @MainActor in self.progress[id]?.waitingForModel = wait != .over }
                }
                await ModelJob.$current.withValue(asking) { await suggestNames(rec.dir, config: config) }
            }
        }
        // Settings › General › After a call: saved now, rather than waiting under Needs review. Left to
        // wait, it's saved now too when there's nobody in it to name. Still counted as being analysed
        // meanwhile, so Who's who can't open and save it a second time.
        var save = SaveByItself.none
        if outcome?.done == true, Recordings.get(id) != nil, !Task.isCancelled {
            save = review ? await saveIfEveryoneKnown(id) : await autoSave(id)
        }
        if outcome?.done == true { Recordings.lastStepDone(rec) }
        analysing.remove(id)
        analyses.removeValue(forKey: id)
        // Discarded while it ran: nothing to report.
        guard Recordings.get(id) != nil else {
            progress.removeValue(forKey: id)
            fractions.removeValue(forKey: id)
            return
        }
        if let outcome { apply(id, outcome) }
        // Waiting under Needs review. Away from Oatcake (its window closed, say) the Dock badge may
        // not be there to see, nor the note that a call couldn't be saved by itself, so it's said.
        guard outcome?.done == true, !NSApp.isActive else { return }
        switch save {
        case .saved: break
        case .failed: Reminders.couldntSave(rec.title, id: id)
        case .noSpeech: Reminders.noSpeechFound(rec.title, id: id)
        case .none: if review { Reminders.readyToCheck(rec.title, id: id) }
        }
    }

    /// What became of saving a call by itself once it was transcribed: it wasn't to be (`none`), it
    /// was saved, or it waits under Who's who because it couldn't be or had no speech in it.
    private enum SaveByItself { case none, saved, failed, noSpeech }

    /// After a call left to wait for Who's who: a call whose voices are all accounted for
    /// (everyoneAccountedFor) is saved now, as Who's who saves it when it's opened and saved as it is,
    /// so its voices are remembered and its summary is written. It's said as a call saved by itself is.
    /// One that can't be saved waits under Who's who as usual, and says why.
    private func saveIfEveryoneKnown(_ id: String) async -> SaveByItself {
        guard let rec = Recordings.get(id), rec.state == .processed, let analysis = orLog(.calls, "Reading a recording's analysis", { try loadAnalysis(rec) }),
              let decisions = everyoneAccountedFor(analysis, myName: config.myName) else { return .none }
        let folder = rec.folder ?? ""
        do {
            let (path, addedTo) = try await saveRecording(rec, decisions: decisions, folder: folder, title: rec.title)
            reviewDrafts.removeValue(forKey: id)
            toast(rec.regenerates != nil ? "Transcript of “\(rec.title)” regenerated" : addedTo.map { "Added to the end of “\($0)”" } ?? "“\(rec.title)” saved to \(folderPath(folder))")
            refresh()
            // Watching it being processed: on to the meeting, where its summary arrives.
            if app.selection() == .job(id) { app.select(.meeting(path, jump: Jump(tab: .summary))) }
            return .saved
        } catch {
            logFailure(.calls, "Saving a call by itself", error)
            toast(rec.regenerates != nil ? "Couldn’t put the new transcript into “\(rec.title)”: \(error.localizedDescription) It’s waiting under Who’s who."
                  : "Couldn’t save “\(rec.title)” by itself: \(error.localizedDescription) It’s waiting under Who’s who.", isError: true)
            return .failed
        }
    }

    /// Saves a processed recording as a meeting without stopping at who's who: a voice Oatcake
    /// recognised under that person's name, the rest as "Voice 1"… They can be named later from the
    /// meeting. If it can't be saved, it waits under Needs review as usual.
    private func autoSave(_ id: String) async -> SaveByItself {
        guard let rec = Recordings.get(id), rec.state == .processed, let analysis = orLog(.calls, "Reading a recording's analysis", { try loadAnalysis(rec) }) else { return .none }
        // Nothing heard in a call that has audio (a very quiet microphone, a track that couldn't be
        // transcribed): saved, it would have an empty transcript, and with Keep call audio off its
        // tracks would go and it couldn't be analysed again.
        if analysis.lines.isEmpty, Recordings.audioSeconds(rec) > 5 {
            toast("Couldn’t save “\(rec.title)” by itself: no speech was found in its audio. It’s waiting under Who’s who.", isError: true)
            return .noSpeech
        }
        let folder = rec.folder ?? ""
        let withSummary = config.afterCall == .saveWithSummary
        let config = config
        do {
            // Off the main thread: with Keep call audio off it deletes the call's tracks, and it writes
            // the transcript and voiceprints. More of a meeting (Carry On Recording) goes into it.
            saving += 1
            savingRecordings.insert(id)
            defer { saving -= 1; savingRecordings.remove(id) }
            // It isn't one to discard now: a question about that is taken back.
            if let question = discardQuestions.removeValue(forKey: id) { app.withdraw(question) }
            let (savedAt, into) = try await offTaskThreads {
                Result {
                    let path = try saveMeeting(config, rec, decisions: suggestedDecisions(analysis), folder: folder, title: rec.title, unchecked: true,
                                               voiceprints: Paths.voiceprints, todoReminders: Paths.todoReminders, afterSave: Paths.afterSave)
                    let into = carriedOnInto(rec.id, in: path, meetingsRoot: config.meetingsRoot)
                    // A part whose summary is to come: noted, so it's written even if Oatcake quits first.
                    if into != nil, withSummary { try? expectCarriedOnSummary(part: rec.id) }
                    return (path, into)
                }
            }.get()
            let path = whereItIs(rec, savedAt: savedAt)
            reviewDrafts.removeValue(forKey: id)
            callSaved(id, path, into?.at ?? 0)
            if withSummary { writeSummary(path, carriedOn: into != nil ? CarriedOnJob(part: id) : nil) }
            tidySavedRecordings()
            // Under the meeting's title now: it may have been renamed while this part was recorded.
            toast(into.map { "Added to the end of “\($0.title)”" } ?? "“\(rec.title)” saved to \(folderPath(folder))")
            // With no summary to come, it's ready now (a part carried on as well). After the note above,
            // which would take the place of one saying the script couldn't run.
            if !withSummary { runAfterSave(path, part: into != nil ? id : nil) }
            refresh()
            // Watching it being processed: on to the meeting.
            if app.selection() == .job(id) { app.select(.meeting(path, jump: Jump(tab: withSummary ? .summary : .transcript))) }
            return .saved
        } catch {
            logFailure(.calls, "Saving a call by itself", error)
            toast("Couldn’t save “\(rec.title)” by itself: \(error.localizedDescription) It’s waiting under Who’s who.", isError: true)
            return .failed
        }
    }

    /// Where the meeting `rec` has just been saved into is now: at `path`, unless it was renamed or
    /// moved while the save finished, and then what comes next (its summary, the screen it's shown on)
    /// would be started where there's nothing. Asked on the main thread, where Oatcake renames
    /// meetings, so nothing moves it before that's under way, and follows it from there (JobBook). It
    /// reads one file, unless the meeting did move: then it's looked for through the Meetings folder.
    private func whereItIs(_ rec: Recording, savedAt path: String) -> String {
        Recordings.meetingPath(of: rec.id, near: path, meetingsRoot: config.meetingsRoot) ?? path
    }

    /// Names the voices of a meeting saved without checking: its transcript and meeting.json are
    /// written again in place, and the new names are put into its summary and to-dos. Returns its path.
    func updateMeeting(_ rec: Recording, decisions: [String: Decision]) async throws -> String {
        let config = config
        // Said as it is, rather than as a meeting that may have been deleted.
        try requireMeetingsFolder(config.meetingsRoot)
        saving += 1
        defer { saving -= 1 }
        // Off the main thread: a meeting that has been moved is looked for through the whole Meetings folder.
        guard let path = await offTaskThreads({ Recordings.meetingPath(rec, meetingsRoot: config.meetingsRoot) }) else {
            throw OatcakeError("The meeting saved from this call couldn’t be found. It may have been deleted.")
        }
        // Also before the save: a summary finished while the meeting is written would keep the old names.
        staleSummaries.formUnion(summaryJobs.filter { $0.value == path }.map(\.key))
        let (savedAt, leftOut, hasSummary, ownSection) = try await offTaskThreads {
            Result {
                // Asked before saving: after it, what the voices were saved as is no longer on record.
                let leftOut = leavesOutSavedVoice(rec, decisions)
                let saved = try saveMeeting(config, rec, decisions: decisions, folder: "", into: path,
                                            voiceprints: Paths.voiceprints, todoReminders: Paths.todoReminders, afterSave: Paths.afterSave)
                let files = try? Meetings(root: config.meetingsRoot).read(saved)
                // A meeting carried on whose summary is in parts: only this part's is written again. A
                // part that added nothing has no section, but the other parts' say it's in parts.
                let own = files.map { f in
                    f.meta.carriedOn?.isEmpty == false && (hasOwnSection(f.summary, meta: f.meta, part: rec.id)
                        || f.meta.recordings.dropFirst().contains { hasOwnSection(f.summary, meta: f.meta, part: $0) })
                } ?? false
                return (saved, leftOut, files.map { !$0.summary.trimmed.isEmpty } ?? false, own)
            }
        }.get()
        let saved = whereItIs(rec, savedAt: savedAt)
        // A summary of it that's still being written was asked for with the old names.
        let writing = summaryJobs.filter { $0.value == saved }.map(\.key)
        staleSummaries.formUnion(writing)
        // A voice left out of a meeting that has its summary already: putting new names in can't take
        // out what the summary says of that voice, so the summary is written again from the transcript
        // as it is now. One being written is read again anyway; a job that's only regenerating the
        // to-dos is followed by the summary.
        if leftOut, hasSummary {
            if writing.isEmpty {
                writeSummary(saved, only: .summary, carriedOn: ownSection ? CarriedOnJob(part: rec.id, only: .summary) : nil)
            } else if regenerating[saved] == .todos {
                summaryAgain.formUnion(writing)
            }
        }
        reviewDrafts[rec.id]?.edited = false
        tidySavedRecordings()
        app.peopleChanged()
        return saved
    }

    /// Keep as is: the meeting stays with the names it was saved with, and the recording's working
    /// folder (its analysis, voice fingerprints and clips) is cleared away.
    func keepAsIs(_ id: String) {
        guard let rec = unchecked.first(where: { $0.id == id }) else { return }
        do {
            try Recordings.markChecked(rec)
            reviewDrafts.removeValue(forKey: id)
            tidySavedRecordings()
            refresh()
        } catch {
            toast(error.localizedDescription, isError: true)
        }
    }

    /// Whether a recording is still being worked on (its review waits until it isn't).
    func isAnalysing(_ id: String) -> Bool { analysing.contains(id) }

    private func apply(_ id: String, _ p: AnalysisProgress) {
        downloads.callFetchingSpeech(id, p.stage == .downloadingModels && p.done != true && p.error == nil)
        if p.done == true {
            progress.removeValue(forKey: id)
            fractions.removeValue(forKey: id)
            refresh()
        } else if let error = p.error {
            progress[id] = JobProgress(stage: progress[id]?.stage, error: error, failure: p.failure ?? .other)
        } else if let stage = p.stage {
            fractions[id] = p.fraction.map { (stage, $0) }
            // Written only when it changes: what reads it is drawn again for any write.
            let now = JobProgress(stage: stage)
            if progress[id] != now { progress[id] = now }
        }
        updateBadge()
    }

    func retry(_ rec: Recording) {
        progress[rec.id] = JobProgress()
        analyse(rec.id)
    }

    /**
     * Who's who's "Several people are on this microphone": says so (or not) and analyses the call again,
     * as its voices change. Only until it's saved, while its tracks are still there. Anything set on
     * the screen goes with the old voices, so that's asked about first.
     */
    func reanalyse(_ rec: Recording, severalOnMic: Bool) {
        let again = { [self] in
            try Recordings.setSeveralOnMic(rec.dir, severalOnMic)
            // Without its analysis it's a recording waiting to be transcribed, so a failure is said
            // there, with Try again, rather than leaving the old voices on show.
            Recordings.clearAnalysis(rec.dir)
            reviewDrafts.removeValue(forKey: rec.id)
            retry(rec)
            refresh()
        }
        guard reviewDrafts[rec.id]?.edited == true else {
            do { try again() } catch { toast("Couldn’t transcribe “\(rec.title)” again: \(error.localizedDescription)", isError: true) }
            return
        }
        app.confirm(Confirmation(title: "Transcribe this call again?",
                                 text: severalOnMic ? "Oatcake tells apart the voices on your microphone, and the names you’ve set here are cleared."
                                     : "Your microphone is labelled as you again, and the names you’ve set here are cleared.",
                                 ok: "Transcribe again", cancel: "Cancel", destructive: false, action: again))
    }

    func discard(_ rec: Recording) {
        // Asked once: clicked again while it's on screen, or waiting its turn behind another question.
        if let asked = discardQuestions[rec.id], app.isAsking(asked) { return }
        // Not one to discard once it's being saved as a meeting (by itself, say), off the main thread
        // from its working folder, or has been: the folder is the meeting's then (its audio until that's
        // put into the meeting, its voices until they're named). Looked at as it's asked, and again as
        // it's confirmed.
        func notToDiscard() -> String? {
            if savingRecordings.contains(rec.id) { return "“\(rec.title)” is being saved as a meeting, so nothing was deleted." }
            if !FileManager.default.fileExists(atPath: rec.dir.path) { return "“\(rec.title)” isn’t waiting any more, so nothing was deleted." }
            if Recordings.get(rec.id)?.state == .saved { return "“\(rec.title)” has been saved as a meeting, so nothing was deleted." }
            return nil
        }
        if let why = notToDiscard() {
            refresh()
            return toast(why, isError: true)
        }
        // An imported file isn't a call, and what goes is Oatcake's copy of its sound: the file itself is what you'd fear for.
        // So it is for a meeting's transcript being regenerated: the meeting is what you'd fear for.
        let imported = rec.imported == true
        let regenerating = rec.regenerates != nil
        let question = Confirmation(title: regenerating ? "Discard this new transcript?" : imported ? "Discard this recording?" : "Discard this call?",
                                    text: regenerating ? "The new transcript and Oatcake’s copy of the audio it was made from will be deleted. “\(rec.title)” stays as it is, with its audio."
                                        : imported ? "Oatcake’s copy of the audio and its transcript will be deleted. The file you imported stays where it is."
                                        : "The audio, transcript and your notes will be deleted. This can’t be undone.",
                                    ok: "Discard", cancel: "Cancel") { [self] in
            discardQuestions.removeValue(forKey: rec.id)
            if let why = notToDiscard() {
                refresh()
                return toast(why, isError: true)
            }
            // A helper still analysing it would write its transcript and clips back after the folder had gone.
            helpers.removeValue(forKey: rec.id)?.terminate()
            analyses.removeValue(forKey: rec.id)?.cancel()
            // One still waiting its turn finds it gone when the turn comes; it isn't work under way meanwhile.
            analysing.remove(rec.id)
            try Recordings.discard(rec.id)
            reviewDrafts.removeValue(forKey: rec.id)
            Reminders.withdrawReadyToCheck(rec.id)
            progress.removeValue(forKey: rec.id)
            fractions.removeValue(forKey: rec.id)
            app.showFolder()
            toast(regenerating ? "New transcript discarded. “\(rec.title)” is as it was." : imported ? "Recording discarded" : "Call discarded")
            refresh()
        }
        discardQuestions[rec.id] = question.id
        app.confirm(question)
    }

    /// Saves a reviewed recording as a meeting and starts writing its summary: Who's who's Save, and a
    /// call with nobody in it to name (saveIfEveryoneKnown). Returns the meeting's path, and when it was
    /// added to the end of a meeting there already (Carry On Recording), that meeting's title as it is now.
    /// A meeting's transcript regenerated (Regenerate Transcript…) goes in place of the one it had, and
    /// its summary and to-dos are written afresh from it, then its draft for sharing if it had one.
    func saveRecording(_ rec: Recording, decisions: [String: Decision], folder: String, title: String) async throws -> (path: String, addedTo: String?) {
        let config = config
        // A meeting's transcript isn't replaced while its summary or draft for sharing is being written
        // from the one it has: what that wrote would be read as being of the new one. It waits under
        // Who's who to be saved once that's done.
        // From here until its new summary is asked for below, the meeting counts as having its summary
        // written, so nothing else is started from the transcript on its way out meanwhile.
        var held: UUID?
        if rec.regenerates != nil, let meeting = await offTaskThreads({ meetingRegenerated(by: rec, meetingsRoot: config.meetingsRoot) }) {
            guard !summarising.contains(meeting), !drafting.contains(meeting) else {
                throw OatcakeError("Its summary or draft for sharing is being written just now. Save this once that’s done.")
            }
            summarising.insert(meeting)
            let hold = UUID()
            book.held[hold] = meeting
            held = hold
        }
        saving += 1
        savingRecordings.insert(rec.id)
        defer { saving -= 1; savingRecordings.remove(rec.id) }
        // It isn't one to discard now: a question about that is taken back.
        if let question = discardQuestions.removeValue(forKey: rec.id) { app.withdraw(question) }
        // Off the main thread, as when a call is saved by itself (autoSave).
        let saved = await offTaskThreads {
            Result {
                // Asked before the save, which empties it.
                let hadDraft = meetingRegenerated(by: rec, meetingsRoot: config.meetingsRoot)
                    .flatMap { try? Meetings(root: config.meetingsRoot).read($0) }.map { !$0.draft.trimmed.isEmpty } ?? false
                let path = try saveMeeting(config, rec, decisions: decisions, folder: folder, title: title,
                                           voiceprints: Paths.voiceprints, todoReminders: Paths.todoReminders, afterSave: Paths.afterSave)
                let into = rec.regenerates == nil ? carriedOnInto(rec.id, in: path, meetingsRoot: config.meetingsRoot) : nil
                // Its summary is to come: noted, so it's written even if Oatcake quits first.
                if into != nil { try? expectCarriedOnSummary(part: rec.id) }
                return (path, into, hadDraft)
            }
        }
        // By the path it has now: it may have been renamed or moved while it was saved.
        let meeting = held.flatMap { book.held.removeValue(forKey: $0) }
        if let meeting { summarising.remove(meeting) }
        let (savedAt, into, hadDraft) = try saved.get()
        let path = meeting ?? whereItIs(rec, savedAt: savedAt)
        reviewDrafts[rec.id]?.edited = false
        Reminders.withdrawReadyToCheck(rec.id)
        callSaved(rec.id, path, into?.at ?? 0)
        if rec.regenerates != nil {
            writeSummary(path, thenDraft: hadDraft)
        } else {
            writeSummary(path, carriedOn: into != nil ? CarriedOnJob(part: rec.id) : nil)
        }
        tidySavedRecordings()
        app.peopleChanged()
        return (path, into?.title)
    }

    /// A saved recording's working folder has done its job: it goes, in the background, with any
    /// audio that was kept moved into the meeting first. Also run at launch, for folders left by
    /// earlier versions (which kept them) or by a copy of Oatcake that quit before it got to this. Only
    /// then (`atLaunch`) do those whose meetings have gone go as well: Undo can bring a meeting back.
    func tidySavedRecordings(atLaunch: Bool = false) {
        let root = config.meetingsRoot
        tidyingRuns += 1
        tidying.async {
            let problems = Recordings.tidySaved(meetingsRoot: root, clearGone: atLaunch)
            Task { @MainActor in
                self.tidyingRuns -= 1
                // Said, rather than left to happen again unseen: the folder is kept and tried again next time.
                if let first = problems.first { self.toast(first, isError: true) }
            }
        }
    }

    /// At launch, what a quit, crash or update left undone after a save: the summaries of parts carried
    /// on, written now as they would have been then, and the script or Shortcut of meetings that were
    /// ready and never had their turn, queued as they were.
    func takeUpWhatWasLeft() {
        let root = config.meetingsRoot
        Task {
            // In the background: nothing on screen waits for it.
            let (parts, runs) = await offTaskThreads(priority: .utility) { (carriedOnSummariesOwed(meetingsRoot: root), afterSaveOwed(meetingsRoot: root)) }
            for (meeting, part) in parts { writeSummary(meeting, carriedOn: CarriedOnJob(part: part)) }
            for (meeting, recordings) in runs { queueAfterSave(recordings, near: meeting) }
        }
    }

    /// Regenerate summary or Regenerate to-dos: asks first, as it replaces what's there. The old one
    /// stays until the new one is written. A summary can be written with a template picked for it,
    /// which the meeting then keeps.
    func regenerate(_ part: SummaryPart, _ path: String, template: SummaryTemplateChoice = .meetings) {
        guard !summarising.contains(path) else { return }
        let summaryText: String
        // Chapters aren't asked for while they're turned off, and those in chapters.md stay.
        let replaced = config.chaptersEnabled ? "this summary and any chapters the meeting has" : "this summary"
        switch template {
        case .picked(let name?) where config.summaryTemplate(named: name) != nil:
            summaryText = "It’s written again with the “\(name)” template and replaces \(replaced), including any edits. The meeting keeps the template for summaries written of it later. Your transcript, notes and to-dos are kept."
        case .picked:
            summaryText = "It’s written again with your summary instructions in Settings and replaces \(replaced), including any edits. Your transcript, notes and to-dos are kept."
        case .meetings:
            summaryText = "It’s written again with your current instructions in Settings and replaces \(replaced), including any edits. Your transcript, notes and to-dos are kept."
        }
        let confirmation = part == .summary
            ? Confirmation(title: "Regenerate this summary?", text: summaryText,
                           ok: "Regenerate summary", cancel: "Cancel") { [self] in writeSummary(path, only: .summary, template: template) }
            : Confirmation(title: "Regenerate these to-dos?",
                           text: "They’re written again with your current instructions in Settings and replace these to-dos, including any you’ve ticked, added or edited. Your transcript, notes and summary are kept.",
                           ok: "Regenerate to-dos", cancel: "Cancel") { [self] in writeSummary(path, only: .todos) }
        app.confirm(confirmation)
    }

    /// Change Summary…: has the model make one change to a meeting's summary, as `request` asks. It
    /// goes the way Regenerate summary does (writeSummary): the summary that's there stays until the
    /// changed one is ready, and stays if the request fails or the summary is edited meanwhile. The
    /// sheet that takes `request` is all that's asked first: Edit › Undo puts the old summary back.
    func changeSummary(_ path: String, request: String) {
        writeSummary(path, only: .summary, change: request)
    }

    /// A summary changed as asked is in place: ⌘Z can put back the one from before. Said when the
    /// model sent the summary back as it was, and when it couldn't be given the whole transcript.
    private func summaryChanged(_ path: String, from previous: String, to changed: String, wholeTranscript: Bool) {
        changing.removeValue(forKey: path)
        let partly = wholeTranscript ? "" : " This call is too long for the model to read whole, so it was given the parts of the transcript nearest what you asked for."
        guard changed.trimmed != previous.trimmed else { return toast("The model left the summary as it was." + partly) }
        // One note for both things there may be to say: a second would take the first one's place.
        if !registerSummaryUndo(path, from: previous, to: changed) {
            toast("The summary was changed while Oatcake’s window was closed, so Edit › Undo can’t put the old one back." + partly, isError: true)
        } else if !wholeTranscript {
            toast("Summary changed." + partly)
        }
    }

    /// Edit › Undo (⌘Z) after Change Summary…, in the main window's own list of what can be undone,
    /// as Move to Trash is: the change may arrive while another screen is showing.
    /// False when there's no window to keep it: it was closed while the model wrote (Oatcake runs on
    /// without one), so there's no Undo to offer though the sheet promised one.
    @discardableResult
    private func registerSummaryUndo(_ path: String, from previous: String, to changed: String) -> Bool {
        guard let undo = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })?.undoManager else { return false }
        undo.registerUndo(withTarget: self) { jobs in
            MainActor.assumeIsolated { jobs.putBackSummary(path, previous, inPlaceOf: changed) }
        }
        undo.setActionName("Change Summary")
        return true
    }

    /// Undo for Change Summary…: the summary from before, in place of the changed one. Only over the
    /// summary as the change left it: one edited since is kept. Undone in its turn, it's Redo.
    private func putBackSummary(_ path: String, _ previous: String, inPlaceOf changed: String) {
        do {
            guard try Meetings(root: config.meetingsRoot).write(path, .summary, previous, ifUnchangedFrom: changed) else {
                return toast("The summary was left as it is: it has been edited since, or its meeting has been moved or renamed.")
            }
            registerSummaryUndo(path, from: changed, to: previous)
            refresh()
        } catch {
            toast(error.localizedDescription, isError: true)
        }
    }

    /// Writes a saved meeting's summary and to-dos in the background: after every save, and from
    /// Write summary when an earlier attempt couldn't reach the model. With `only`, that one part is
    /// written again in place of what's there (Regenerate), with `template` for a summary. With
    /// `change`, the summary is changed as that asks rather than written afresh (Change Summary…).
    /// With `carriedOn`, it's the summary and to-dos of a part of the meeting carried on (Carry On
    /// Recording), below the meeting's (writeCarriedOn); while another of the meeting's summaries is
    /// being written, it waits for that one. With `thenDraft`, the meeting's draft for sharing is
    /// written again once the summary is there (after Regenerate Transcript…, for a meeting that had one).
    func writeSummary(_ path: String, only part: SummaryPart? = nil, template: SummaryTemplateChoice = .meetings,
                      change request: String? = nil, carriedOn later: CarriedOnJob? = nil, thenDraft: Bool = false) {
        guard !summarising.contains(path) else {
            if let later { carriedOnWaiting.append((path, later)) }
            return
        }
        summarising.insert(path)
        summaryErrors.removeValue(forKey: path)
        if part != .summary || later != nil { todoProblems.removeValue(forKey: path) }
        // A part's summary says which part it is, and Try again writes that again. One of the whole
        // meeting is of every part.
        regenerating[path] = later == nil ? part : nil
        if part == .summary, later == nil { regeneratingWith[path] = template } else { regeneratingWith.removeValue(forKey: path) }
        changing[path] = request
        carryingOn[path] = later
        let job = UUID()
        summaryJobs[job] = path
        if thenDraft { draftsToFollow.insert(job) }
        let config = config
        Task {
            defer { staleSummaries.remove(job) }
            do {
                // What's there now: if it's changed by the time the model is done, it isn't replaced.
                @MainActor func partNow() throws -> String? {
                    try part.map { part in
                        let files = try Meetings(root: config.meetingsRoot).read(book.meetingNow(job, else: path))
                        return part == .summary ? files.summary : files.todo
                    }
                }
                var previous = later == nil ? try partNow() : nil
                // How many parts the meeting has now: one carried on after this gets a summary of its
                // own, so this one isn't of it, and nor is it of those waiting for theirs already. And
                // for a part, whether there's a summary before it to carry on from: if not (it was never
                // written, or has been emptied), the whole meeting's is written instead.
                let (root, asked) = (config.meetingsRoot, book.meetingNow(job, else: path))
                let (recordings, nothingBefore) = await offTaskThreads {
                    let files = try? Meetings(root: root).read(asked)
                    return (files?.meta.recordings ?? [], files.map { withoutYourNotes($0.summary).trimmed.isEmpty } ?? false)
                }
                let parts = book.partsToSummarise(of: recordings, at: book.meetingNow(job, else: path), only: part)
                var later = later
                if later?.only == nil, nothingBefore {
                    later = nil
                    carryingOn.removeValue(forKey: book.meetingNow(job, else: path))
                }
                try await downloads.ensureModel()
                var draft: SummaryDraft?
                var wholeTranscript = true
                let title = meetingTitle(nil, folder: (path as NSString).lastPathComponent)
                let asking = modelJob(job, request != nil ? "changing the summary of “\(title)”"
                                      : part == .todos ? "writing the to-dos of “\(title)”" : "writing the summary of “\(title)”")
                repeat {
                    // The meeting's voices were named meanwhile: the transcript is read again with its new
                    // names, and what's there now is what they were just put into.
                    if staleSummaries.remove(job) != nil, later == nil { previous = try partNow() }
                    // Where the meeting is now: it may have been renamed or moved while the model downloaded.
                    let meeting = book.meetingNow(job, else: path)
                    if let later {
                        // nil: nobody said anything in that part, so there's nothing to summarise.
                        draft = try await ModelJob.$current.withValue(asking) {
                            try await draftCarriedOn(config, meeting: meeting, part: later.part, only: later.only)
                        }
                    } else if let request {
                        let change = try await ModelJob.$current.withValue(asking) {
                            try await OatcakeCore.changeSummary(config, meeting: meeting, request: request)
                        }
                        (draft, wholeTranscript) = (change.draft, change.wholeTranscript)
                    } else {
                        draft = try await ModelJob.$current.withValue(asking) {
                            try await OatcakeCore.draftSummary(config, meeting: meeting, only: part, template: template, parts: parts)
                        }
                    }
                } while staleSummaries.contains(job)
                if let later {
                    if let draft {
                        try writeCarriedOn(draft, config: config, meeting: book.meetingNow(job, else: path), part: later.part, only: later.only)
                        // Its to-dos are new ones: only they go to Reminders.
                        if later.only == nil {
                            if let problem = draft.todoProblem {
                                todoProblems[book.meetingNow(job, else: path)] = problem
                            } else {
                                addToReminders(draft.todo, meeting: book.meetingNow(job, else: path), part: later.part)
                            }
                        }
                    }
                    // Written, or nobody said anything in it: it's no longer owed.
                    if later.only == nil { carriedOnSummaryDone(part: later.part) }
                    carryingOn.removeValue(forKey: book.meetingNow(job, else: path))
                    // A part's own summary, as against one written again: the part is ready.
                    if later.only == nil { runAfterSave(book.meetingNow(job, else: path), part: later.part) }
                } else if let draft, let part, let previous {
                    try OatcakeCore.writeRegenerated(part, draft, config: config, meeting: book.meetingNow(job, else: path), previous: previous,
                                                     template: template)
                    // A summary of the whole meeting in place of the parts' sections: none of the parts in it
                    // is owed one of its own now, but those waiting to have theirs written after it.
                    if part == .summary, request == nil {
                        let meeting = book.meetingNow(job, else: path)
                        carriedOnSummariesDone(meeting: meeting, later: Set(carriedOnWaiting.filter { $0.path == meeting }.map(\.job.part)),
                                               meetingsRoot: config.meetingsRoot)
                    }
                    // The first to-dos this meeting has had, when the model's reply for them couldn't be read after its save.
                    if part == .todos { addToReminders(draft.todo, meeting: book.meetingNow(job, else: path)) }
                    regenerating.removeValue(forKey: book.meetingNow(job, else: path))
                    regeneratingWith.removeValue(forKey: book.meetingNow(job, else: path))
                    if request != nil { summaryChanged(book.meetingNow(job, else: path), from: previous, to: draft.summary, wholeTranscript: wholeTranscript) }
                } else if let draft {
                    let meeting = book.meetingNow(job, else: path)
                    let waitingParts = Set(carriedOnWaiting.filter { $0.path == meeting }.map(\.job.part))
                    try OatcakeCore.writeSummary(draft, config: config, meeting: meeting)
                    // It's of the parts carried on in it so far too, so none of them is owed one of its own
                    // now, but those waiting to have theirs written after it.
                    carriedOnSummariesDone(meeting: meeting, later: waitingParts, meetingsRoot: config.meetingsRoot)
                    // The summary is there, but its to-dos couldn't be read from what the model sent.
                    if let problem = draft.todoProblem {
                        todoProblems[meeting] = problem
                    } else {
                        addToReminders(draft.todo, meeting: meeting)
                    }
                    // Ready now, even with to-dos that couldn't be read: the summary is there, and Regenerate
                    // to-dos may never be asked for. All of it: the parts carried on that it covers too, but
                    // not those still waiting to have their own sections written after it.
                    runAfterSave(meeting, later: waitingParts)
                }
            } catch {
                logFailure(.calls, "Writing a summary or to-dos", error)
                summaryErrors[book.meetingNow(job, else: path)] = error.localizedDescription
            }
            // Cleared once the folder has been read again with what was written. The meeting's view then
            // reads the meeting itself, and keeps its summary and to-dos closed until that's in: until
            // then they'd show what was there before, to be typed over.
            await app.refreshed()
            let meeting = book.meetingNow(job, else: path)
            summarising.remove(meeting)
            summaryJobs.removeValue(forKey: job)
            waitingForModel.remove(job)
            let thenDraft = draftsToFollow.remove(job) != nil
            if summaryAgain.remove(job) != nil {
                writeSummary(meeting, only: .summary)
            } else if carryingOn[meeting] == nil, let next = carriedOnWaiting.firstIndex(where: { $0.path == meeting }) {
                // A part carried on while this was written: its own summary now. Not while a part's
                // summary has failed (it's still carryingOn): starting the next would put its notice and
                // Try again in place of that one's, and its section would never be written. The parts
                // waiting go on in turn once Try again writes it.
                writeSummary(meeting, carriedOn: carriedOnWaiting.remove(at: next).job, thenDraft: thenDraft)
            } else if thenDraft, summaryErrors[meeting] == nil {
                // No draft for sharing from a summary that wasn't written: Draft for Sharing… asks for it again.
                draftForSharing(meeting, request: "")
            }
        }
    }

    /// Dismiss on a part's summary that couldn't be written (Carry On Recording): it's put aside, and
    /// a part of the meeting waiting for it goes on, as it would have once that one was written.
    func dismissCarriedOn(_ path: String) {
        summaryErrors.removeValue(forKey: path)
        // Not taken up again at the next launch either.
        if let part = carryingOn.removeValue(forKey: path)?.part { carriedOnSummaryDone(part: part) }
        guard !summarising.contains(path), let next = carriedOnWaiting.firstIndex(where: { $0.path == path }) else { return }
        writeSummary(path, carriedOn: carriedOnWaiting.remove(at: next).job)
    }

    /// The to-dos just written for a meeting go to Reminders, if they're the first it has had and it
    /// was saved with Add my to-dos to Reminders on (sendTodosToReminders). If they can't, that's said,
    /// and the meeting is as it was. Settings as they are now, not as they were when the job started:
    /// the switch may have been turned off, or another list chosen, while the model was writing.
    private func addToReminders(_ todo: String, meeting path: String, part: String? = nil) {
        if let problem = sendTodosToReminders(todo, meeting: path, part: part, config: config, store: macReminders.adding()) { toast(problem, isError: true) }
    }

    /// The meeting is ready for the script or Shortcut set in Settings › Storage: its summary and
    /// to-dos have just been written for the first time, or it was saved with the transcript only; or
    /// the same for `part`, a part of it carried on. (`later`: parts whose own summaries are still to
    /// come.) It runs if the meeting (or the part) was saved while one was set, once for each
    /// (afterSaveReady), as Settings has it when its turn comes (queueAfterSave). If it can't be run,
    /// or doesn't end well, that's said; the meeting is as it was either way.
    private func runAfterSave(_ path: String, part: String? = nil, later: Set<String> = []) {
        do {
            let ready = try afterSaveReady(meeting: path, part: part, later: later, config: config)
            if !ready.isEmpty { queueAfterSave(ready, near: path) }
        } catch {
            toast(error.localizedDescription, isError: true)
        }
    }

    /// Runs the script or Shortcut for the meeting saved from `recordings`, last seen at `path`, in the
    /// background: after any run still going, and once a call's kept audio is in its meeting. The
    /// meeting is found, and crossed off, only as its turn comes (afterSaveCommand): wherever it has
    /// been renamed or moved to by then, and still owed, to run after the next launch, if Oatcake quits first.
    private func queueAfterSave(_ recordings: [String], near path: String) {
        let before = afterSaveRuns
        afterSaveQueued += 1
        afterSaveRuns = Task {
            defer { afterSaveQueued -= 1 }
            await before?.value
            // After the clear-up that follows each save, which writes a call's kept audio into its
            // meeting as audio.m4a: a script reading the folder finds it there.
            await withCheckedContinuation { done in tidying.async { done.resume() } }
            let config = config
            // Off the task threads: a meeting that has moved is looked for through the whole Meetings folder.
            // In the background, as the clear-up before it is: nothing on screen waits for it.
            let turn = await offTaskThreads(priority: .utility) { Result { try afterSaveCommand(recordings: recordings, near: path, config: config) } }
            do {
                guard let command = try turn.get() else { return }
                if let problem = await OatcakeCore.runAfterSave(command, runner: AfterSaveProcess()) { toast(problem, isError: true) }
            } catch {
                toast(error.localizedDescription, isError: true)
            }
        }
    }

    /// Draft for Sharing: the meeting's summary and to-dos written again for other people, with the
    /// instructions in Settings and `request` for this draft alone, in place of any draft there was.
    /// The sheet that asks for `request` has said so already. The old draft stays until the new one
    /// is ready, and stays if it fails or is edited meanwhile.
    func draftForSharing(_ path: String, request: String) {
        guard !drafting.contains(path), !summarising.contains(path) else { return }
        drafting.insert(path)
        draftErrors.removeValue(forKey: path)
        draftRequests[path] = request
        let job = UUID()
        draftJobs[job] = path
        let config = config
        Task {
            do {
                // What's there now: if it's edited by the time the model is done, it isn't replaced.
                let previous = try Meetings(root: config.meetingsRoot).read(path).draft
                try await downloads.ensureModel()
                let meeting = book.meetingNow(job, else: path)
                let asking = modelJob(job, "writing the draft for sharing of “\(meetingTitle(nil, folder: (meeting as NSString).lastPathComponent))”")
                let draft = try await ModelJob.$current.withValue(asking) {
                    try await OatcakeCore.draftForSharing(config, meeting: meeting, request: request)
                }
                try OatcakeCore.writeDraftForSharing(draft, config: config, meeting: book.meetingNow(job, else: path), previous: previous)
                draftRequests.removeValue(forKey: book.meetingNow(job, else: path))
            } catch {
                logFailure(.calls, "Writing a draft for sharing", error)
                draftErrors[book.meetingNow(job, else: path)] = error.localizedDescription
            }
            drafting.remove(book.meetingNow(job, else: path))
            draftJobs.removeValue(forKey: job)
            waitingForModel.remove(job)
            refresh()
        }
    }

    /// Kept in JobBook, and named here as well, where the views know it.
    typealias CarriedOnJob = JobBook.CarriedOnJob

    struct Job: Identifiable {
        enum Status { case processing, review, failed }
        var rec: Recording
        var status: Status
        var step: Int
        var id: String { rec.id }
    }

    var list: [Job] {
        pending.sorted { $0.startedAt > $1.startedAt }.map { rec in
            let p = progress[rec.id]
            return Job(rec: rec, status: p?.error != nil ? .failed : rec.state == .processed && !analysing.contains(rec.id) ? .review : .processing,
                       step: p?.stage?.number ?? 1)
        }
    }

    /// The Dock badge counts what's waiting for you: recordings to review, or that failed.
    func updateBadge() {
        let waiting = list.filter { $0.status != .processing }.count
        NSApp.dockTile.badgeLabel = waiting > 0 ? String(waiting) : nil
    }
}
