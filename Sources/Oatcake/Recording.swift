// The call being recorded: starting, pausing and stopping the recorder, watching that it's still there and
// still hearing something, noticing when the call starts and ends, the live transcript, the notes
// typed during the call, and what the menu bar shows.

import AppKit
import OatcakeCore
import SwiftUI

extension Timer {
    /// A repeating timer on the main run loop that also fires while a menu is open or a panel or an
    /// alert is up (NSOpenPanel.runModal, NSAlert.runModal). scheduledTimer's default mode waits for
    /// them, and so did the recorder's watchdog, the automatic stop, reminders and the menu bar's clock.
    static func common(every interval: TimeInterval, _ block: @escaping @Sendable (Timer) -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true, block: block)
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

/// A line typed during a call.
struct LiveLine: Identifiable, Equatable {
    let id = UUID()
    /// Seconds in when typing started; nil until then, and always for prep notes.
    var at: Double?
    var prep: Bool
    var text: String
}

/// What the live transcript's helper is doing.
enum LiveTranscriptState: Equatable {
    /// No helper: the live transcript is off, or there's no call.
    case idle
    /// The helper is on its way up and hasn't said anything yet.
    case starting
    case at(LiveStage)
    /// It stopped, and why.
    case stopped(String)
}

@MainActor @Observable
final class RecordingController {
    /// What this part asks of the app around it.
    var app = AppServices()
    /// The question being asked about the call being recorded ("Stop recording?"), if one is.
    private var liveQuestion: Confirmation.ID?
    /// That question is "Cancel recording?", which says nothing has been recorded yet: "Stop
    /// recording?" takes its place if audio arrives while it's up (followStart).
    private var asksToCancel = false
    /// The calendar: the event a call belongs to, its call link, and the next call for the menu bar.
    private let calendar: CalendarController
    /// The language model, fetched while the first call is recorded.
    private let downloads: ModelDownloads
    /// The folder in the Meetings folder that an event's recording goes in.
    var folderForEvent: @MainActor (CalendarEvent) throws -> String = { _ in "" }
    /// The summary template an event's recording starts with, as Record a call would suggest it.
    var summaryTemplateForEvent: @MainActor (CalendarEvent) -> String? = { _ in nil }
    /// The category an event's recording starts with, as Record a call would suggest it.
    var categoryForEvent: @MainActor (CalendarEvent) -> String? = { _ in nil }
    /// The call is over and its recording is on its way to being processed.
    var ended: @MainActor (Recording) -> Void = { _ in }
    private var config: Config { app.config() }
    private func toast(_ text: String, isError: Bool = false) { app.toast(text, isError) }
    private func refresh() { app.refresh() }
    private func showWindow() { app.showWindow() }
    private var selection: Selection? {
        get { app.selection() }
        set { app.select(newValue) }
    }

    var live: Recording?
    /// The call being recorded, as it's heard: lines from the live helper, and what the helper is doing.
    /// Kept as the live screen shows them, a line at a time as each arrives or is named.
    private var liveTranscript = LiveTranscript()
    /// The live transcript's lines in order, without your microphone's echoes of the call.
    var liveShown: [LiveTranscriptLine] { liveTranscript.shown }
    var liveState = LiveTranscriptState.idle
    /// The lines you've said who said during this call, as kept in the recording (live-names.json).
    var liveNames: [LiveName] = []
    /// Earlier meetings related to what's being said, shown at the top of the call's notes: kept here,
    /// not by the screen, so they're there when you come back to it.
    private(set) var related = RelatedCards()
    /// Looking for them, with search by meaning's server held for the call: while the live transcript
    /// runs with Related meetings during the call on.
    @ObservationIgnored private var relatedLookout: RelatedLookout?
    /// The Meetings folder and its meetings as last read, for the looks.
    var relatedLibrary: @MainActor () -> (meetings: Meetings, nodes: [TreeNode])? = { nil }
    /// The meetings the brief written for a call was written from: shown already, so left out.
    var briefSources: @MainActor (Recording) -> [String] = { _ in [] }
    /// Whether related meetings are being looked for, so search by meaning's server is theirs (MeaningIndexing).
    var looksForRelated: Bool { relatedLookout != nil }
    /// What the recorder last said: read again twice a second, with its clock and levels. A view that
    /// reads it is drawn again each time, so only the clock and the meters do: the rest of the window
    /// reads `state`, `paused` and `micDevice`, which change a few times a call.
    var status = RecorderStatus(state: .starting) {
        didSet {
            // Set only when they change: one that's set to what it was already doesn't redraw anything.
            if state != status.state { state = status.state }
            if paused != (status.paused == true) { paused = status.paused == true }
            if micDevice != status.micDevice { micDevice = status.micDevice }
        }
    }
    /// Starting, recording, stopped or failed, as `status` last said.
    private(set) var state = RecorderStatus.State.starting
    /// The recorder says it has paused: nothing is being recorded or transcribed.
    private(set) var paused = false
    /// The microphone being recorded, as `status` last said; nil for none.
    private(set) var micDevice: MicChoice?
    /// Why the call that's "live" isn't being recorded at all: the recorder never started. The live
    /// screen stays, saying so, until it's closed.
    var recorderFailure: String?
    /// The recorder said so itself (it couldn't use the microphone, say). Otherwise the failure is
    /// only that nothing has been heard from it, which a recorder that's slow to start can still put right.
    private var failureIsFinal = false
    /// When Oatcake began launching the recorder, which its quarter of a minute to get going counts
    /// from: `open` included, so a launch that hangs ends as a recorder that never answers does.
    private var launchedAt = Date()
    /// Since when the microphone, and the call audio, have had nothing in them; nil while there's sound.
    var micQuietSince: Date?
    var callQuietSince: Date?
    /// When the recording will stop by itself because the call seems to have ended, once it has said so.
    var stoppingAt: Date?
    /// Pause or Resume has been chosen and the recorder hasn't said yet that it has.
    private(set) var pauseAsk: PauseAsk?
    /// The recording whose pause for a sleep has been said in a notification (followSleep): once for
    /// each such pause and once more when the Mac wakes, and taken back when the recording carries on
    /// or ends.
    @ObservationIgnored private var saidSleptFor: String?
    /// The Mac woke: the pause is said again with the next status that still has it. Apart from
    /// `saidSleptFor`, which is kept so the notification already there can be taken back.
    @ObservationIgnored private var sayAgainAfterWake = false
    /// Why the notes typed during the call couldn't be saved, until a save works.
    var liveNotesError: String?
    /// Notes typed during each call, kept here so leaving the live view and coming back keeps them.
    var liveNotes: [String: [LiveLine]] = [:]
    /// The recording notice has been copied during this call, or the line asking for it dismissed
    /// (RecordingNoticePrompt). Read from the recording, so a call picked up again doesn't ask again.
    private(set) var noticeAnswered = false

