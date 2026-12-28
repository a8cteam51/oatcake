import OatcakeCore
import SwiftUI

/// The call in progress: points typed into the field at the bottom, each stamped with the time you
/// started typing it, stacking up above it with the newest at the bottom.
///
/// Its parts are views of their own, each reading only what it shows: the recorder's status changes
/// twice a second, the notes with every key, and the transcript with every line.
struct LiveView: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    @ViewState private var showTranscript = UserDefaults.standard.object(forKey: "liveTranscriptShown") as? Bool ?? true
    /// People Oatcake knows by voice, to say who said a line.
    @ViewState private var knownVoices: [String] = []
    @ViewState private var paneWidth: CGFloat = 900
    /// Where the field's time is, from the screen's leading edge, as laid out: the points start there
    /// too, so their times and words line up with the field's. The design's figure until then (the
    /// strip's edge, then the field's own).
    @ViewState private var notesInset: CGFloat = 36
    /// The notes' column, as laid out: the brief at its top takes no more than a third of it.
    @ViewState private var notesHeight: CGFloat = 600
    /// The line with the keyboard: the field, or one of the points above it.
    @FocusState private var focus: NoteFocus?
    /// As last laid out, to bring the recording's state and buttons along to the live transcript
    /// (titleRoom): where the transcript's column starts and where the title and the state are in the
    /// window, and how wide Transcript, Pause and each button that ends the call are. Each of those by
    /// itself: the one going away is measured once more as it goes, after the one replacing it.
    @ViewState private var transcriptStart: CGFloat = 0
    @ViewState private var titleFrame = CGRect.zero
    @ViewState private var stateFrame = CGRect.zero
    @ViewState private var toggleWidth: CGFloat = 0
    @ViewState private var pauseWidth: CGFloat = 0
    @ViewState private var endWidths: [EndButton: CGFloat] = [:]

    /// Too narrow for the strip's field, levels and microphone side by side, with room in the field for
    /// its "Type a point, then Return" (Ask's column open in a small window, say): the field gets a row
    /// of its own (LiveBar).
    private var narrow: Bool { paneWidth < 690 }

    /// Whether the live transcript has room beside the notes. While Ask's column is open and the call
    /// screen is narrow, it makes way, as the meeting list does beside a meeting, and comes back when
    /// Ask closes or the window is wider. (Measured against the strip's width, as the strip's own
    /// stacking is.)
    private var transcriptFits: Bool { !model.askShown || !narrow }

    /// The live transcript is beside the notes: it's on in Settings, not hidden, and has room.
    private var transcriptShown: Bool { showTranscript && model.config.liveTranscript && transcriptFits }

    /// Not the recorder's whole status, which changes twice a second: the clock reads that (LiveClock).
    private var state: RecorderStatus.State { model.recording.state }
    private var started: Bool { model.recording.started }

    /// What ends the call in the toolbar. Nothing has been recorded until audio arrives, so until then
    /// it's Cancel, not Stop. A recorder that never started has nothing to stop either: Close throws
    /// the recording away.
    private enum EndButton { case close, cancel, stop }
    private var endButton: EndButton { model.recording.recorderFailure != nil ? .close : state == .starting ? .cancel : .stop }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Each as wide as the column: from where the field starts to the live transcript, or to
                // the window's edge without it.
                VStack(alignment: .leading, spacing: 0) {
                    actions.padding(.trailing, 24).padding(.top, 16)
                    LiveBrief(rec: rec, inset: notesInset, most: notesHeight / 3)
                    LiveRelated(inset: notesInset)
                    LiveNotes(rec: rec, focus: $focus, inset: notesInset)
                    LiveMicWarning(inset: notesInset)
                    LiveDownloadLine(inset: notesInset)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notesHeight = $0 }
                if transcriptShown {
                    Divider()
                    LiveTranscriptPane(rec: rec, knownVoices: knownVoices).frame(width: sidePanelWidth(in: paneWidth))
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { transcriptStart = $0 }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
            LiveNotices(rec: rec, textInset: notesInset)
            Divider()
            LiveBar(rec: rec, focus: $focus, notesInset: $notesInset, narrow: narrow)
        }
        .coordinateSpace(.named(liveSpace))
        .toolbar { toolbar }
        // The toolbar draws the title itself, as Who's who's does: while a screen's title is in the
        // toolbar, macOS 26 packs the screen's own items at the trailing end, flexible space or not (as
        // To-dos' are). The call still names the window (the Window menu, Mission Control).
        .toolbarTitleDrawnByScreen()
        // A time clicked in an answer from Ask is shown in the transcript, which comes back if it was hidden.
        .onChange(of: model.ask.activeCitation) { _, cited in
            if let cited, callRecording(inPath: cited.path) == rec.id, model.config.liveTranscript, !showTranscript { showTranscript = true }
        }
        .onDisappear { model.recording.saveLiveNotes(rec.id) }
        // The voiceprints file is read off the main thread.
        .task { knownVoices = await offTaskThreads { knownPeople() } }
    }

    /// At the top of the notes: the call's link, and the sentence that tells people it's being recorded.
    /// Until that's copied or dismissed, it's asked for, so it's hard to miss (RecordingNoticePrompt).
    /// The buttons are never cut short, Copy recording notice above all: in a narrow column (Ask's
    /// beside it, say) they go under the sentence, and where even that doesn't fit at the notes'
    /// inset, the lot starts at the column's edge, the buttons one under another if need be.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { joinCall; askForNotice; noticeButtons }.padding(.leading, notesInset)
            VStack(alignment: .leading, spacing: 8) { askForNotice; HStack(spacing: 8) { joinCall; noticeButtons } }.padding(.leading, notesInset)
            VStack(alignment: .leading, spacing: 8) { askForNotice; HStack(spacing: 8) { joinCall; noticeButtons } }.padding(.leading, 24)
            VStack(alignment: .leading, spacing: 8) { askForNotice; joinCall; noticeButtons }.padding(.leading, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Not fixed to its full height: in the forms above that stand it on its own, that made the call
    /// screen want more height than the window has at its smallest.
    @ViewBuilder private var askForNotice: some View {
        if model.recording.asksForNotice {
            Text("Let everyone know you’re recording.").fontWeight(.semibold)
        }
    }

    /// Recording often starts before joining: the event's call link stays to hand.
    @ViewBuilder private var joinCall: some View {
        if let link = model.recording.liveCallLink {
            Button { NSWorkspace.shared.open(link) } label: { Label("Join the call", systemImage: "video") }
                .help("Opens \(callApp(link.absoluteString) ?? "the call")")
                .fixedSize()
        }
    }

    @ViewBuilder private var noticeButtons: some View {
        if model.recording.asksForNotice {
            copyNotice.buttonStyle(.borderedProminent).fixedSize()
            Button("Dismiss") { model.recording.answerNotice() }
                .buttonStyle(.link)
                .help("Stop asking for this call: Copy recording notice stays here and in the Recording menu")
                .fixedSize()
        } else {
            copyNotice.fixedSize()
        }
    }

    /// The people on the call are told by you: this is the sentence, ready to paste.
    private var copyNotice: some View {
        Button { model.copyRecordingNotice() } label: { Label("Copy recording notice", systemImage: "doc.on.doc") }
            .help("Copies “\(model.config.recordingNoticeText)” to paste into the call’s chat")
    }

    // MARK: Header

    /**
     * The room after the title in the toolbar that brings the recording's state and its buttons along
     * to the live transcript, so that Stop ends before the transcript's divider by as much as Ask does
     * before the window's edge.
     *
     * A toolbar item can't be lined up with a column of the screen, so the room is worked out from
     * where the title ends in the window, how wide the state and the buttons are, and where the
     * transcript starts. None of those moves with the room: worked out from where Stop itself ends, it
     * was laid out again and again, as each new room moved Stop before the toolbar had caught up.
     * (A blank as wide as the transcript's column less Ask, between Stop and Ask, kept its width in a
     * narrow window and pushed the title and Ask into the » menu.) Never less than none: where the
     * notes are too narrow for the title and the buttons, they're as they were before, the title the
     * first into the » menu and Pause and Stop the last.
     */
    private var titleRoom: CGFloat {
        // Only with everything measured where the toolbar shows it: an item in the » menu is laid out
        // elsewhere, not level with the others, and the state always comes after the title.
        let endWidth = endWidths[endButton] ?? 0
        let measured = titleFrame.width > 0 && stateFrame.width > 0 && endWidth > 0
            && (toggleWidth > 0 || !model.config.liveTranscript) && (pauseWidth > 0 || !model.recording.canPause)
        guard transcriptShown, measured, abs(titleFrame.midY - stateFrame.midY) < 2, stateFrame.minX > titleFrame.maxX - 2 else { return 0 }
        // The toolbar's own spaces, as macOS lays them out: 4.5 points before the first button's
        // capsule, and 8.5 between capsules.
        let buttons = [model.config.liveTranscript ? toggleWidth : nil, model.recording.canPause ? pauseWidth : nil, endWidth].compactMap { $0 }
        let controls = stateFrame.width + buttons.reduce(0, +) + 4.5 + 8.5 * CGFloat(buttons.count - 1)
        let end = transcriptStart - 1 - 8 // the divider, then Ask's distance from the window's edge
        return max(0, (end - titleFrame.maxX - controls).rounded())
    }

    /// The call's title with its folder under it at the leading end; the recording's state and what can
    /// be done to it ending at the live transcript's column, or before Ask when that isn't shown; Ask at
    /// the trailing end, over the transcript.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if #available(macOS 26, *) {
            // No wider than this, with the rest of a long title cut: a toolbar item doesn't give way to
            // the ones after it as the system's title does, and a long title pushed all of them, Stop
            // included, into the » menu. In a window too narrow even so, the title is the first to go
            // (the sidebar still names the call) and Pause and Stop the last.
            ToolbarItem(placement: .automatic) {
                let folder = pathAbove(rec.folder ?? "", rec.title)
                VStack(alignment: .leading, spacing: 0) {
                    Text(rec.title).fontWeight(.semibold)
                    if !folder.isEmpty { Text(folder).font(.subheadline).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                .frame(maxWidth: 300, alignment: .leading)
                .help(rec.title)
                .toolbarStatusPadding()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { titleFrame = $0 }
            }
            .withoutCapsule()
            .leavesToolbar(first: true)
            // An item of its own, so the title's doesn't change width with it. The toolbar keeps an item
            // as wide as it was when it was made, so it's made again for each width.
            let room = titleRoom
            if room > 0 {
                ToolbarItem(id: "titleRoom\(Int(room))", placement: .automatic) { Color.clear.frame(width: room, height: 1).accessibilityHidden(true) }
                    .withoutCapsule()
                    .leavesToolbar(first: true)
            }
            // With no live transcript beside the notes, the recording's state and buttons go to the
            // trailing end, before Ask.
            if !transcriptShown { ToolbarSpacer(.flexible) }
        }
        ToolbarItem(placement: .automatic) {
            HStack(spacing: 8) {
                if started && model.recording.paused {
                    // Not red, and no red dot: nothing is being recorded. The clock stands where it stopped.
                    Image(systemName: "pause.fill").font(.caption)
                    Text("Paused").fontWeight(.semibold)
                    LiveClock()
                } else if started {
                    RecDot()
                    Text("Recording").foregroundStyle(.red).fontWeight(.semibold)
                    LiveClock().foregroundStyle(.red)
                } else if state == .starting && model.recording.recorderFailure == nil {
                    // Waiting on the recorder, often on macOS's permission question: not over, so not grey.
                    Image(systemName: "circle.dashed").font(.caption)
                    Text("Not recording yet").fontWeight(.semibold)
                    Text(clock(0)).monospacedDigit()
                } else {
                    Circle().fill(.secondary).frame(width: 7, height: 7)
                    Text(model.recording.recorderFailure != nil ? "Couldn’t record" : "Recording stopped").foregroundStyle(.secondary)
                }
            }
            .toolbarStatusPadding()
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stateFrame = $0 }
        }
        .withoutCapsule()
        if model.config.liveTranscript {
            ToolbarItem(placement: .automatic) {
                Toggle(isOn: Binding(get: { showTranscript && transcriptFits }, set: { showTranscript = $0; UserDefaults.standard.set($0, forKey: "liveTranscriptShown") })) {
                    Text("Transcript")
                }
                .toggleStyle(.button)
                .disabled(!transcriptFits)
                .help(transcriptFits ? "Show or hide the live transcript" : "No room for the live transcript beside Ask: it comes back when Ask is closed or the window is wider")
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toggleWidth = $0 }
            }
        }
        // Once audio is arriving, as Stop is. It says what it would do next, and that it's on its way
        // until the recorder says it has done it: "Paused" is never shown before it's true.
        if model.recording.canPause {
            ToolbarItem(placement: .automatic) {
                let paused = model.recording.paused
                let asked = model.recording.pauseAsk
                Button { model.recording.setPaused(!paused) } label: {
                    Label(asked.map { $0.paused ? "Pausing…" : "Resuming…" } ?? (paused ? "Resume" : "Pause"), systemImage: paused ? "play.fill" : "pause.fill")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(asked != nil)
                .help(paused ? "Carry on recording" : "Pause recording: nothing is recorded or transcribed until you resume")
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pauseWidth = $0 }
            }
            .leavesToolbar(first: false)
        }
        ToolbarItem(placement: .automatic) {
            // Each measured on its own: wrapped in one view to measure, the item kept the name of the
            // button it was made with, and VoiceOver heard Cancel as "Stop".
            switch endButton {
            case .close:
                Button("Close") { model.recording.cancelRecording(hasNotes: model.recording.hasNotes(rec.id)) }
                    .help("Close this screen: nothing was recorded")
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { endWidths[.close] = $0 }
            case .cancel:
                Button("Cancel") { model.recording.cancelRecording(hasNotes: model.recording.hasNotes(rec.id)) }
                    .help("Cancel recording")
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { endWidths[.cancel] = $0 }
            case .stop:
                Button { model.recording.confirmStop() } label: { Label("Stop", systemImage: "stop.fill").labelStyle(.titleAndIcon) }
                    .tint(.red)
                    .buttonStyle(.borderedProminent)
                    .help("Stop recording (⇧⌘R)")
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { endWidths[.stop] = $0 }
            }
        }
        .leavesToolbar(first: false)
        // Beside the live transcript, Ask goes to the trailing end on its own, over the transcript.
        if #available(macOS 26, *) {
            if transcriptShown { ToolbarSpacer(.flexible) }
        }
        // At the toolbar's trailing end, as on Home and a meeting. Not while Ask is open: its toggle closes it.
        if model.canAsk && !model.askShown {
            ToolbarItem(placement: .automatic) { AskButton() }
        }
    }

}

/// The live screen, which the field in the strip is measured in.
private let liveSpace = "live"

/**
 * What the live screen has to say about the recording, as one band across it just above the strip:
 * only the most pressing thing. Something gone wrong comes first (the recorder failed or stopped),
 * then: it hasn't started, it's paused, it's about to stop by itself, no call audio, a silent
 * microphone. Notes that couldn't be saved have a band of their own above that one. Some of it counts time ("silent for 40 seconds"), so it looks at the
 * clock on its own, the screen around it not drawn again for that, and only when what it says could
 * change (callNoticeTimes): looking once a second all through the call cost a pass a second for nothing.
 */
private struct LiveNotices: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    /// Where the points start: the band's words line up with them.
    let textInset: CGFloat

    var body: some View {
        TimelineView(.explicit(times)) { context in
            VStack(spacing: 0) {
                // Above whatever else there is to say, never in its place: when the recorder has failed
                // the notes are all there is of the call, and they're lost if Oatcake quits unsaved.
                if let error = model.recording.liveNotesError {
                    NoticeBand(tone: .failure, title: "Your notes couldn’t be saved", detail: error, textInset: textInset)
                }
                notice(now: context.date)
            }
        }
    }

    /// When what notice(now:) says could change, from now on (callNoticeTimes). Worked out again whenever
    /// what it's worked out from changes, as the view is drawn again then.
    private var times: UnfoldSequence<Date, Date?> {
        let recording = model.recording
        return callNoticeTimes(from: Date(), startedAt: recording.state == .starting && recording.recorderFailure == nil ? rec.startedAt : nil,
                               stoppingAt: recording.stoppingAt, quietSince: [recording.callQuietSince, recording.micQuietSince].compactMap { $0 })
    }

    @ViewBuilder private func notice(now: Date) -> some View {
        let recording = model.recording
        if let failure = recording.recorderFailure {
            NoticeBand(tone: .failure, title: "This call isn’t being recorded", detail: failure, textInset: textInset)
        } else if recording.state == .error {
            // Read only once it has failed, when the status no longer changes.
            if let error = recording.status.error {
                NoticeBand(tone: .failure, title: error, textInset: textInset)
            } else {
                NoticeBand(tone: .failure, title: "Recording stopped by itself", detail: "What was recorded is kept.", textInset: textInset)
            }
        } else if recording.state == .starting && now.timeIntervalSince(rec.startedAt) >= 6 { // `>=`: callNoticeTimes looks at six seconds exactly
            NoticeBand(tone: .warning, symbol: "clock", title: "Recording hasn’t started yet",
                       detail: "If macOS is asking whether Oatcake can use the microphone or record system audio, click Allow.",
                       textInset: textInset) {
                // For when it was turned down before, and macOS won't ask again.
                Button("Open System Settings") { openPrivacySettings("Privacy_Microphone") }.buttonStyle(.borderedProminent)
            }
        } else if recording.started && recording.paused {
            // Said for as long as it lasts: a recording left paused by mistake records none of what follows.
            NoticeBand(tone: .warning, symbol: "pause.fill", title: "Recording is paused",
                       detail: "Nothing is being recorded or transcribed until you resume.",
                       more: "Oatcake keeps the microphone and the call audio open, so macOS still shows its microphone indicator, but throws away what they pick up.",
                       textInset: textInset) {
                Button("Resume") { recording.setPaused(false) }.buttonStyle(.borderedProminent).disabled(recording.pauseAsk != nil)
            }
        } else if let stoppingAt = recording.stoppingAt {
            // The recording is about to stop by itself (Settings › General): say so, with the way to stop it stopping.
            NoticeBand(tone: .warning, symbol: "clock", title: "The call seems to have ended",
                       detail: "Recording stops in \(longDuration(stoppingAt.timeIntervalSince(now).rounded(.up))).",
                       textInset: textInset) {
                // Without asking first, as the countdown would: it's what the countdown is coming to.
                Button("Stop now") { Task { await recording.stopLive() } }.buttonStyle(.bordered)
                Button("Keep recording") { recording.keepRecording() }.buttonStyle(.borderedProminent)
            }
        } else if let since = recording.callQuietSince, now.timeIntervalSince(since) >= 30 {
            NoticeBand(tone: .warning, title: "No call audio for \(longDuration(now.timeIntervalSince(since)))",
                       detail: "If people are talking, allow Oatcake in System Settings › Privacy & Security › Screen & System Audio Recording.",
                       textInset: textInset) {
                Button("Open privacy settings") { openPrivacySettings("Privacy_ScreenCapture") }.buttonStyle(.bordered)
            }
        } else if let since = recording.micQuietSince, now.timeIntervalSince(since) >= 30 {
            NoticeBand(tone: .warning, title: "Your microphone has been silent for \(longDuration(now.timeIntervalSince(since)))",
                       detail: "Check it isn’t muted, or switch to another microphone using the button below.",
                       textInset: textInset)
        }
    }
}