    /// Recorders running now, by recording ID.
    private var active: [String: Recording] = [:]
    /// Calendar events recorded since launch, by recording ID, kept after their recordings are saved
    /// and tidied away. A recording thrown away with nothing in it (Cancel, Close, or a new call taking
    /// its place) wasn't a recording of its event, which can be recorded again; one of the same event
    /// kept earlier still counts.
    private var recordedEvents: [String: String] = [:]
    private var liveHelper: ChildProcess.Handle?
    /// The recording whose live transcript helper is running or on its way up. A second helper for the
    /// same recording would say every line again.
    private var liveTranscriptFor: String?
    /// The helper running now, and whether it names voices: one told to stop may still say a line or two.
    private var liveRun: UUID?
    private var liveRunNamesVoices = false
    /// The call a calling app is on, whether it has been answered (offered, or counted down to), and
    /// the countdown to recording it.
    private var noticedCall = NoticedCall() {
        didSet {
            // The menu bar shows a countdown while there is one, however it started or ended. Once the
            // change in hand is done: a countdown that has run out is followed straight away by its
            // recording, which the item shows next, without going back to what it showed before in between.
            if noticedCall.countingDown != oldValue.countingDown { Task { updateMenuBar() } }
        }
    }
    /// What the menu bar shows during the countdown: when it ends, and the call it's for.
    private var countdownShown: MenuBarContent?
    /// The countdown started while a calendar was still being fetched: the event it names can still change.
    private var countdownAwaitsCalendar = false
    /// "On a call?" is up, to be taken back once the call is over or a recording starts.
    private var offerUp = false
    /// Whether the recording in progress has had a calling app on the microphone, and since when it
    /// has had neither that nor any call audio.
    private var callSeen = false
    private var callOverSince: Date?
    /// Whether a calling app has the microphone right now, as of the last look.
    private var callOnMic = false
    /// Keep recording was chosen: this recording doesn't stop by itself any more.
    private var keepsRecording = false
    /// The recording being stopped or cancelled, so its recorder going is expected. Kept by ID: a new
    /// call can take the place of one whose recorder never started while Close is still putting that
    /// one away, and the new call isn't being ended.
    private var endingID: String?
    /// The call on the screen is being stopped or cancelled.
    private var endingLive: Bool { endingID != nil && endingID == live?.id }
    private var micSilence = MicSilence()
    private var callSilence = CallSilence()
    /// A look at the calling apps is under way: it's made off the main thread, and can take longer than the timer.
    private var checkingCall = false
    let menuBar = MenuBarItem()
    private var timers: [Timer] = []
    private var statusTimer: Timer?
    private var notesSaveTask: Task<Void, Never>?

    init(calendar: CalendarController, downloads: ModelDownloads) {
        self.calendar = calendar
        self.downloads = downloads
        // The Mac has woken: a recording its sleep paused is said again (followSleep), since the first
        // saying may have come as it went to sleep, with nobody there to see it.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sayAgainAfterWake = self?.saidSleptFor != nil }
        }
    }

    /// From launch on, every couple of seconds: is the recorder still there, and is there a call?
    func startChecks() {
        timers.append(Timer.common(every: 2) { _ in
            Task { @MainActor in
                self.checkRecorder()
                await self.checkCall()
            }
        })
    }

    /// The settings have changed: a recording in progress follows them straight away.
    func settingsChanged(_ saved: Config) {
        for rec in active.values { orLog(.calls, "Telling the recorder which microphone to use") { try Recordings.setMic(rec.dir, uid: saved.mic?.uid) } }
        // The live transcript follows its switch straight away, mid-call too.
        // (Not for a call that couldn't be recorded: there's nothing for it to transcribe.)
        if let live, recorderFailure == nil {
            if !saved.liveTranscript {
                stopLiveTranscript()
            } else if liveHelper == nil {
                startLiveTranscript(live)
            } else if saved.liveVoices != liveRunNamesVoices {
                // Naming voices takes a helper that has loaded the voice models, or frees their memory:
                // it starts again, and goes through the call so far.
                stopLiveTranscript()
                startLiveTranscript(live)
            }
            // Related meetings follow theirs too, while the live transcript they match is running.
            if !saved.relatedMeetings {
                stopRelated()
            } else if liveHelper != nil || liveTranscriptFor != nil {
                startRelated(live)
            }
        }
        // A countdown to recording a call was for the choice there was.
        if saved.callStart != .record { callOffCountdown() }
        updateMenuBar()
    }