/// One of the panes of System Settings › Privacy & Security.
@MainActor private func openPrivacySettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
}

/// The language model starts downloading with the first call, to be there when it ends: a quiet line
/// above the strip, as nothing is wrong. A view of its own, as the download's progress changes often.
private struct LiveDownloadLine: View {
    @Environment(AppModel.self) private var model
    let inset: CGFloat

    var body: some View {
        if let downloading = model.downloads.modelDownloadStatus {
            HStack(spacing: 6) {
                Text("\(downloading). It writes the summary once the call is over.")
                // On Models, however it's pressed: a click, the keyboard or VoiceOver.
                SettingsPaneLink(pane: .models, title: "Settings").buttonStyle(.link)
            }
            .font(.callout).foregroundStyle(.secondary)
            .padding(.leading, inset).padding(.trailing, 24).padding(.bottom, 12)
        }
    }
}

/// The call's clock in the toolbar: drawn again with each status from the recorder, on its own.
private struct LiveClock: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Text(clock(model.recording.status.elapsed ?? 0)).monospacedDigit()
    }
}

// MARK: Live transcript

/// What's been said so far, a moment after each pause. Your microphone is you, unless several people
/// are on it: then its lines have no name until the voices are told apart after the call. A line
/// from the call side has the name of whoever it sounds like, when voices are named (Settings ›
/// General), and otherwise an obviously made-up name of its own until the call is over and the
/// voices are told apart.
private struct LiveTranscriptPane: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    let knownVoices: [String]
    /// New lines are followed while you're at the end; scrolled up to read back, or to say who a voice
    /// is, the transcript stays where you are.
    @ViewState private var following = true
    /// The transcript is longer than the pane, so it can be scrolled away from its end.
    @ViewState private var overflows = false
    @AppStorage(TextScale.key) private var textScale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The line a time in an answer from Ask was clicked for, marked while Ask is open (its chip,
    /// filled in, says which): the last to start by then, as in a meeting's transcript.
    private func cited(_ lines: [LiveTranscriptLine]) -> String? {
        guard let cited = model.ask.activeCitation, callRecording(inPath: cited.path) == rec.id, model.askShown else { return nil }
        let at = seconds(cited.stamp)
        return (lines.last { $0.start < at + 1 } ?? lines.first)?.id
    }

    var body: some View {
        let lines = model.recording.liveShown
        let citedLine = cited(lines)
        let myName = model.config.myName.isEmpty ? "You" : model.config.myName
        // Names as text, in the shade that reads against the window (the avatar's own is too close to it).
        let colors = provisionalNameColors([myName] + Set(lines.compactMap(\.speaker)).sorted())
        let mine = colors[myName] ?? .primary
        let namesVoices = model.config.liveVoices
        // Anyone in the room could have said a line on the microphone, so it isn't put down to you.
        let micIsYou = model.recording.live?.severalOnMic != true
        let state = model.recording.liveState
        let stopped: String? = if case .stopped(let why) = state { "The live transcript stopped: \(why)" } else { nil }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionLabel(text: "Live transcript")
                Spacer()
                // Once there's a line, and so a name, to click.
                if !lines.isEmpty {
                    Text(namesVoices ? "Click a name to say who it is" : "Names come after the call").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            // Room under it: a line scrolled half out of sight isn't cut off right against the heading.
            .padding(.bottom, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if lines.isEmpty && stopped == nil && !model.recording.paused {
                                Text(waiting(state))
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            ForEach(lines) { line in
                                HStack(alignment: .top, spacing: 8) {
                                    // Whose line it is, as a meeting's transcript shows them: their photo
                                    // from Gravatar when Settings › People has those on (Avatar), or their
                                    // initial. A voice with no name yet has nobody's.
                                    if line.track == .mic && micIsYou {
                                        Avatar(name: myName, size: 24, remember: false)
                                    } else if line.track == .system, namesVoices, let name = line.speaker {
                                        Avatar(name: name, size: 24, remember: false)
                                    } else {
                                        Image(systemName: "person.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                                            .frame(width: 24, height: 24).background(Circle().fill(Color.fill))
                                            .accessibilityHidden(true)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            if line.track == .mic {
                                                if micIsYou {
                                                    Text(myName).fontWeight(.semibold).foregroundStyle(mine)
                                                } else {
                                                    Text("Microphone").fontWeight(.semibold).foregroundStyle(.secondary)
                                                }
                                            } else if namesVoices {
                                                speaker(line, myName: myName, color: line.speaker.flatMap { colors[$0] })
                                            } else {
                                                Text(callPlaceholder(for: rec.id, lineAt: line.start)).fontWeight(.semibold).foregroundStyle(.secondary)
                                            }
                                            Text(clock(line.start)).foregroundStyle(.secondary).monospacedDigit()
                                        }
                                        .font(.scaled(.caption1, textScale))
                                        Text(line.text).font(.scaled(.callout, textScale)).textSelection(.enabled)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                // Out past the line's edges, so marking it doesn't move it.
                                .background(RoundedRectangle(cornerRadius: 8).fill(line.id == citedLine ? Color.accentColor.opacity(0.14) : .clear)
                                    .padding(.horizontal, -6).padding(.vertical, -4))
                                .id(line.id)
                            }
                            if let stopped { Text(stopped).font(.callout).foregroundStyle(.red) }
                            if model.recording.paused && stopped == nil {
                                Text("Paused. Nothing is transcribed until you resume.").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        // Outside the lines' spacing, so the last line ends as far above the strip as the last point does.
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // From the bottom, as the points are: the newest line level with the newest point, just
                // above the strip, and that's where the pane opens.
                .defaultScrollAnchor(.bottom, for: .alignment)
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                // Only scrolling decides: the transcript growing, or being taken to its end, leaves it as it was.
                .onScrollPhaseChange { _, phase, context in
                    if phase != .animating { following = context.geometry.visibleRect.maxY >= context.geometry.contentSize.height - 30 }
                }
                .onChange(of: lines.count) { if following { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo("end", anchor: .bottom) } } }
                .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height > $0.containerSize.height + 1 } action: { overflows = $1 }
                // To the line a time in an answer was clicked for, which stays where it is as new lines arrive.
                // When every line fits there's nowhere to scroll, and it stays following (no Jump to latest).
                .onChange(of: model.ask.activeCitation) {
                    guard let citedLine = cited(lines) else { return }
                    if overflows { following = false }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(citedLine, anchor: .center) }
                }
                .overlay(alignment: .bottom) {
                    if !following {
                        Button {
                            following = true
                            withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo("end", anchor: .bottom) }
                        } label: {
                            Label("Jump to latest", systemImage: "arrow.down")
                        }
                        .controlSize(.small)
                        .padding(.bottom, 12)
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Who said a line from the call side, as a menu to say who it was: people Oatcake knows by voice,
    /// and the people on the calendar invite. Oatcake follows that voice for the rest of the call, and
    /// Who's who starts from it after the call.
    private func speaker(_ line: LiveTranscriptLine, myName: String, color: Color?) -> some View {
        let given = liveName(for: line, in: model.recording.liveNames)?.name
        let invited = (rec.attendees ?? []).filter { $0 != myName && !knownVoices.contains($0) }
        return Menu {
            if !knownVoices.isEmpty {
                Section("People Oatcake knows") { ForEach(knownVoices, id: \.self) { choice($0, for: line, given: given) } }
            }
            if !invited.isEmpty {
                Section("On the invite") { ForEach(invited, id: \.self) { choice($0, for: line, given: given) } }
            }
            if knownVoices.isEmpty && invited.isEmpty {
                Text("Nobody to choose yet: people appear here once Oatcake knows their voice, or when they’re on the calendar invite.")
            }
            if given != nil {
                Divider()
                Button("Not \(given ?? "")") { model.recording.nameLiveLine(line, as: nil) }
            }
        } label: {
            Text(line.speaker ?? callPlaceholder(for: rec.id, lineAt: line.start)).font(.scaled(.caption1, textScale, weight: .semibold))
                .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
        }
        // Drawn as the name it is, like yours beside it: a borderless menu would set it in its own font.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Who said this?")
    }

    @ViewBuilder private func choice(_ name: String, for line: LiveTranscriptLine, given: String?) -> some View {
        Button { model.recording.nameLiveLine(line, as: name) } label: {
            if given == name { Label(name, systemImage: "checkmark") } else { Text(name) }
        }
    }

    /// What the transcript pane says before there are any lines to show.
    private func waiting(_ state: LiveTranscriptState) -> String {
        switch state {
        case .idle, .at(.listening): "Listening. What’s said appears here a moment after each pause."
        case .starting: "Starting…"
        case .at(let stage): "\(stage.title)…"
        case .stopped: ""
        }
    }
}

// MARK: Notes

/// Which line of the notes has the keyboard: the field in the strip, or one of the points above it.
private enum NoteFocus: Hashable {
    case entry
    case point(UUID)
}

/// The column a line's time is in, and the gap before its words: the same for the points and for the
/// field, so their times and their words line up. Record a call's field has "Prep" there.
func timeColumn(_ textScale: Double) -> CGFloat { 58 * TextScale.clamped(textScale) }
let timeGap: CGFloat = 10

/**
 * Typing the call's notes, which the points and the field share. The notes are one list, kept by the
 * recording so leaving the screen keeps them: its last line is the one in the field, and Return there
 * adds a line after it, so the point just typed goes up among the others.
 */
@MainActor private struct NoteEditing {
    let recording: RecordingController
    let id: String
    let focus: FocusState<NoteFocus?>.Binding

    var lines: [LiveLine] { recording.liveNotes[id] ?? [] }

    func focusValue(of line: LiveLine) -> NoteFocus { line.id == lines.last?.id ? .entry : .point(line.id) }

    func update(_ next: [LiveLine], focus target: NoteFocus? = nil) {
        recording.liveNotes[id] = next
        recording.liveNotesChanged(id)
        if let target { DispatchQueue.main.async { self.focus.wrappedValue = target } }
    }

    func setText(_ text: String, of line: LiveLine) {
        // Before audio arrives the clock hasn't started, so a line begun then is stamped 00:00:
        // it's a note from the call, not prep. Only notes written on New recording are prep.
        let started = recording.started, elapsed = recording.status.elapsed ?? 0
        update(lines.map { l in
            guard l.id == line.id else { return l }
            var l = l
            l.text = text
            l.at = l.prep || text.isEmpty ? nil : l.at ?? (started ? elapsed.rounded(.down) : 0)
            return l
        })
    }

    func returnPressed(on line: LiveLine) {
        guard !line.text.trimmed.isEmpty, let i = lines.firstIndex(where: { $0.id == line.id }) else {
            focus.wrappedValue = focusValue(of: line)
            return
        }
        if lines.indices.contains(i + 1), lines[i + 1].text.isEmpty {
            focus.wrappedValue = focusValue(of: lines[i + 1])
            return
        }
        let added = LiveLine(at: nil, prep: false, text: "")
        var next = lines
        next.insert(added, at: i + 1)
        // From the field, the keyboard stays in the field, which now has the new line.
        update(next, focus: i == lines.count - 1 ? nil : .point(added.id))
    }

    func move(from line: LiveLine, by offset: Int) -> KeyPress.Result {
        guard let i = lines.firstIndex(where: { $0.id == line.id }), lines.indices.contains(i + offset) else { return .ignored }
        focus.wrappedValue = focusValue(of: lines[i + offset])
        return .handled
    }

    /// Delete in an empty point takes it away. Not in the field: it stays, and doesn't take in the point above it.
    func removeIfEmpty(_ line: LiveLine) -> KeyPress.Result {
        guard line.text.isEmpty, line.id != lines.last?.id, let i = lines.firstIndex(where: { $0.id == line.id }) else { return .ignored }
        let next = lines.indices.contains(i - 1) ? lines[i - 1] : lines[i + 1]
        update(lines.filter { $0.id != line.id }, focus: focusValue(of: next))
        return .handled
    }
}

/**
 * The call's brief, asked for before it on Home or Record a call, at the top of the notes: what was
 * agreed last time and what's still open, to hand during the call. Nothing writes one here. One
 * still being written says so, as on Record a call, and is shown when it's ready; one that couldn't
 * be written isn't shown at all. It folds away to its heading, and stays folded for the next call
 * too. Open, it takes no more than `most` of the column and scrolls within that, so the notes below
 * keep their room.
 */
private struct LiveBrief: View {
    @Environment(AppModel.self) private var model
    @AppStorage("liveBriefShown") private var shown = true
    let rec: Recording
    /// Where the notes' times start: the brief starts there too.
    let inset: CGFloat
    let most: CGFloat
    /// The brief's whole height, as laid out in its scroll view.
    @ViewState private var height: CGFloat = 0
    /// Taller than its room and not scrolled to its end.
    @ViewState private var moreBelow = false

    private var brief: CallBrief? { model.briefs.forCall(rec) }

    var body: some View {
        let brief = brief
        Group {
            if let brief, brief.writing || brief.text != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Button { shown.toggle() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(shown ? 90 : 0))
                            BriefLabel(sources: brief.sources)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(shown ? "Hide the brief" : "Show the brief")
                    .accessibilityValue(shown ? "Shown" : "Hidden")
                    if shown {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                if brief.writing { writing(brief) }
                                // One text, so a drag selects all of it (BriefText).
                                if let text = brief.text { BriefText(text: text) }
                            }
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY < $0.contentSize.height - 1 } action: { moreBelow = $1 }
                        // With more below, what shows of it fades out at the bottom rather than stopping
                        // part-way through a line, so it reads as more to scroll to.
                        .mask {
                            VStack(spacing: 0) {
                                Rectangle()
                                LinearGradient(colors: [.black, moreBelow ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                            }
                        }
                        .frame(height: min(max(height, 1), most))
                    }
                }
                .padding(.leading, inset)
                .padding(.trailing, 24)
                .padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // VoiceOver hears nothing of a brief arriving unless it's told, as on Record a call. One that
        // couldn't be written isn't shown here, so it isn't said either.
        .onChange(of: brief?.writing) { was, writing in
            if was == true, writing == false, self.brief?.error == nil { announce("Brief ready") }
        }
    }

    /// As Record a call says it.
    private func writing(_ brief: CallBrief) -> some View {
        Notice(tone: .blue) {
            Text(brief.waitingForModel ? "Waiting for the language model…" : "Writing the brief…").fontWeight(.semibold)
            if let status = model.downloads.modelDownloadStatus {
                Text("\(status). The brief is written as soon as it’s here.")
            } else if brief.text != nil {
                Text("The brief that’s here stays until the new one is ready.")
            }
        }
    }
}

/**
 * Earlier meetings related to what's being said (RecordingController.related), under the brief at
 * the top of the notes: the points stack up from the field at the bottom, so the top is where
 * there's room, and the field never moves. One click opens a meeting; nothing here takes the
 * keyboard from the field.
 */
private struct LiveRelated: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    /// Where the notes' times start: the cards start there too.
    let inset: CGFloat

    var body: some View {
        let related = model.recording.related
        Group {
            if !related.shown.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Related meetings")
                        .font(.scaled(.subheadline, textScale, weight: .semibold)).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(related.shown) { RelatedCardView(card: $0) }
                }
                .padding(.leading, inset)
                .padding(.trailing, 24)
                .padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // VoiceOver hears nothing of a card arriving unless it's told, as with the brief.
        .onChange(of: related.offered.count) { was, now in
            if now > was, let card = related.shown.first { announce("Related meeting: \(RelatedCardView.title(card, model))") }
        }
    }
}

/// One earlier meeting: its title and date, and the part of it closest to what was said.
private struct RelatedCardView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    let card: RelatedCard

    /// As the meeting is called now: it may have been renamed since it was shown.
    static func title(_ card: RelatedCard, _ model: AppModel) -> String {
        model.library.tree?.find(card.path).map(meetingTitle) ?? card.title
    }

    var body: some View {
        let title = Self.title(card, model)
        let date = model.library.tree?.find(card.path).flatMap(meetingDate)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title).fontWeight(.semibold).lineLimit(1)
                        Spacer(minLength: 8)
                        if let date { Text(compactDate(date)).foregroundStyle(.secondary).monospacedDigit() }
                    }
                    if let passage = card.passage, !passage.text.isEmpty {
                        (Text("\(place(passage)) · ").fontWeight(.medium) + Text(passage.text))
                            .foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .font(.scaled(.callout, textScale))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open “\(title)”")
            Button { model.recording.dismissRelated(card.path) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Dismiss")
            .accessibilityLabel("Dismiss “\(title)”")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    /// Where in the meeting the passage is: its summary section, or the time in its transcript.
    private func place(_ passage: RelatedPassage) -> String {
        passage.file == .transcript ? passage.stamp ?? "Transcript" : passage.heading ?? "Summary"
    }

    /// The meeting, at the passage: its summary, or its transcript at the turn, with the words said marked.
    private func open() {
        let passage = card.passage
        model.openMeeting(card.path, jump: Jump(tab: passage?.file == .transcript ? .transcript : .summary, stamp: passage?.stamp, words: card.words))
    }
}

/// The room under the last point in the points' list. The list is at its end while no more than this
/// (and a point for rounding) is below what shows of it.
private let notesBottomPadding: CGFloat = 16

/// How tall the points' list and its content are, and how far its end is below what shows of it.
private struct NotesSpot: Equatable {
    var height: CGFloat
    var content: CGFloat
    var below: CGFloat
}

/// The points typed so far, above the field and newest at the bottom, each editable where it is.
private struct LiveNotes: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    var focus: FocusState<NoteFocus?>.Binding
    /// Where the field's time is: the points' times start there.
    let inset: CGFloat
    @AppStorage(TextScale.key) private var textScale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var position = ScrollPosition()
    /// How far the list's end was below what shows, the last time its height was left alone.
    @ViewState private var below: CGFloat = 0

    var body: some View {
        let editing = NoteEditing(recording: model.recording, id: rec.id, focus: focus)
        let lines = editing.lines
        // The last line is the field's.
        let points = Array(lines.dropLast())
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(points) { line in row(line, editing) }
                    }
                    .padding(.leading, inset)
                    .padding(.trailing, 24)
                    .padding(.top, 12)
                    .padding(.bottom, notesBottomPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Points stack up from the field: the newest is at the bottom, and that's where the list opens.
                .defaultScrollAnchor(.bottom, for: .alignment)
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .scrollPosition($position)
                // Room taken above the list (a related meeting coming or going): a list that was at its
                // end stays there, so the newest points stay by the field. One scrolled up stays put.
                // (At its end: the last point showing, with at most the room under it hidden.)
                .onScrollGeometryChange(for: NotesSpot.self) {
                    NotesSpot(height: $0.containerSize.height, content: $0.contentSize.height, below: $0.contentSize.height - $0.visibleRect.maxY)
                } action: { old, new in
                    if new.height == old.height { below = new.below }
                    else if below <= notesBottomPadding + 1 { position.scrollTo(y: max(0, new.content - new.height - below)) }
                }
                // A point added from the field is shown, wherever the list had been scrolled to. A line
                // added between two points isn't followed: it's where you are already.
                .onChange(of: lines.last?.id) {
                    guard let last = points.last else { return }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            // Until there's a point of the call's own: the first one shows how it works.
            if !points.contains(where: { !$0.prep && !$0.text.trimmed.isEmpty }) {
                Text("One point per line. Each is stamped with the time you started typing it, and you can go back and edit any line.")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, inset).padding(.trailing, 24).padding(.bottom, 12)
            }
        }
        .onAppear(perform: loadNotes)
    }

    /// What's saved (prep notes, or notes from before the window reopened), then the field's line.
    private func loadNotes() {
        if model.recording.liveNotes[rec.id] == nil {
            let saved = Recordings.loadNotes(rec.id).map { LiveLine(at: $0.at, prep: $0.at == nil, text: $0.text) }
            model.recording.liveNotes[rec.id] = saved + [LiveLine(at: nil, prep: false, text: "")]
        }
        focus.wrappedValue = .entry
    }

    private func row(_ line: LiveLine, _ editing: NoteEditing) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: timeGap) {
            Group {
                // A line not begun yet (one added between two points) shows the call's clock, which
                // ticks: only its chip is drawn again for it.
                if line.at == nil && !line.prep {
                    PendingChip()
                } else {
                    Chip(text: line.prep ? "Prep" : clock(line.at ?? 0), style: line.prep ? .prep : .normal)
                }
            }
            .frame(width: timeColumn(textScale), alignment: .leading)
            NoteField(line: line, focusValue: .point(line.id), wraps: true, editing: editing)
        }
    }
}

/// One line of the notes to type in: a point, or the field's own line. Which of them it is comes from
/// the view that lays it out, not from the notes: asking them read every line, so each key typed in
/// one line drew every line's field again.
private struct NoteField: View {
    let line: LiveLine
    let focusValue: NoteFocus
    var placeholder = ""
    /// A point in the list runs on to as many lines as it needs, so all of it can be read. The field
    /// it's typed into stays on one line, in its capsule.
    var wraps = false
    let editing: NoteEditing
    @AppStorage(TextScale.key) private var textScale = 1.0

    var body: some View {
        // A point is one line of the notes however many it's drawn on: a line break typed into it
        // (⌥Return) or pasted is a space.
        let text = Binding(get: { line.text }, set: { editing.setText(wraps ? String($0.map { $0.isNewline ? " " : $0 }) : $0, of: line) })
        TextField(placeholder, text: text, axis: wraps ? .vertical : .horizontal)
            .textFieldStyle(.plain)
            .font(.system(size: 14 * TextScale.clamped(textScale)))
            // Only the field has a placeholder, so each says what it is.
            .accessibilityLabel(line.prep ? "Prep note" : line.at.map { "Note at \(clock($0))" } ?? "New note")
            .focused(editing.focus, equals: focusValue)
            .onSubmit { editing.returnPressed(on: line) }
            .onKeyPress(.upArrow) { caretIsOnEdgeLine(up: true) ? editing.move(from: line, by: -1) : .ignored }
            .onKeyPress(.downArrow) { caretIsOnEdgeLine(up: false) ? editing.move(from: line, by: 1) : .ignored }
            .onKeyPress(.delete) { editing.removeIfEmpty(line) }
    }