    /// Opens the call's link, starts recording it, and brings Oatcake forward on the live notes.
    func startFromEvent(_ event: CalendarEvent) {
        if let link = event.callLink, let url = URL(string: link) { NSWorkspace.shared.open(url) }
        // Already recording: go back to that recording rather than start a second. (A call whose
        // recorder never started isn't recording: this one takes its place.)
        if !isRecording {
            do {
                let folder = try folderForEvent(event)
                try startRecording(title: event.title, folder: folder, options: startOptions(event))
            } catch {
                // Said in Oatcake's window and as a notification: the call's own window is in front by now,
                // and an alert would sit behind it while the call went unrecorded.
                showWindow()
                toast(error.localizedDescription, isError: true)
                Reminders.say("Oatcake couldn’t start recording", error.localizedDescription, id: "start-failed")
                return
            }
        }
        // After the browser has opened the call, so Oatcake ends up in front for the notes.
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            showWindow()
            selection = .live
        }
    }

    // MARK: - Recording

    /// A recording started straight from a calendar event carries the event, any prep notes written
    /// for it on New recording, who else is invited, and the summary template and category that screen
    /// would have suggested: nobody is shown them to choose, so they're the ones its last meeting had.
    private func startOptions(_ event: CalendarEvent) -> Recordings.StartOptions {
        let names = app.gravatarNames()
        let others = otherAttendees(event, myName: config.myName, names: names)
        // Prep that can't be read stays where it is: the call is recorded without it, rather than not at all.
        return .init(eventId: event.id, series: event.seriesId, prep: (try? PrepNotes.load(event.id)) ?? [],
                     attendees: others.map { attendeeName($0, names: names) }, attendeeEmails: attendeeEmails(others, among: event.attendees, names: names, voices: app.voices()),
                     summaryTemplate: summaryTemplateForEvent(event), category: categoryForEvent(event), calendarIDs: calendar.sourceIDs(for: event))
    }

    /// The link to the call being recorded, when it was started from a calendar event that has one.
    var liveCallLink: URL? {
        guard let id = live?.eventId, let link = calendar.rawEvents.first(where: { $0.id == id })?.callLink else { return nil }
        return URL(string: link)
    }

    /// The call's screen asks you to let everyone know it's being recorded (RecordingNoticePrompt).
    var asksForNotice: Bool {
        live != nil && RecordingNoticePrompt.shows(answered: noticeAnswered, state: state, failed: recorderFailure != nil)
    }

    /// The recording notice was copied during the call, from its screen or the Recording menu, or the
    /// line asking for it was dismissed: it isn't asked for again this call.
    func answerNotice() {
        guard let live, !noticeAnswered else { return }
        noticeAnswered = true
        // Not said if it can't be kept: the line would only come back if Oatcake reopened mid-call.
        try? RecordingNoticePrompt.answer(live.dir)
    }

    func startRecording(title: String, folder: String, options: Recordings.StartOptions) throws {
        // One call at a time: a second recorder would capture the same audio. A call whose recorder
        // never started isn't being recorded, though its screen is up: the new one takes its place, as
        // if it had been closed (unless Close is already doing that). Its notes, typed or written
        // beforehand (as saved, if its screen was never opened), go to the top of the new call's as
        // notes written beforehand, under a line naming it, rather than with its folder. They go back
        // to it if it's kept after all (replace).
        guard !isRecording else { throw OatcakeError("Oatcake is already recording a call. Stop it first.") }
        let failed = recorderFailure != nil && !endingLive ? live : nil
        let moved = failed.map { notesFromUnrecordedCall(title: $0.title, notes: liveNotes[$0.id]?.map(\.text) ?? Recordings.loadNotes($0.id).map(\.text)) } ?? []
        var start = options
        start.prep += moved
        let (rec, socket) = try Recordings.start(title: title, folder: folder, micUid: config.mic?.uid, options: start)
        if let failed { replace(failed, by: rec.id, moved: moved) }
        withdrawOffer()
        active[rec.id] = rec
        if let eventId = options.eventId { recordedEvents[rec.id] = eventId }
        // The prep is in the call's notes now.
        if !options.prep.isEmpty { orLog(.files, "Clearing prep notes that are in the call now") { try PrepNotes.save(options.eventId, []) } }
        goLive(rec)
        launch(rec, socket: socket)
    }

    /// Starts the recorder without holding up the window: `open` can take a while. If it can't be
    /// started, the live screen says so as for a recorder that never got going.
    private func launch(_ rec: Recording, socket: String) {
        // Its quarter of a minute starts now, not once `open` has returned: one that hangs is a recorder
        // that never answered (RecorderCheck), not "Starting…" for as long as it hangs.
        launchedAt = Date()
        Task {
            do {
                try await Recordings.launchRecorder(rec, socket: socket)
            } catch {
                guard live?.id == rec.id, !endingLive else { return }
                recorderFailure = error.localizedDescription
                failureIsFinal = true
                stopLiveTranscript()
                updateMenuBar()
                Reminders.say("Oatcake couldn’t start recording", error.localizedDescription, id: "recorder-failed")
            }
        }
    }

    private func goLive(_ rec: Recording) {
        live = rec
        status = RecorderStatus(state: .starting)
        launchedAt = Date()
        selection = .live
        callSeen = false
        callOverSince = nil
        resetLiveState()
        noticeAnswered = RecordingNoticePrompt.answered(rec.dir)
        statusTimer?.invalidate()
        statusTimer = Timer.common(every: 0.5) { _ in
            Task { @MainActor in
                guard let live = self.live else { return }
                self.status = Recordings.status(live)
                self.followStart()
                self.followPause()
                self.followSleep()
                self.trackSilence()
                self.updateMenuBar()
            }
        }
        startLiveTranscript(rec)
        updateMenuBar()
        // The language model is fetched while the first call is recorded, to be there when it ends.
        // Not when Ollama's identical copy will do, which is looked at in a task: the first look reads
        // all of it, and the recording shouldn't wait for that.
        if let chosenModel = downloads.chosenModel {
            Task { if !(await LocalModels.isReady(chosenModel)) { downloads.downloadModel(chosenModel) } }
        }
    }

    /// Recordings left from an earlier run: a recorder still going is picked up again; a dead one is finished off.
    func resumeRecordings() {
        for rec in Recordings.list() where rec.state == .recording {
            if Recordings.isRunning(rec) {
                // This copy of Oatcake is the one looking after it now.
                Recordings.adopt(rec)
                active[rec.id] = rec
                goLive(rec)
            } else {
                Recordings.finishInterrupted(rec)
            }
        }
    }

    /// Asks the recorder to finish and waits for its meta.json; keeps whatever audio it captured if it
    /// had already stopped. A recorder that hasn't finished within five seconds (stuck on an audio
    /// device, say) is stopped outright, so the recording always goes on to be processed.
    private func stopRecorder(_ rec: Recording) async {
        let finished = { FileManager.default.fileExists(atPath: rec.dir.appendingPathComponent(RecorderFile.meta).path) }
        // A recorder that's only just coming up has no process to stop yet. Left alone it would start
        // afterwards and record with nobody watching, so from now on it's told no when it asks (it
        // asks before it records). One that has already asked is given a moment to appear, so that
        // it can be stopped like any other. A recorder that has been and gone isn't waited for.
        if !finished(), !Recordings.isRunning(rec) {
            Recordings.cancelStart(rec)
            if Recordings.status(rec).state == .starting {
                for _ in 0..<30 where !finished() && !Recordings.isRunning(rec) {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        Recordings.stop(rec)
        // Until it has gone, not only until meta.json is there: it writes that before stopping its
        // devices, which is what can hang.
        for _ in 0..<50 where Recordings.isRunning(rec) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if Recordings.isRunning(rec) {
            logFailure(.calls, "Stopping the recorder: it didn't when it was asked to, so it was made to")
            Recordings.kill(rec)
            for _ in 0..<10 where Recordings.isRunning(rec) {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        Recordings.finishInterrupted(rec)
        active.removeValue(forKey: rec.id)
    }

    private func endLive() {
        if let liveQuestion { app.withdraw(liveQuestion) }
        liveQuestion = nil
        stopLiveTranscript()
        if let live { Reminders.withdrawRecordingStarted(live.id) }
        if let saidSleptFor { Reminders.withdrawPausedBySleep(saidSleptFor) }
        saidSleptFor = nil
        sayAgainAfterWake = false
        live = nil
        statusTimer?.invalidate()
        statusTimer = nil
        status = RecorderStatus(state: .starting)
        resetLiveState()
        updateMenuBar()
    }

    /// What's only true of one recording: a new one starts without it, and it goes when one ends.
    private func resetLiveState() {
        related = RelatedCards()
        recorderFailure = nil
        failureIsFinal = false
        liveNotesError = nil
        micQuietSince = nil
        callQuietSince = nil
        micSilence = MicSilence()
        callSilence = CallSilence()
        pauseAsk = nil
        keepsRecording = false
        noticeAnswered = false
        withdrawStopWarning()
    }

    /// The call is over: on to processing it. If you were on its notes you go to its progress;
    /// anywhere else, you stay there.
    private func liveEnded(_ rec: Recording, watching: Bool) {
        endLive()
        ended(rec)
        if watching || selection == .live { selection = .job(rec.id) }
        refresh()
    }

    /**
     * Every couple of seconds while a call is live: is the recorder still there? It stops by itself
     * when the disk fills or Oatcake has been gone a while, it can crash, and it can fail to start
     * (no microphone permission). Each of those is said, in Oatcake and as a notification, because
     * you're probably looking at the call and not at Oatcake. Which of them it is, if any, is
     * RecorderCheck's to say.
     */
    private func checkRecorder() {
        guard let rec = live, !endingLive else { return }
        let failure: RecorderCheck.Failure = recorderFailure == nil ? .none : failureIsFinal ? .final : .unheard
        guard let step = RecorderCheck.look(failure: failure, launchedAt: launchedAt, seen: RecorderCheck.Seen(rec), at: Date()) else { return }
        switch step {
        case .startedAfterAll:
            recorderFailure = nil
            startLiveTranscript(rec)
            updateMenuBar()
            // In place of the notification that said it couldn't.
            Reminders.say("Oatcake is recording after all", "Recording took a while to start. “\(rec.title)” is being recorded.", id: "recorder-failed")
        case .failedAfterAll(let reason):
            logFailure(.calls, "Recording: the recorder didn't start")
            recorderFailure = reason ?? couldntStart
            failureIsFinal = true
        case .stoppedByItself, .stoppedPartWay:
            logFailure(.calls, "Recording: the recorder stopped by itself")
            let watching = selection == .live
            let notesError = saveLiveNotes(rec.id)
            // One taken for not having started was late, and has been and gone: this takes the place of
            // the notification that said it couldn't start.
            let id = recorderFailure == nil ? "recorder-stopped" : "recorder-failed"
            // Without a meta.json it went mid-recording: one is written from the audio that's there.
            Recordings.finishInterrupted(rec)
            active.removeValue(forKey: rec.id)
            liveEnded(rec, watching: watching)
            switch step {
            case .stoppedByItself(let reason):
                Reminders.say("Recording stopped", reason ?? "Recording stopped by itself. Oatcake is transcribing what was recorded of “\(rec.title)”.", id: id)
                sayEnded("Recording stopped", notesError: notesError)
            case .stoppedPartWay(let reason):
                Reminders.say("Recording stopped unexpectedly",
                              reason ?? "Recording stopped part-way through “\(rec.title)”. What was recorded is being transcribed. Start recording again to carry on with the call.",
                              id: id)
                sayEnded("Recording stopped unexpectedly", notesError: notesError)
            default:
                break
            }
        case .didNotStart(let reason, let final):
            logFailure(.calls, "Recording: the recorder didn't start")
            let why = reason ?? couldntStart
            recorderFailure = why
            failureIsFinal = final
            stopLiveTranscript()
            updateMenuBar()
            Reminders.say("Oatcake couldn’t start recording", why, id: "recorder-failed")
        }
    }

    /// Silence: after half a minute of it the live screen says so, for as long as it lasts, and
    /// there's a notification: for the call audio once for each quiet spell, for the microphone
    /// once a recording and once more after a change of microphone (MicSilence says why). A paused
    /// recording hears nothing, which isn't silence: nothing is said while it's paused, and the half
    /// minutes start again at Resume (MicSilence and CallSilence).
    private func trackSilence() {
        guard status.state == .recording, recorderFailure == nil else { return }
        let now = Date()
        let sayMic = micSilence.look(device: status.micDevice?.uid, quiet: (status.micLevel ?? 0) < 0.001, paused: pausedOrPausing, at: now)
        // Only while a calling app has the microphone: dictating notes on your own, there is no call audio to miss.
        let sayCall = callSilence.look(quiet: callAudioQuiet, paused: pausedOrPausing, callOnMic: callOnMic, at: now)
        if micSilence.since != micQuietSince { micQuietSince = micSilence.since }
        if callSilence.since != callQuietSince { callQuietSince = callSilence.since }
        if sayMic {
            Reminders.say("Your microphone has been silent for 30 seconds", "Check it isn’t muted, or pick another microphone in Oatcake.", id: "mic-quiet")
        }
        if sayCall {
            Reminders.say("No call audio for 30 seconds",
                          "If people are talking, allow Oatcake in System Settings › Privacy & Security › Screen & System Audio Recording.", id: "call-quiet")
        }
    }

    /// No call audio right now. Oatcake's own notification sounds come out of the Mac like any other
    /// sound and are recorded as call audio, so for a few seconds after one, what's heard isn't taken
    /// for the call: otherwise the warning that recording is about to stop would call itself off,
    /// and the notice that the call is silent would end the silence it reports.
    private var callAudioQuiet: Bool {
        (status.systemLevel ?? 0) < 0.001 || Date().timeIntervalSince(Reminders.lastSound) < 6
    }

    /// Said when nothing could be recorded, unless the recorder said why. Not a guess at permissions:
    /// a recorder that's refused the microphone says so itself, so one that says nothing crashed or
    /// never got going.
    private var couldntStart: String {
        "The recorder stopped, or never got going, before it started recording. Start recording again to try once more."
    }

    // MARK: - Pausing

    /// Paused, or asked to: nothing that speaks up about quiet, or stops a recording for it, does so now.
    private var pausedOrPausing: Bool { paused || pauseAsk?.paused == true }

    /// Several people are on the microphone, or not: someone has walked in, say. Kept in the recording
    /// for the analysis after the call; the live transcript stops putting your name on its lines.
    func setSeveralOnMic(_ on: Bool) {
        guard let rec = live else { return }
        do {
            try Recordings.setSeveralOnMic(rec.dir, on)
            live?.severalOnMic = on ? true : nil
            active[rec.id]?.severalOnMic = on ? true : nil
        } catch {
            toast("Couldn’t save that change to the microphone: \(error.localizedDescription)", isError: true)
        }
    }

    /// Pause and Resume are offered once audio is arriving, as Stop is.
    var canPause: Bool { live != nil && started && !endingLive }

    /// Pause, or Resume: the recorder is asked through its folder, as for a change of microphone, and
    /// what Oatcake shows follows what the recorder then says it's doing (followPause).
    func setPaused(_ paused: Bool) {
        guard let live, canPause, pauseAsk == nil, paused != self.paused else { return }
        do {
            try Recordings.setPaused(live.dir, paused)
            pauseAsk = PauseAsk(paused: paused, at: Date())
            // The menu bar's Pause says it's on its way now, not at the next status.
            updateMenuBar()
            if paused {
                // A paused recording isn't stopped for being quiet: a stop that was on its way is called off.
                callOverSince = nil
                withdrawStopWarning()
            }
        } catch {
            toast("Couldn’t \(paused ? "pause" : "resume") the recording: \(error.localizedDescription)", isError: true)
        }
    }

    /// With each status: has the recorder done what was asked? One that hasn't after five seconds
    /// isn't going to. That's said, and the request is taken back, so it can't pause or resume later
    /// with nobody expecting it.
    private func followPause() {
        guard let live, let ask = pauseAsk else { return }
        switch ask.outcome(status, now: Date()) {
        case .waiting:
            break
        case .done:
            pauseAsk = nil
        case .ignored:
            pauseAsk = nil
            logFailure(.calls, "Pausing or resuming: the recorder didn't when it was asked to")
            try? Recordings.setPaused(live.dir, paused)
            toast(ask.paused ? "Oatcake couldn’t pause the recording. It’s still recording." : "Oatcake couldn’t resume the recording. It’s still paused.", isError: true)
        }
    }

    /// With each status: the Mac slept, which paused the recording (the recorder does that itself, and
    /// says so), and it stays paused now the Mac is awake. That's said once, in a notification with
    /// Resume, since the call may be carrying on with nothing recorded; it's taken back when the
    /// recording carries on. A pause you chose yourself isn't one of these, asleep or not.
    private func followSleep() {
        guard let live else { return }
        let slept = status.paused == true && status.pausedBySleep == true
        if slept, saidSleptFor != live.id || sayAgainAfterWake {
            saidSleptFor = live.id
            sayAgainAfterWake = false
            Reminders.pausedBySleep(live.title, recording: live.id)
        } else if !slept, let said = saidSleptFor {
            saidSleptFor = nil
            sayAgainAfterWake = false
            Reminders.withdrawPausedBySleep(said)
        }
    }

    /// Resume, pressed on the notification that said a sleep had paused this recording.
    func resumeFromNotification(_ id: String) {
        guard let live, live.id == id else { return }
        setPaused(false)
    }

    /// Stop, on the call's screen, in the Recording menu or in the menu bar item: asks first. Until
    /// audio has arrived it's Cancel, as on the call's screen and its notification: nothing has been
    /// recorded to keep, and stopping would send the call on to be transcribed with nothing in it.
    /// (Only the menu bar item offers Stop then.)
    func confirmStop() {
        if let live, recorderFailure != nil || state == .starting { return cancelRecording(hasNotes: hasNotes(live.id)) }
        ask(stopQuestion())
    }

    /// "Stop recording?". `startedSince`: it takes the place of "Cancel recording?" (followStart),
    /// and says first what has changed since that was asked.
    private func stopQuestion(startedSince: Bool = false) -> Confirmation {
        // More can be recorded once it's saved, from the meeting's menu, as this may be doing already.
        let carriesOn = live?.carriesOn != nil
        let text = carriesOn ? "Oatcake will transcribe this part of the call, ask you to check who’s who, and add it to the end of its meeting."
            : "Oatcake will transcribe the call and ask you to check who’s who. To record more of it later, choose Carry On Recording from its meeting’s menu."
        return Confirmation(title: "Stop recording?", text: (startedSince ? "Recording has started. " : "") + text,
                            ok: "Stop recording", cancel: "Keep recording", destructive: false) { [self] in await stopLive() }
    }

    /// A question about the call being recorded. If the recording ends some other way while it's
    /// still up (the recorder stops by itself, the call ends), the question goes with it. `toCancel`:
    /// it's "Cancel recording?", which "Stop recording?" takes the place of when audio arrives (followStart).
    private func ask(_ question: Confirmation, toCancel: Bool = false) {
        // One at a time: a second, queued behind the first, would replace it here, and the first would
        // then stay up after the call had ended.
        if let liveQuestion, app.isAsking(liveQuestion) { return }
        liveQuestion = question.id
        asksToCancel = toCancel
        app.confirm(question)
    }

    /// With each status: audio has arrived while "Cancel recording?" was still up (the recorder got
    /// going while it waited for an answer, or one taken for not having started turned up). Nothing
    /// having been recorded is no longer so, and left up, the question would sit over a call that
    /// was being recorded as if it weren't. "Stop recording?" takes its place, saying that recording
    /// has started: whoever asked wanted the call ended, and a note that goes after a moment could
    /// be missed, with the call recorded from then on.
    private func followStart() {
        guard started, asksToCancel, let asked = liveQuestion, app.isAsking(asked) else { return }
        // Asked before the other is taken back, so that it waits behind it and is shown once that
        // one's alert has gone (AppModel.endConfirmation).
        let question = stopQuestion(startedSince: true)
        app.confirm(question)
        app.withdraw(asked)
        liveQuestion = question.id
        asksToCancel = false
    }

    /// Stops the call being recorded and starts processing it. If you're on its notes you go to its
    /// progress; anywhere else, you stay there. `saying`: the note to show once it has stopped. False
    /// when there was nothing for it to stop: no call, or one that something else is already ending.
    @discardableResult
    func stopLive(saying: String? = nil) async -> Bool {
        guard let rec = live, !endingLive else { return false }
        endingID = rec.id
        defer { if endingID == rec.id { endingID = nil } }
        let watching = selection == .live
        let notesError = saveLiveNotes(rec.id)
        await stopRecorder(rec)
        liveEnded(rec, watching: watching)
        sayEnded(saying, notesError: notesError)
        return true
    }

    /// The note at the bottom of the window once a recording has ended: `text`, unless the notes typed
    /// during it couldn't be saved. That's said in its place, as an error that stays until it's
    /// clicked: the call's screen, whose band said so, has gone, and the notes are in its meeting only
    /// if they're on disk.
    private func sayEnded(_ text: String?, notesError: String?) {
        if let notesError {
            toast("Recording stopped, but the notes you typed during the call couldn’t be saved, so its meeting won’t have them. \(notesError)", isError: true)
        } else if let text {
            toast(text)
        }
    }

    /// Cancel before any audio arrived (or Close, when the recorder never started): stop the recorder
    /// and throw the recording away. Unless audio turned up after all (keepIfRecorded): then the call
    /// ends as one whose recorder stopped by itself does.
    func cancelRecording(hasNotes: Bool) {
        let cancel = { [self] in
            guard let rec = live, !endingLive else { return }
            endingID = rec.id
            defer { if endingID == rec.id { endingID = nil } }
            let watching = selection == .live
            await stopRecorder(rec)
            if keepIfRecorded(rec, watching: watching) { return }
            // The call is over here whether or not its folder could be deleted: left "live" with its
            // recorder gone, it would be announced a moment later as a recording that had stopped.
            let discarded = Result { try Recordings.discard(rec.id) }
            liveNotes.removeValue(forKey: rec.id)
            recordedEvents.removeValue(forKey: rec.id)
            // Unless a call started meanwhile has taken its place (startRecording): the screen is that call's.
            if live?.id == rec.id {
                endLive()
                // Only from its screen, if you're still on it: its screen would be empty now. Anywhere you've
                // gone since (or were already, cancelling from the notification or the menu bar) stays.
                if selection == .live { app.showFolder() }
            }
            refresh()
            try discarded.get()
            toast("Recording cancelled")
        }
        if !hasNotes {
            Task { do { try await cancel() } catch { toast(error.localizedDescription, isError: true) } }
            return
        }
        ask(Confirmation(title: "Cancel recording?",
                                    text: "Nothing has been recorded yet. The notes you’ve typed for it will be deleted.",
                                    ok: "Cancel recording", cancel: "Keep waiting", action: cancel), toCancel: true)
    }

    /**
     * A new call, `newID`, takes the place of `rec`, the call on the screen whose recorder never
     * started: it's put away as Close would, without asking about its notes (the new call has them,
     * `moved`). Its screen goes now; its recorder is stopped (one still on its way is told no) and its
     * folder thrown away a moment later, unless audio turned up in it after all (keepIfRecorded). Then
     * it's kept and transcribed with its notes, and they leave the new call's: they went there before
     * stopping its recorder could say whether anything had been recorded, which takes a few seconds.
     */
    private func replace(_ rec: Recording, by newID: String, moved: [String]) {
        endLive()
        Task {
            await stopRecorder(rec)
            // Its notes as typed are kept until now, for keepIfRecorded to save with it.
            if keepIfRecorded(rec, watching: false) {
                takeBack(moved, from: newID)
                return
            }
            liveNotes.removeValue(forKey: rec.id)
            orLog(.calls, "Deleting a call that wasn't recorded") { try Recordings.discard(rec.id) }
            recordedEvents.removeValue(forKey: rec.id)
            refresh()
        }
    }

    /// Notes moved to the call `id` from one that was kept after all (replace) are taken out of its
    /// notes: they're with that one. Only as they were moved (findMovedNotes): once you've changed
    /// them there, they stay.
    private func takeBack(_ moved: [String], from id: String) {
        // A call that has ended meanwhile keeps them: its notes have gone to processing as they were.
        guard !moved.isEmpty, live?.id == id else { return }
        if let lines = liveNotes[id] {
            guard let range = findMovedNotes(moved, in: lines.map { ($0.text, $0.prep) }) else { return }
            liveNotes[id]?.removeSubrange(range)
            saveLiveNotes(id)
        } else {
            // Its screen hasn't read them yet: they're only on disk.
            var notes = Recordings.loadNotes(id)
            guard let range = findMovedNotes(moved, in: notes.map { ($0.text, $0.at == nil) }) else { return }
            notes.removeSubrange(range)
            do { try Recordings.saveNotes(id, notes) } catch { liveNotesError = error.localizedDescription }
        }
    }

    /**
     * A call being put away unrecorded (Cancel, Close, or a new call taking its place), once its
     * recorder has been stopped: has audio turned up in its folder after all (a recorder that was late,
     * or the first audio arriving as Cancel was chosen)? Audio is never thrown away without the question
     * Stop asks, so then it's kept and transcribed, with the notes typed for it, as a recording whose
     * recorder stopped by itself is (stopRecorder has written its meta.json from the audio that's
     * there). True when it was kept; false when the folder can go.
     */
    private func keepIfRecorded(_ rec: Recording, watching: Bool) -> Bool {
        guard Recordings.hasAudio(rec) else { return false }
        let notesError = saveLiveNotes(rec.id)
        if live?.id == rec.id {
            liveEnded(rec, watching: watching)
        } else {
            ended(rec)
            refresh()
        }
        sayEnded("Some of “\(rec.title)” was recorded after all, so it’s being transcribed", notesError: notesError)
        return true
    }

    /// Never leave the recorder (or the language model) running behind a closed app.
    func stopAllRecorders() {
        if let live { saveLiveNotes(live.id) }
        stopLiveTranscript()
        for rec in active.values {
            Reminders.withdrawRecordingStarted(rec.id)
            Reminders.withdrawPausedBySleep(rec.id)
            // One that hasn't got going yet is told no when it asks, rather than left to start after Oatcake has gone.
            if !Recordings.isRunning(rec) { Recordings.cancelStart(rec) }
            Recordings.stop(rec)
            // A call that couldn't be recorded is thrown away, as Close would: the one on the screen, or
            // one a new call has just taken the place of (replace: the only recording Oatcake looks after
            // that isn't on the screen). Left behind, its empty folder would come back at the next launch
            // as a recording to process. Not one with audio after all: the next launch processes that.
            let couldntBeRecorded = rec.id == live?.id ? recorderFailure != nil : true
            if couldntBeRecorded, !Recordings.hasAudio(rec) { orLog(.calls, "Deleting a call that wasn't recorded") { try Recordings.discard(rec.id) } }
        }
        if stoppingAt != nil { Reminders.withdrawStopWarning() }
        ModelServer.stopLeftover()
        ModelServer.stopLeftover(name: ModelServer.embeddingName)
        if !active.isEmpty { Reminders.waitUntilWithdrawn() }
    }

    /// A call that couldn't be recorded isn't one that's being recorded: it holds up nothing.
    var isRecording: Bool { !active.isEmpty && recorderFailure == nil }

    /// The recordings whose recorders this copy of Oatcake is looking after (or starting) now.
    var activeIDs: Set<String> { Set(active.keys) }

    /// Writes the notes typed during a call. Returns why they couldn't be, when they couldn't.
    @discardableResult
    func saveLiveNotes(_ id: String) -> String? {
        guard let lines = liveNotes[id] else { return nil }
        do {
            try Recordings.saveNotes(id, lines.filter { !$0.text.trimmed.isEmpty }.map { Note(at: $0.prep ? nil : $0.at ?? 0, text: $0.text.trimmed) })
            if live?.id == id, liveNotesError != nil { liveNotesError = nil }
            return nil
        } catch {
            // Said on the live screen until a save works: notes that aren't on disk are lost if Oatcake goes.
            // Not for each keystroke that couldn't be.
            if liveNotesError == nil { logFailure(.calls, "Saving the notes typed during a call", error) }
            if live?.id == id { liveNotesError = error.localizedDescription }
            return error.localizedDescription
        }
    }

    /// Whether throwing the call `id` away would delete notes, whether or not its screen has read
    /// them (Recordings.hasNotes): asked before every way of throwing it away.
    func hasNotes(_ id: String) -> Bool { Recordings.hasNotes(id, typed: liveNotes[id]?.map(\.text)) }

    /// Saved 600 ms after the last keystroke.
    func liveNotesChanged(_ id: String) {
        notesSaveTask?.cancel()
        notesSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { saveLiveNotes(id) }
        }
    }

    // MARK: - Calls

    /// Every couple of seconds: is a calling app using the microphone? A call that starts while
    /// nothing is being recorded gets an offer to record it, or is recorded unless you say no, as
    /// Settings › General says (NoticedCall, Config.answer). A recording that has had a calling
    /// app on the microphone, once that app has let go and the call audio has been quiet for a
    /// quarter of a minute, says the call seems to have ended and stops half a minute after that,
    /// unless you choose Keep recording or the call comes back. Music still playing, or a call
    /// you're only muted on, keeps it going. CallCheck decides; this carries it out.
    private func checkCall() async {
        guard config.callStart != .off || live != nil, !checkingCall else { return }
        // Off the main thread: it asks Core Audio about every process on the Mac.
        checkingCall = true
        let apps = await offTaskThreads { CallDetector.appsOnCall() }
        checkingCall = false
        callOnMic = !apps.isEmpty
        let now = Date()
        nameCountdown(at: now)
        var check = CallCheck(noticed: noticedCall, callSeen: callSeen, overSince: callOverSince, stoppingAt: stoppingAt)
        let effects = check.look(CallCheck.Seen(apps: apps, recording: live != nil, recorder: status.state, recorderFailed: recorderFailure != nil,
                                                paused: pausedOrPausing, callAudioQuiet: callAudioQuiet, autoStop: config.autoStop,
                                                keepsRecording: keepsRecording), at: now)
        // Kept before anything is done: starting a recording starts some of them afresh, and a
        // countdown is started on the call as it now stands. Each is set only when it has changed, as
        // stoppingAt always was, so the call's screen isn't drawn again for nothing.
        noticedCall = check.noticed
        if callSeen != check.callSeen { callSeen = check.callSeen }
        if callOverSince != check.overSince { callOverSince = check.overSince }
        if stoppingAt != check.stoppingAt { stoppingAt = check.stoppingAt }
        for effect in effects {
            switch effect {
            case .withdrawCountdown: Reminders.withdrawCountdown()
            case .withdrawOffer: withdrawOffer()
            // Not withdrawStopWarning(): stoppingAt is cleared already, and it would take nothing back.
            case .withdrawStopWarning: Reminders.withdrawStopWarning()
            case .warnOfStop: Reminders.warnOfStop()
            case .stop: callEnded()
            case .record(let app): recordNoticedCall(app: app)
            case .answer(let app):
                let waiting = noticedCall.waits(forCalendar: calendar.isAwaitingFetch, at: now)
                switch config.answer(toCallAt: now, events: calendar.rawEvents, recorded: recordedEventIDs, waiting: waiting) {
                case .record: await countDown(app: app, waiting: waiting)
                case .offer: offer(app: app)
                case .off: break
                case nil: noticedCall.answerLater()
                }
            }
        }
    }

    /**
     * Settings › General › When a call starts › Record unless I say no: a notification says the call
     * will be recorded in a few seconds, with Don't record, the menu bar item counts the seconds
     * down with Don't Record in its menu, and the looks every couple of seconds record it once that
     * time is up (NoticedCall). Only if the notification would be seen (Reminders.canBeSeen): without
     * it nobody could say no, so the call is offered instead, which shows nothing either unless
     * notifications are allowed (the offer asks for them the first time, as it always has). `waiting`
     * for a calendar still being fetched, it doesn't name the call's event yet: the saved one may have moved.
     */
    private func countDown(app: String, waiting: Bool) async {
        guard await Reminders.canBeSeen() else { return waiting ? noticedCall.answerLater() : offer(app: app) }
        // A recording may have been started while that was being found out.
        guard !isRecording else { return }
        let now = Date()
        let event = waiting ? nil : noticedCallEvent?.title
        countdownAwaitsCalendar = calendar.isAwaitingFetch
        countdownShown = .countdown(endsAt: now.addingTimeInterval(NoticedCall.countdown), app: app, event: event)
        noticedCall.countDown(at: now)
        Reminders.countdown(app: app, event: event)
    }

    /// A countdown that started before a calendar's fetch was in: once it is, or has been waited for
    /// long enough, the menu bar names the call's event. The notification stays as it was: shown
    /// again, it would sound again and say ten seconds. The countdown isn't taken back, whatever the
    /// calendar now says: it has said the call will be recorded, and somebody may be counting on it.
    private func nameCountdown(at now: Date) {
        guard countdownAwaitsCalendar, noticedCall.countingDown, !noticedCall.waits(forCalendar: calendar.isAwaitingFetch, at: now),
              case .countdown(let endsAt, let app, _) = countdownShown else { return }
        countdownAwaitsCalendar = calendar.isAwaitingFetch
        countdownShown = .countdown(endsAt: endsAt, app: app, event: noticedCallEvent?.title)
        updateMenuBar()
    }

    /// Don't record, from the countdown's notification or the menu bar, or When a call starts changed
    /// while it was up: nothing is recorded or written, and the call isn't offered or counted down to again.
    func callOffCountdown() {
        guard noticedCall.countingDown else { return }
        noticedCall.callOff()
        Reminders.withdrawCountdown()
    }

    /// The call came back, or the warning has done its job: nothing is about to stop.
    private func withdrawStopWarning() {
        guard stoppingAt != nil else { return }
        stoppingAt = nil
        Reminders.withdrawStopWarning()
    }

    /// Keep recording, from the warning: this recording carries on until you stop it yourself.
    func keepRecording() {
        keepsRecording = true
        callOverSince = nil
        withdrawStopWarning()
    }

    /// The call has ended, as CallCheck tells: the warning has been taken back already.
    private func callEnded() {
        guard let rec = live else { return }
        Task {
            // Not if something else got there first (your own Stop, or the recorder going by itself).
            guard await stopLive(saying: "The call ended, so recording stopped") else { return }
            Reminders.stopped(rec.title)
        }
    }

    /// The calendar event a call Oatcake noticed by itself belongs to: the one happening now, unless it
    /// has been recorded already. Its call may have finished early and this be another one in its slot.
    /// A recording started from the event itself (New recording, Upcoming) isn't asked this.
    var noticedCallEvent: CalendarEvent? { calendar.currentEvent(unless: recordedEventIDs) }

    /// The calendar events recorded since launch, and those of the recordings still waiting to be saved.
    /// Not the event of the call on the screen whose recorder never started: nothing of it is being
    /// recorded, so a new call during it is counted down to and recorded under it, taking its place.
    private var recordedEventIDs: Set<String> {
        let unrecorded = recorderFailure != nil ? live?.id : nil
        return Set(recordedEvents.filter { $0.key != unrecorded }.values)
            .union(Recordings.list().filter { $0.id != unrecorded }.compactMap(\.eventId))
    }

    /// "On a call?", with Start recording, for a call nothing is recording.
    private func offer(app: String) {
        offerUp = true
        Reminders.offerRecording(app: app, event: noticedCallEvent)
    }

    /// "On a call?" is taken back from Notification Centre: its call is over, or a recording has started.
    private func withdrawOffer() {
        guard offerUp else { return }
        offerUp = false
        Reminders.withdrawCallOffer()
    }

    /// The call "On a call?" was about is over, as far as Oatcake can tell: its Start recording, pressed
    /// now, would record whatever is happening instead. Also true just after Oatcake opens, before it
    /// has looked: a press from an earlier run's notification can open it.
    var noticedCallIsOver: Bool { noticedCall.isOver(at: Date()) }

    /// From the "On a call?" notification: record it, under the calendar event happening now if there is one.
    func recordCall() {
        showWindow()
        guard !isRecording else { return selection = .live }
        do {
            try startNoticedCall()
        } catch {
            toast(error.localizedDescription, isError: true)
        }
    }

    /// The call Oatcake noticed, recorded under the calendar event happening now, in its folder, if
    /// there is one; otherwise as an untitled meeting at the top of the Meetings folder.
    private func startNoticedCall() throws {
        if let event = noticedCallEvent {
            let folder = try folderForEvent(event)
            try startRecording(title: event.title, folder: folder, options: startOptions(event))
        } else {
            try startRecording(title: "Untitled meeting", folder: "", options: .init())
        }
    }

    /**
     * The countdown has run out: the call is recorded as the "On a call?" notification's Start
     * recording would record it, but Oatcake stays behind the call. A notification says it's
     * recording, with Stop, in place of the countdown's; the call's screen asks you to let everyone
     * know, as it does however a recording starts.
     */
    private func recordNoticedCall(app: String) {
        do {
            try startNoticedCall()
        } catch {
            toast(error.localizedDescription, isError: true)
            Reminders.say("Oatcake couldn’t start recording", error.localizedDescription, id: "start-failed")
            return
        }
        guard let live else { return }
        // The call started this recording: it stops by itself when the call ends, even if the calling
        // app has let go before the next look.
        callSeen = true
        Reminders.recordingStarted(app: app, event: live.eventId != nil ? live.title : nil, recording: live.id)
    }

    /// Stop, on the notification that said a counted-down call was being recorded: what the call's
    /// screen offers, without the question its Stop asks (pressing it is the answer, and asking would
    /// bring Oatcake in front of the call). What was recorded is transcribed as after any Stop. Until
    /// audio has arrived it's Cancel there, and here: nothing has been recorded to keep. That one still
    /// asks first if notes have been typed for it, as they'd be deleted, and for that question the
    /// window does come forward (AppModel.stopFromNotification). A notification left from an earlier
    /// recording stops nothing.
    func stopFromNotification(_ id: String) {
        guard let live, live.id == id else { return }
        if recorderFailure != nil || state == .starting {
            cancelRecording(hasNotes: stopFromNotificationAsks(id))
        } else {
            Task { await stopLive() }
        }
    }

    /// Whether that Stop, pressed now, would ask before doing anything: nothing has been recorded,
    /// and the call has notes (prep notes too, read by its screen or not: hasNotes).
    func stopFromNotificationAsks(_ id: String) -> Bool {
        guard let live, live.id == id, recorderFailure != nil || state == .starting else { return false }
        return hasNotes(live.id)
    }

    // MARK: - Live transcript

    private func startLiveTranscript(_ rec: Recording) {
        // Asked for again while the helper is still on its way up (settings saved just after the call
        // started, say): one is enough.
        guard liveTranscriptFor != rec.id else { return }
        liveTranscript = LiveTranscript()
        liveState = .idle
        liveNames = LiveNames.load(rec.dir)
        guard config.liveTranscript, liveHelper == nil else { return }
        liveTranscriptFor = rec.id
        liveState = .starting
        let run = UUID()
        liveRun = run
        liveRunNamesVoices = config.liveVoices
        startRelated(rec)
        Task {
            // Settings › Models is fetching the speech models: this helper would fetch the same files
            // into the same folders beside it.
            if downloads.isFetchingSpeech {
                liveState = .at(.downloadingModels)
                await downloads.waitForSpeechDownload()
                guard liveRun == run else { return }
            }
            // Counted as fetching from here, not from its first line: Settings could start a download
            // beside it while it starts. Its first stage line corrects this.
            if SpeechModels.needsDownload(config.asrModel, jargon: config.jargon) { downloads.callFetchingSpeech("live \(rec.id)", true) }
            // Started without a SOCKS proxy that the speech models' download would misread (#391).
            let result = try? await ChildProcess.run(Bundle.main.executableURL!, [HelperMode.live, rec.dir.path],
                                                     environment: ShellEnvironment.speechModelEnvironment(), onStart: { process in
                Task { @MainActor in
                    // The call may have ended (or the switch been turned off) before the helper got going.
                    if self.live?.id == rec.id, self.liveTranscriptFor == rec.id, self.config.liveTranscript { self.liveHelper = process } else { process.terminate() }
                }
            }, onLine: { line in
                guard let event = try? JSONDecoder().decode(LiveEvent.self, from: Data(line.utf8)) else { return }
                Task { @MainActor in
                    guard self.live?.id == rec.id, self.liveRun == run else { return }
                    if let line = event.line { self.liveTranscript.add(line) }
                    for change in event.names ?? [] { self.liveTranscript.name(change.line, change.name) }
                    if let stage = event.stage {
                        self.liveState = .at(stage)
                        self.downloads.callFetchingSpeech("live \(rec.id)", stage == .downloadingModels)
                    }
                    if let error = event.error { self.liveState = .stopped(error) }
                }
            })
            // The helper went by itself while the call goes on (it crashed, or couldn't load the speech
            // models). The pane says so, in the helper's words if it said why (read from its output: its
            // last line may not have been shown yet), and saving Settings with the live transcript on
            // starts another.
            downloads.callFetchingSpeech("live \(rec.id)", false)
            guard liveRun == run else { return }
            liveHelper = nil
            liveTranscriptFor = nil
            liveRun = nil
            // With nothing more to read there's nothing more to look for, and search by meaning's server
            // would be kept running for it until the call ends.
            stopRelated()
            guard live?.id == rec.id, result?.status != 0 else { return }
            let why = (result?.stdout ?? "").split(separator: "\n").reversed()
                .compactMap { try? JSONDecoder().decode(LiveEvent.self, from: Data($0.utf8)) }.first { $0.error != nil }?.error
            // A helper that said why has logged it.
            if why == nil, let result { logFailure(.calls, "Transcribing a call as it's recorded: the helper stopped", exitStatus(result.status)) }
            liveState = .stopped(why ?? "it quit unexpectedly. To start it again, turn it off and on in Settings › General.")
        }
    }

    private func stopLiveTranscript() {
        liveHelper?.terminate()
        liveHelper = nil
        liveTranscriptFor = nil
        liveRun = nil
        stopRelated()
    }

    // MARK: - Related meetings

    /// Starts looking for meetings related to what's being said, every ten seconds, for as long as
    /// the call's live transcript runs (stopRelated).
    private func startRelated(_ rec: Recording) {
        guard config.relatedMeetings, config.liveTranscript, relatedLookout == nil, live?.id == rec.id else { return }
        let lookout = RelatedLookout()
        relatedLookout = lookout
        Task { await lookout.start { await self.lookForRelated(rec.id, lookout) } }
    }

    /// Stops looking, and lets go of search by meaning's server: with nothing else using it during
    /// the call, the next half-minute check stops it (MeaningIndexing). The cards shown stay.
    private func stopRelated() {
        guard let lookout = relatedLookout else { return }
        relatedLookout = nil
        Task { await lookout.end() }
    }

    /**
     * One look (RelatedCards.shouldLook says whether): at what was said in the last minute, for the
     * meeting it matches by its words that's close enough in meaning too (RelatedFinder). Not while
     * search by meaning's model isn't on this Mac, or no meeting has been read for it yet.
     */
    private func lookForRelated(_ id: String, _ lookout: RelatedLookout) async {
        guard let live, live.id == id, relatedLookout === lookout, recorderFailure == nil else { return }
        let now = status.elapsed ?? 0
        let window = relatedWindow(liveShown, at: now)
        guard related.shouldLook(window, at: now, paused: paused) else { return }
        let meaning = MeaningSearch.shared
        guard let (meetings, nodes) = relatedLibrary(), await meaning.isAvailable, await meaning.index.count > 0 else { return }
        let leftOut = relatedLeftOut(briefSources: briefSources(live), carriesOn: live.carriesOn, recording: live.id, among: nodes).union(related.offered)
        let finder = RelatedFinder(meetings: meetings, index: meaning.index, counted: lookout.counted, todos: config.todosEnabled,
                                   embed: { try await lookout.embed($0) })
        // Not one that was renamed, or went to the Trash, while it was looked for: it wouldn't open.
        guard let card = try? await finder.find(window, among: nodes, excluding: leftOut, at: now),
              self.live?.id == id, relatedLookout === lookout, relatedLibrary()?.nodes.contains(where: { $0.path == card.path }) == true else { return }
        related.show(card)
    }

    /// The card is dismissed: it goes, and its meeting isn't offered again this call.
    func dismissRelated(_ path: String) { related.dismiss(path) }

    /// The cards follow their meetings when they're renamed or moved (RelatedCards.moved), and what's
    /// in the Meetings folder each time it's read (RelatedCards.follow).
    func relatedMoved(_ remap: (String) -> String) { related.moved(remap) }
    func relatedFollow(_ tree: TreeNode, previous: TreeNode?) { if !related.shown.isEmpty { related.follow(tree, previous: previous) } }

    /// The call being recorded as far as it has got, for Ask: the live transcript as its pane shows
    /// it (none when it's turned off) and the notes as typed. Nil without a call, or for one that
    /// couldn't be recorded.
    func callSoFar() -> CallSoFar? {
        guard let live, recorderFailure == nil else { return nil }
        let notes = (liveNotes[live.id] ?? []).filter { !$0.text.trimmed.isEmpty }.map { Note(at: $0.prep ? nil : $0.at ?? 0, text: $0.text.trimmed) }
        return CallSoFar(recording: live.id, title: live.title, startedAt: live.startedAt, attendees: live.attendees ?? [],
                         elapsed: started ? status.elapsed ?? 0 : 0, lines: config.liveTranscript ? liveShown : nil,
                         severalOnMic: live.severalOnMic == true, notes: notes)
    }

    /// You've said who said a line of the live transcript (nil: you take it back). It's kept in the
    /// recording, where the helper follows it for the rest of the call and Who's who finds it after.
    func nameLiveLine(_ line: LiveTranscriptLine, as name: String?) {
        guard let live else { return }
        // Whatever was given for this line, also under the line it was before the transcript started again.
        var names = liveNames.filter { liveName(for: line, in: [$0]) == nil }
        if let name { names.append(LiveName(line: line, name: name)) }
        do {
            try LiveNames.save(names, in: live.dir)
            liveNames = names
            // Shown straight away; the helper names the lines that sound like it a moment later. A name
            // taken back stays until the helper has decided again.
            if let name { liveTranscript.name(line.id, name) }
        } catch {
            toast("Couldn’t keep that name: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Menu bar

    /// The menu bar shows the call being recorded, or starting to be (with Stop); otherwise the countdown to recording one
    /// (with Don't Record); otherwise, with a calendar connected and the setting on, the time until
    /// the next call; otherwise, with Run in the background on, just Oatcake's icon, so that Oatcake
    /// can be reopened with its window closed.
    func updateMenuBar() {
        // A call that couldn't be recorded isn't shown as one that is.
        if let live, recorderFailure == nil {
            if let shown = MenuBarContent.call(live.title, status, asking: pauseAsk != nil) { menuBar.show(shown) }
        } else if noticedCall.countingDown, let countdownShown {
            // Whatever the settings say about the item, as for a recording: it's a way to say no that a
            // Focus or a shared screen doesn't hold back, as they can the notification.
            menuBar.show(countdownShown)
        } else if config.menuBarNextCall && calendar.hasCalendars {
            let now = Date()
            menuBar.show(.upcoming(calendar.events.filter { !$0.allDay && $0.endDate > now }))
        } else if config.runInBackground {
            menuBar.show(.idle)
        } else {
            menuBar.hide()
        }
    }
}