    /// Whether the caret is on the first line the note is drawn on (`up`), or the last: only from there
    /// does an arrow leave the note, and from any other line it moves within it, as in any text. Where
    /// the lines are drawn can't be told, it's as if there were one.
    private func caretIsOnEdgeLine(up: Bool) -> Bool {
        guard wraps, let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return true }
        let selection = editor.selectedRange()
        func middle(_ range: NSRange) -> CGFloat { editor.firstRect(forCharacterRange: range, actualRange: nil).midY }
        // The arrows go from the selection's own edge.
        var caret = NSRange(location: up ? selection.location : NSMaxRange(selection), length: 0)
        // Where a line wraps, one place in the text is both the end of a line and the start of the next.
        // At the end of the upper one (after ⌘→, or a selection up to there) it's the letter before it
        // that says which line that is.
        if caret.location > 0, selection.length == 0 ? editor.selectionAffinity == .upstream : !up {
            caret = NSRange(location: caret.location - 1, length: 1)
        }
        let edge = NSRange(location: up ? 0 : (editor.string as NSString).length, length: 0)
        return abs(middle(caret) - middle(edge)) < 4
    }
}

/// The time a line not begun yet will be stamped with: the call's clock, which ticks with the recorder's status.
private struct PendingChip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Chip(text: clock(model.recording.started ? model.recording.status.elapsed ?? 0 : 0), style: .pending)
    }
}

// MARK: Bottom strip

/// Across the bottom, under the notes and the transcript: the field points are typed into, the levels,
/// and the microphone. Each reads what it shows and the strip itself reads nothing, so the recorder's
/// status draws the meters and the microphone again, not the field.
private struct LiveBar: View {
    let rec: Recording
    var focus: FocusState<NoteFocus?>.Binding
    @Binding var notesInset: CGFloat
    /// Too narrow for the three side by side: the field on a row of its own under the other two, and
    /// the microphone's symbol, as on Record a call (its name can be any length).
    var narrow = false

    var body: some View {
        CallStrip(mic: .recording, compactMic: narrow, stacked: narrow) {
            LiveEntry(rec: rec, focus: focus, notesInset: $notesInset)
        }
    }
}

/**
 * The strip across the bottom of the call screen, and of Record a call before it: a field in a glass
 * capsule, from the strip's leading edge, then the levels and the microphone together at its end. One
 * view for both, so nothing in it moves when recording starts. Before the call the levels are unlit
 * (the microphone isn't opened) and the microphone named is the one that will record (MicSource).
 */
struct CallStrip<Field: View>: View {
    let mic: MicSource
    /// Only the microphone's symbol and the menu's arrow, where Record a call is one narrow column.
    var compactMic = false
    /// The levels and the microphone on a row, the field under them across the whole width.
    var stacked = false
    @ViewBuilder var field: Field

    var body: some View {
        // One layout or the other, not two stacks, so the field isn't made again as the window's
        // width crosses over: a point being typed keeps the keyboard.
        let layout = stacked ? AnyLayout(StackedStrip()) : AnyLayout(HStackLayout(spacing: 16))
        // Before the call, read in the order they go: the field, the levels, then the microphone. (The
        // call screen's are left in the order VoiceOver finds them.)
        layout {
            field.accessibilitySortPriority(mic.isRecording ? 0 : 3)
            LiveMeters(lit: mic.isRecording).accessibilitySortPriority(mic.isRecording ? 0 : 2)
            LiveMicPicker(source: mic, compact: compactMic).accessibilitySortPriority(mic.isRecording ? 0 : 1)
        }
        .padding(.leading, 24)
        .padding(.trailing, 20)
        // As tall as Ask's own strip beside it (AskInspector), so the line over the two is one line.
        .padding(.vertical, bottomStripPadding)
        .frame(minHeight: bottomStripHeight)
        // Solid: only the field floats.
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// A stacked strip: the last two (the levels and the microphone) at either end of a row, and what's
/// before them (the field) under it, the whole width. They're apart here, not together at the end as
/// they are side by side: a row with nothing at its start would look as if something were missing.
private struct StackedStrip: Layout {
    let gap: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ends = subviews.suffix(2).map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width ?? ends.map(\.width).reduce(16, +)
        let below = subviews.dropLast(2).map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height + gap }
        return CGSize(width: width, height: (ends.map(\.height).max() ?? 0) + below.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count > 1, let mic = subviews.last else { return }
        let levels = subviews[subviews.count - 2]
        let row = max(levels.sizeThatFits(.unspecified).height, mic.sizeThatFits(.unspecified).height)
        levels.place(at: CGPoint(x: bounds.minX, y: bounds.minY + row / 2), anchor: .leading, proposal: .unspecified)
        mic.place(at: CGPoint(x: bounds.maxX, y: bounds.minY + row / 2), anchor: .trailing, proposal: .unspecified)
        var y = bounds.minY + row
        for field in subviews.dropLast(2) {
            let size = ProposedViewSize(width: bounds.width, height: nil)
            y += gap
            field.place(at: CGPoint(x: bounds.minX, y: y), proposal: size)
            y += field.sizeThatFits(size).height
        }
    }
}

/// The field in the strip, in its glass capsule: what goes in the time's column (the time a point
/// will have; "Prep" before the call), then the words.
struct StripField<Slot: View, Words: View>: View {
    @AppStorage(TextScale.key) private var textScale = 1.0
    @ViewBuilder var slot: Slot
    @ViewBuilder var words: Words

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: timeGap) {
            slot.frame(width: timeColumn(textScale), alignment: .leading)
            words
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 40)
        .floatingGlass(in: Capsule())
    }
}

/// The levels: drawn again with each status from the recorder. Unlit before the call (`lit` false),
/// with the same room, so they don't move when it starts.
private struct LiveMeters: View {
    @Environment(AppModel.self) private var model
    var lit = true

    var body: some View {
        let status = lit ? model.recording.status : RecorderStatus(state: .starting)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Meter(label: "You", level: status.micLevel)
                SilenceMark(since: lit ? model.recording.micQuietSince : nil, help: "Your microphone has been silent")
            }
            HStack(spacing: 4) {
                Meter(label: "Call", level: status.systemLevel)
                SilenceMark(since: lit ? model.recording.callQuietSince : nil, help: "No call audio")
            }
        }
        .fixedSize()
    }
}

/**
 * A warning sign beside a meter once its track has been quiet for as long as the notice above takes
 * to say so, so an empty meter isn't the only sign. Its room is kept when it isn't shown, so the field
 * before the meters doesn't change width. It looks at the clock once, when the half minute is up:
 * shown, it stays until the track has sound again, so a microphone muted for the rest of the call
 * costs nothing more.
 */
private struct SilenceMark: View {
    let since: Date?
    let help: String

    var body: some View {
        if let since {
            // Drawn with the time now until then, and from then on with the moment it's due. Now has to be
            // the first of the dates, and the last is never drawn (callNoticeTimes says why).
            let now = Date(), due = since.addingTimeInterval(30)
            TimelineView(.explicit([now, max(now, due), .distantFuture])) { context in mark(shown: context.date >= due) }
        } else {
            mark(shown: false)
        }
    }

    private func mark(shown: Bool) -> some View {
        Image(systemName: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(Color.amber)
            .opacity(shown ? 1 : 0)
            .help(shown ? help : "")
            // The band above says it, in words.
            .accessibilityHidden(true)
    }
}

/// The field points are typed into: the time the point will have, then its words. Return adds the
/// point above, stamped with the time typing started, and empties the field.
private struct LiveEntry: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    var focus: FocusState<NoteFocus?>.Binding
    @Binding var notesInset: CGFloat

    var body: some View {
        let editing = NoteEditing(recording: model.recording, id: rec.id, focus: focus)
        let line = editing.lines.last
        StripField {
            Group {
                // The call's clock, ticking (only its chip is drawn again for it), until typing starts;
                // then the time the point is stamped with.
                if let at = line?.at { Chip(text: clock(at), style: .pending) } else { PendingChip() }
            }
            // The points start where this does, so their times and words line up with the field's.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(liveSpace)).minX } action: { notesInset = $0 }
        } words: {
            if let line {
                NoteField(line: line, focusValue: .entry, placeholder: "Type a point, then Return", editing: editing)
            } else {
                Spacer()
            }
        }
    }
}

/// What to say of the microphone: the one recording, or what's wrong with it, and in what colour. Not
/// from the recorder's whole status, which changes with every level: its microphone, kept on its own.
@MainActor private func micStatus(_ model: AppModel) -> (text: String, color: Color, warn: Bool) {
    guard model.recording.started else { return (model.recording.recorderFailure != nil ? "Not recording." : model.recording.state == .starting ? "Starting…" : "Recording stopped.", .secondary, false) }
    guard let device = model.recording.micDevice else { return ("No microphone found. Connect one to record your side of the call.", .red, true) }
    // Nothing is being recorded from it just now, so nothing below is true.
    if model.recording.paused { return ("Recording is paused.", .secondary, false) }
    if let mic = model.config.mic, device.uid != mic.uid {
        return ("\(mic.name) isn’t connected, so this is recording from \(device.name).", .amber, true)
    }
    return ("Recording from \(device.name).", .secondary, false)
}

/**
 * Which microphone the strip's picker, and the line about it above the strip, describe: on the call
 * screen, the one the recorder is using; before the call (Record a call), the one that will record,
 * from the microphones there are, which that screen keeps (nil until they've been looked for).
 */
enum MicSource {
    case recording
    case upcoming(Binding<[InputDevice]?>)

    var isRecording: Bool { if case .recording = self { true } else { false } }

    /// The microphones to choose from, when they're kept by the screen.
    var upcoming: Binding<[InputDevice]?>? { if case .upcoming(let devices) = self { devices } else { nil } }

    /// The microphone to name, what to say of it, in what colour, and whether that's a warning.
    @MainActor func status(_ model: AppModel) -> (name: String, text: String, color: Color, warn: Bool) {
        guard let devices = upcoming else {
            let mic = micStatus(model)
            return (model.recording.micDevice?.name ?? model.config.mic?.name ?? "Same as Mac", mic.text, mic.color, mic.warn)
        }
        let mic = upcomingMic(model.config.mic, devices.wrappedValue)
        return (mic.name, mic.text, mic.color, mic.warn)
    }
}

/// The microphone, at the end of the strip, with the others to choose from: drawn again when the one
/// in use changes, as it names it, not with each status from the recorder. Before the call it names the one that will
/// record, while "Same as Mac" stays ticked in its menu when that's the choice, and "Several people"
/// is Record a call's own switch rather than in the menu.
struct LiveMicPicker: View {
    @Environment(AppModel.self) private var model
    var source = MicSource.recording
    /// Its symbol and the menu's arrow only.
    var compact = false
    @ViewState private var devices: [InputDevice] = []
    /// A listing is under way (each runs the recorder to ask), and whether the pointer has come back
    /// to the menu since it began.
    @ViewState private var listing = false
    @ViewState private var listAgain = false

    var body: some View {
        let mic = source.status(model)
        let devices = source.upcoming.map { $0.wrappedValue ?? [] } ?? devices
        return Menu {
            Section("Microphone") {
                ForEach(micChoices(model.config.mic, devices), id: \.value) { choice in
                    Button {
                        model.setMic(chooseMic(choice.value, devices, current: model.config.mic))
                    } label: {
                        if (model.config.mic?.uid ?? "") == choice.value { Label(choice.label, systemImage: "checkmark") } else { Text(choice.label) }
                    }
                }
            }
            if source.isRecording {
                Divider()
                // For when someone walks in, or the switch wasn't turned on on Record a call.
                Toggle("Several People Are on This Microphone", isOn: Binding(get: { model.recording.live?.severalOnMic == true },
                                                                          set: { model.recording.setSeveralOnMic($0) }))
            }
            Divider()
            Text("Call audio is everything your Mac plays. It’s always recorded, so Oatcake can tell the voices apart.")
        } label: {
            let label = Label(mic.name, systemImage: mic.warn ? "exclamationmark.triangle" : "mic")
            if compact { label.labelStyle(.iconOnly) } else { label }
        }
        .fixedSize()
        .help(mic.text)
        // Looked for again as the pointer reaches the menu, so a microphone plugged in since is there:
        // a menu keeps its clicks to itself, so a tap gesture on it can't be relied on to run.
        .onHover { inside in if inside { Task { await lookForMicrophones(keeping: true) } } }
        .task { await lookForMicrophones(keeping: false) }
    }

    /// The microphones there are now; if they can't be listed, the ones there were (`keeping`) or none.
    /// One listing at a time, however often the pointer passes over the menu: asked for while one is
    /// under way, one more follows it, which sees a microphone plugged in meanwhile. So an earlier
    /// list never lands after a later one.
    private func lookForMicrophones(keeping: Bool) async {
        guard !listing else { return listAgain = true }
        listing = true
        defer { listing = false }
        var keeping = keeping
        repeat {
            listAgain = false
            let found = try? await Recordings.listInputs()
            if let upcoming = source.upcoming {
                upcoming.wrappedValue = found ?? (keeping ? upcoming.wrappedValue : nil) ?? []
            } else {
                devices = found ?? (keeping ? devices : [])
            }
            // The one after it was asked for by the pointer, which keeps what's there.
            keeping = true
        } while listAgain
    }
}

/// What's wrong with the microphone, when something is: a line above the strip, as the menu at its end
/// only names the one in use. Drawn again when that changes, not with each status from the recorder. Before the call
/// (Record a call) it's a band across the screen, its words at the end over the picker.
struct LiveMicWarning: View {
    @Environment(AppModel.self) private var model
    var inset: CGFloat = 0
    var source = MicSource.recording
    @AppStorage(TextScale.key) private var textScale = 1.0
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let mic = source.status(model)
        if mic.warn && source.isRecording {
            Label(mic.text, systemImage: "mic").font(.callout).foregroundStyle(mic.color).lineLimit(2)
                .padding(.leading, inset).padding(.trailing, 24).padding(.bottom, 12)
        } else if mic.warn {
            // A microphone that isn't connected is a warning, in amber words. None at all is a failure:
            // its words are in the primary colour, as a band's are, since red ones would be too faint on its tint.
            let tone: NoticeTone = mic.color == .red ? .failure : .warning
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: tone.symbol()).foregroundStyle(tone.symbolColor).accessibilityHidden(true)
                Text(mic.text).foregroundStyle(tone == .warning ? AnyShapeStyle(Color.amber) : AnyShapeStyle(.primary))
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 13 * TextScale.clamped(textScale)))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.vertical, 8)
            .padding(.horizontal, 20)
            .background { tone.fill }
            .overlay(alignment: .top) { tone.edge(contrast).frame(height: 1) }
            .accessibilityElement(children: .combine)
        }
    }
}

extension RecordingController {
    /// Audio is arriving: the call's clock is running.
    var started: Bool { state == .recording && recorderFailure == nil }
}
