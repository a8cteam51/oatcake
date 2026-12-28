import OatcakeCore
import SwiftUI

/// Remembered across meetings, so you can step through meetings on the same tab and view. The tab
/// is kept from one launch to the next too.
@MainActor private enum Remembered {
    static var tab: MeetingTab {
        get { MeetingTab.last }
        set { MeetingTab.last = newValue }
    }
    static var markdown = false
}

/// How saving what's typed is going, for the toolbar.
enum SaveStatus {
    /// Nothing typed since the view was opened or switched.
    case quiet
    case saving, saved, failed
    /// A to-do was ticked or added.
    case todo

    var text: String {
        switch self {
        case .quiet: "Saves as you type"
        case .saving: "Saving…"
        case .saved: "Saved"
        case .failed: "Couldn’t save"
        case .todo: "Saved"
        }
    }
}

/**
 * Where you are in a meeting, as its view keeps it while you read (AppModel.meetingPlace). When the
 * meeting list folds away for Ask, or comes back, the meeting's view is made again, and the new one
 * goes back here: the same tab and view, Find as it was, the recording still playing, and scrolled
 * to the same place.
 */
struct MeetingPlace {
    var path: String
    /// The view that keeps it.
    var view: UUID
    var playback: RecordingPlayback
    var reading: Reading
    var scroll = ScrollSpot()
    /// On the transcript, the top line showing once the meeting's heading and first line have gone
    /// by: its lines are laid out as they come into view, so a distance down it isn't a place in it.
    var topRow: Int?
    /// Where the meeting's other tabs were left, for each to open there again while it stays open.
    var left: [MeetingTab: Left] = [:]

    /// A tab as it was left. Read and Edit are different heights, so a place in one isn't a place in the other.
    struct Left {
        var scroll: ScrollSpot
        var topRow: Int?
        var markdown: Bool
    }

    /// The tab showing is about to give way to another.
    mutating func leaveTab() {
        left[reading.tab] = Left(scroll: scroll, topRow: topRow, markdown: reading.markdown)
    }

    /// The tab, Read or Edit, and Find's words with the line it's on while it's open.
    struct Reading: Equatable {
        var tab: MeetingTab
        var markdown: Bool
        var find: Find?
    }

    struct Find: Equatable {
        var query: String
        var match: Int
    }

    /// How far down the scroll view is, past the room at its top for the toolbar, and how tall what's in it is.
    struct ScrollSpot: Equatable {
        var offset: CGFloat = 0
        var inset: CGFloat = 0
        var height: CGFloat = 0
    }
}

enum FileKey: Hashable, CaseIterable {
    case summary, transcript, notes, todos, draft
    var file: MeetingFile {
        switch self {
        case .summary: .summary
        case .transcript: .transcript
        case .notes: .notes
        case .todos: .todo
        case .draft: .draft
        }
    }
}

struct MeetingView: View {
    @Environment(AppModel.self) var model
    @Environment(\.undoManager) private var undoManager
    let node: TreeNode
    let jump: Jump?

    @ViewState var files: [FileKey: String]?
    @ViewState var recordingAudio: URL?
    @ViewState var playback = RecordingPlayback()
    @ViewState var meta = MeetingMeta()
    @ViewState private var loadError = ""
    @ViewState var tab = Remembered.tab
    @ViewState var markdown = Remembered.markdown
    @ViewState var status = SaveStatus.quiet
    /// The transcript as parsed lines, and as the rows drawn: worked out when the file is read or
    /// edited, not each time the view is redrawn.
    @ViewState private var transcriptLines: [TranscriptLine] = []
    @ViewState private var rows: [Row] = []
    /// What Copy and Share are made from, for Share in the menus to take as it's shared (MeetingShare).
    @ViewState var shareBox = ShareSourceBox()
    /// The path macOS tells a change to this meeting by (Meetings.toldAs), found as it's read: until
    /// then, the whole Meetings folder.
    @ViewState private var toldAs = ""
    /// The speakers Rename speakers… offers: only in a transcript Oatcake wrote.
    @ViewState var speakers: [MeetingSpeaker] = []
    /// The call's topics and where each starts (chapters.md): none in a meeting that has no chapters.
    @ViewState var chapters: [Chapter] = []
    /// The chapters shown: none while Settings › Summaries › Chapters is off, though chapters.md is kept.
    var shownChapters: [Chapter] { model.config.chaptersEnabled ? chapters : [] }
    @ViewState private var renamingSpeakers = false
    @ViewState private var askingForDraft = false
    @ViewState private var askingForChange = false
    @ViewState private var askingToRegenerate = false
    /// Why this meeting's transcript can't be regenerated, as Regenerate Transcript… found when it was chosen.
    @ViewState private var cantRegenerate: String?
    /// The transcript's Markdown has been typed in since it was last parsed.
    @ViewState private var transcriptEdited = false
    @ViewState var flash = -1
    @ViewState var newTodo = ""
    @ViewState private var saveTask: Task<Void, Never>?
    /// Counts reads of the files, and writes to them from here: a read that lands after a later one,
    /// or after a write, is older than what's shown, and is dropped.
    @ViewState private var loads = 0
    /// The summary has just been written and is being read here: its editors stay closed till it is,
    /// so nothing is typed over the text from before.
    @ViewState private var readingSummary = false
    @ViewState private var arrived = false
    /// Whether the tab has been checked against this meeting yet (the view is made afresh for each meeting).
    @ViewState private var tabChecked = false
    @ViewState var finding = false
    @ViewState var query = ""
    @ViewState var match = 0
    @FocusState var findFocused: Bool
    /// This view, as the menus outside it know it.
    @ViewState var viewID = UUID()
    /// Where the view before this one was, to go back to once the meeting has been read: it was made
    /// again for the meeting list folding away for Ask, or coming back (MeetingPlace).
    @ViewState private var restoring: MeetingPlace?
    /// A transcript line to scroll back to the top, once it's laid out.
    @ViewState private var restoreRow: Int?
    /// Only for going back to a distance down the page: nothing here follows it as you scroll.
    @ViewState private var scrollPosition = ScrollPosition()
    /// How tall the page can be under the toolbar without scrolling: in Edit it's that tall.
    @ViewState private var pageHeight: CGFloat = 0
    @AppStorage(TextScale.key) private var textScale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// View › Bigger Text and Smaller Text: how big the note's own text is drawn.
    var scale: CGFloat { TextScale.clamped(textScale) }

    var path: String { node.path }

    var body: some View {
        Group {
            if !loadError.isEmpty {
                VStack(spacing: 10) {
                    Text("Couldn’t open this meeting").font(.headline)
                    Text(loadError).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack {
                        Button("Try again") { load() }
                        Button("Show in Finder") { model.library.reveal(path) }
                    }
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let files {
                content(files)
            } else {
                Color.clear
            }
        }
        .toolbar { toolbar }
        .sheet(isPresented: $renamingSpeakers) {
            RenameSpeakersSheet(speakers: speakers, todos: model.config.todosEnabled) { renames in
                model.library.renameSpeakers(path, renames)
            }
        }
        .sheet(isPresented: $askingForDraft) {
            DraftForSharingSheet(replacing: !(files?[.draft] ?? "").trimmed.isEmpty, todos: model.config.todosEnabled) { request in
                model.jobs.draftForSharing(path, request: request)
                switchTab(.draft)
            }
        }
        .sheet(isPresented: $askingForChange) {
            ChangeSummarySheet { request in changeSummary(request) }
        }
        .sheet(isPresented: $askingToRegenerate) {
            RegenerateTranscriptSheet(unavailable: cantRegenerate, config: model.config, hasDraft: !(files?[.draft] ?? "").trimmed.isEmpty) { asrModel, asrLanguage in
                Task { await model.library.regenerateTranscript(of: path, title: meetingTitle(node), asrModel: asrModel, asrLanguage: asrLanguage) }
            }
        }
        .onAppear {
            if let jump {
                tab = jump.tab
                // Opened from search: its words in Find, marked wherever they are in the meeting. Read
                // as laid out, as ⌘F does: the Markdown editors mark nothing.
                if !jump.words.isEmpty {
                    // A phrase in quotes, so Find looks for it whole and marks it whole.
                    query = jump.words.map { $0.contains(where: \.isWhitespace) ? "\"\($0)\"" : $0 }.joined(separator: " ")
                    finding = true
                    markdown = false
                    Remembered.markdown = false
                }
            }
            var player = playback
            if jump == nil, let place = model.foldedPlace, place.path == path {
                // Made again for the meeting list folding or coming back: as you were. Find is set
                // before the meeting is read, so its words don't count as new ones and go to the first line.
                player = place.playback
                playback = player
                tab = place.reading.tab
                markdown = place.reading.markdown
                if let find = place.reading.find {
                    query = find.query
                    match = find.match
                    finding = true
                }
                restoring = place
                // Let go once the view before this one has gone too: it stops its recording as it goes,
                // unless it's this one's now.
                DispatchQueue.main.async { if model.foldedPlace?.view == place.view { model.foldedPlace = nil } }
            }
            var place = MeetingPlace(path: path, view: viewID, playback: player, reading: reading)
            // The same meeting's view made again (the list folding, a time in an answer clicked): it
            // hasn't been closed, so its tabs are where they were left.
            if var before = restoring ?? model.meetingPlace, before.path == path {
                if before.reading.tab != tab { before.leaveTab() }
                place.left = before.left
            }
            model.meetingPlace = place
            load()
        }
        .onChange(of: reading) { keepPlace { $0.reading = reading } }
        // Read again for a change to this meeting, not for one anywhere in the Meetings folder.
        .onChange(of: model.library.change) { old, new in if new.touches([toldAs], since: old) { load() } }
        .onChange(of: model.jobs.summarising.contains(path)) { was, now in
            guard was, !now else { return }
            readingSummary = true
            load()
        }
        // The menu bar's Meeting menu, Find and View's tabs, and the other menus with this meeting's commands.
        .onChange(of: model.meetingRequest) { if let request = model.meetingRequest { perform(request.command) } }
        .onChange(of: menuState, initial: true) { model.meetingShowing = menuState }
        // Not in the menus' state: it changes with each keystroke in Edit, and they'd be made again for each.
        .onChange(of: shareSource, initial: true) { shareBox.source = shareSource }
        .onDisappear {
            if model.meetingShowing?.view == viewID { model.meetingShowing = nil }
            // Closed, unless another view of it has taken over: opened again, its tabs start at the top.
            if model.meetingPlace?.view == viewID { model.meetingPlace = nil }
            flush()
            // Said while you're here; it isn't kept.
            model.jobs.todoProblems.removeValue(forKey: path)
        }
    }

    // MARK: Where you are

    private var reading: MeetingPlace.Reading {
        MeetingPlace.Reading(tab: tab, markdown: markdown, find: finding ? MeetingPlace.Find(query: query, match: match) : nil)
    }

    /// Changes this view's place, while it's the one the app keeps.
    private func keepPlace(_ change: (inout MeetingPlace) -> Void) {
        guard var place = model.meetingPlace, place.view == viewID else { return }
        change(&place)
        model.meetingPlace = place
    }

    /// Back to where the view before this one was: the transcript's top line, or as far down the tab
    /// as it was. The column is a little wider or narrower now, so the text's lines wrap differently:
    /// the distance is scaled by how much taller or shorter it has become.
    private func restore(_ place: MeetingPlace) {
        let lines = tab == .transcript && !markdown
        if lines {
            // With the first line still showing there's no top line kept, and the view stays at the
            // top, title and all: the lines are laid out lazily, so a distance down them (as below)
            // was seen to land two lines on.
            if let row = place.topRow, rows.indices.contains(row) { restoreRow = row }
            return
        }
        let was = place.scroll
        let down = was.offset + was.inset
        guard down > 1 else { return }
        // This view's own measure, once its scroll view has said it; until then, the one before's.
        let measured = model.meetingPlace.flatMap { $0.view == viewID && $0.scroll.height > 0 ? $0.scroll : nil }
        let scale = was.height <= 0 ? 1 : (measured ?? was).height / was.height
        // Counted from where the tab rests under the toolbar, as scrollTo(y:) counts it (seen in a
        // test: with the toolbar's height taken off, it landed that much short).
        scroll(down: down * scale)
    }

    /// Goes that far down the page, then lets go of the place. One still held was gone back to as a
    /// jump laid out the transcript's lines, and the jump stopped short of its own (seen in a test).
    private func scroll(down: CGFloat) {
        scrollPosition.scrollTo(y: down)
        DispatchQueue.main.async { scrollPosition = ScrollPosition() }
    }

    /// Back to where the tab just switched to was left, or to its top the first time it's opened. The
    /// tabs share one scroll view, so without this each opened as far down as the one before it was.
    private func goBack(to tab: MeetingTab) {
        let place = model.meetingPlace.flatMap { $0.view == viewID ? $0.left[tab] : nil }
        let left = place?.markdown == markdown ? place : nil
        let down = max(0, left.map { $0.scroll.offset + $0.scroll.inset } ?? 0)
        guard tab == .transcript && !markdown else { return scroll(down: down) }
        // With Find open the transcript goes to the line Find is on.
        if finding, matches(in: rows).indices.contains(match) { return }
        // Its lines are laid out as they come into view: once the first are, or a distance down them
        // lands lower (seen in a test), and by the line that was at the top, as restore does.
        DispatchQueue.main.async {
            if let row = left?.topRow, rows.indices.contains(row) { restoreRow = row } else { scroll(down: down) }
        }
    }

    // MARK: Loading and saving

    /// Reads the meeting's files and parses its transcript, off the main actor. A change on disk
    /// (Finder, another editor, our own save) replaces what's shown, except what's typed here and still
    /// waiting to be saved: that stays as it's typed.
    private func load() {
        loads += 1
        let asked = loads
        let meetings = model.library.meetings, path = path, myName = model.config.myName
        Task {
            let read = await offTaskThreads { () -> Result<(MeetingFiles, URL?, ParsedTranscript), Error> in
                Result {
                    let m = try meetings.read(path)
                    return (m, meetings.recordingAudio(path), Self.parsed(m.transcript, myName: myName))
                }
            }
            guard asked == loads else { return }
            toldAs = await offTaskThreads { meetings.toldAs(path) }
            guard asked == loads else { return }
            // The newest read: if the summary has just been written, it began after that.
            readingSummary = false
            switch read {
            case .success(let (m, audio, transcript)):
                recordingAudio = audio
                // The same path can be a longer file now: a part carried on has been put on its end.
                if let audio { playback.reopenIfReplaced(audio) }
                let typed = model.edits.texts(in: path)
                let onDisk: [FileKey: String] = [.summary: m.summary, .transcript: m.transcript, .notes: m.notes, .todos: m.todo, .draft: m.draft]
                files = Dictionary(uniqueKeysWithValues: FileKey.allCases.map { ($0, typed[$0.file] ?? onDisk[$0] ?? "") })
                // Arriving on Draft for Sharing from a meeting that had one, at one that doesn't. Only on
                // arrival: a draft emptied here, to be written again by hand, keeps its tab meanwhile.
                if !tabChecked {
                    tabChecked = true
                    if tab == .draft && !hasDraft { tab = .summary }
                }
                if let edited = typed[.transcript] {
                    readTranscript(edited)
                } else {
                    (transcriptLines, speakers, rows) = transcript
                }
                chapters = parseChapters(m.chapters)
                meta = m.meta
                loadError = ""
                if let stamp = jump?.stamp, !arrived {
                    arrived = true
                    // Arriving from the To-dos page with a time: jump there once the transcript has loaded.
                    DispatchQueue.main.async { self.jumpTo(stamp) }
                }
                if let place = restoring {
                    restoring = nil
                    // Once what was read is laid out, as a jump waits for.
                    DispatchQueue.main.async { self.restore(place) }
                }
                // Typed here earlier and not written yet (its save failed, say): it's tried again.
                if !typed.isEmpty, status == .quiet { saveSoon() }
            case .failure(let error):
                loadError = error.localizedDescription
            }
        }
    }

    /// Edits save 600 ms after the last keystroke, and straight away when leaving the meeting.
    private func write(_ key: FileKey, _ content: String) {
        model.edits.typed(content, in: path, key.file, before: files?[key] ?? "")
        files?[key] = content
        if key == .transcript { transcriptEdited = true }
        saveSoon()
    }

    private func saveSoon() {
        status = .saving
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { flush() }
        }
    }

    func flush() {
        saveTask?.cancel()
        // Every way out of the Markdown editor comes through here, so the rows are right when they're next shown.
        if transcriptEdited {
            transcriptEdited = false
            readTranscript(files?[.transcript] ?? "")
        }
        let waiting = model.edits.texts(in: path).count
        let outcomes = model.saveEdits(in: path)
        // Written (here or beside): a read still on its way has the files as they were before.
        if model.edits.texts(in: path).count < waiting {
            loads += 1
            // The read the summary's editors wait for is one of those dropped: another takes its place.
            if readingSummary { load() }
        }
        if model.edits.isWaiting(in: path) {
            status = .failed
        } else if !outcomes.isEmpty {
            // A file had changed meanwhile, so what was typed went beside it (saveEdits says so): the
            // file as it is now is shown.
            status = .quiet
            load()
        } else if status != .todo && status != .quiet {
            status = .saved
        }
    }

    /// A to-do added on the Summary tab. What's shown changes at once; the file is changed as it is
    /// now rather than written over with what's shown, so to-dos that have arrived since this was
    /// read (the summary's own, say) are kept.
    func changeTodos(shown: String, _ change: () throws -> Bool) {
        files?[.todos] = shown
        do {
            guard try change() else {
                // It isn't in the file as it's shown here: nothing was ticked, and the file is read again.
                model.toast(todoChangedMessage)
                return load()
            }
            todosSaved()
        } catch {
            model.toast(error.localizedDescription, isError: true)
            load()
        }
    }

    /// A tick here, as everywhere (Library.tick): what's shown is the file as it is afterwards, or,
    /// when nothing was ticked, the meeting read again.
    func tick(_ todo: Todo) {
        model.library.tick(path, todo, undo: undoManager) { [files = $files] text in
            guard let text else { return load() }
            files.wrappedValue?[.todos] = text
            todosSaved()
        }
    }

    private func todosSaved() {
        // A read still on its way has the to-dos as they were before.
        loads += 1
        status = .todo
        Task {
            try? await Task.sleep(for: .seconds(2))
            if status == .todo { status = .quiet }
        }
    }

    /// The meeting has a draft for sharing, or one is being written or failed to be: its tab shows.
    private var hasDraft: Bool {
        !(files?[.draft] ?? "").trimmed.isEmpty || model.jobs.drafting.contains(path) || model.jobs.draftErrors[path] != nil
    }

    /// The Draft for Sharing tab shows while there's a draft, and while you're on it.
    var showsDraftTab: Bool { hasDraft || tab == .draft }

    var tabs: [MeetingTab] { showsDraftTab ? MeetingTab.allCases : MeetingTab.allCases.filter { $0 != .draft } }

    /// Another tab, where it was left; `jumping`: something else says where to go on it.
    func switchTab(_ t: MeetingTab, jumping: Bool = false) {
        flush()
        let changed = t != tab
        if changed { keepPlace { $0.leaveTab() } }
        tab = t
        Remembered.tab = t
        if changed, !jumping { goBack(to: t) }
    }

    func jumpTo(_ stamp: String) {
        let t = seconds(stamp)
        var index = 0
        // By the rows shown, which in a call carried on have the line between its parts among them.
        for (i, row) in rows.enumerated() where (row.at ?? .infinity) <= t { index = i }
        flush()
        markdown = false
        Remembered.markdown = false
        switchTab(.transcript, jumping: true)
        flash = index
    }

    /// A command from this meeting's menu, or one outside it.
    func perform(_ command: MeetingCommand) {
        switch command {
        case .tab(let t):
            if tabs.contains(t) { switchTab(t) }
        case .find:
            // On the tab showing, as it's laid out: the Markdown editors mark nothing.
            if markdown {
                flush()
                markdown = false
                Remembered.markdown = false
            }
            finding = true
            findFocused = true
        case .findNext, .findPrevious:
            step(command == .findNext ? 1 : -1, matches(in: rows))
        case .draftForSharing:
            // Edits to the summary, to-dos or draft are saved first: the draft is written from them.
            flush()
            guard !model.edits.isWaiting(in: path) else { return }
            askingForDraft = true
        case .regenerate(let part, let template):
            regenerate(part, template: template)
        case .regenerateTranscript:
            // Edits are saved first: what the sheet says is replaced is what's in the meeting's files.
            flush()
            guard !model.edits.isWaiting(in: path) else { return }
            let (root, path, busy) = (model.config.meetingsRoot, path, model.library.isImporting)
            Task {
                // Off the main thread: it reads the meeting's folder and the recordings waiting.
                let why = await offTaskThreads { whyNotRegenerated(path, meetingsRoot: root) }
                // One file is made a recording at a time, a meeting's audio or one being imported.
                cantRegenerate = why ?? (busy ? "Oatcake is making a recording from another file just now. Try again when that’s done." : nil)
                askingToRegenerate = true
            }
        case .changeSummary:
            // Edits to the summary are saved first: the model is given it as it stands.
            flush()
            guard !model.edits.isWaiting(in: path) else { return }
            askingForChange = true
        case .renameSpeakers:
            // A failed save keeps its text pending; renaming then would have it written back over the new names.
            flush()
            guard !model.edits.isWaiting(in: path) else { return }
            renamingSpeakers = true
        case .copy:
            copy(tab.contents(todos: model.config.todosEnabled))
        }
    }

    /// Read or Edit: how the tab below is shown, laid out or as its Markdown. It sits at the top right, beside the title.
    private var viewSwitch: some View {
        Picker("View", selection: Binding(get: { markdown }, set: { flush(); markdown = $0; Remembered.markdown = $0; status = .quiet })) {
            Text("Read").tag(false)
            Text("Edit").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .help("Read this tab as it’s laid out, or edit its Markdown")
    }

    // MARK: Content

    var granola: Bool { meta.source == "granola" || node.granola }

    private func readTranscript(_ text: String) {
        (transcriptLines, speakers, rows) = Self.parsed(text, myName: model.config.myName)
    }

    private typealias ParsedTranscript = (lines: [TranscriptLine], speakers: [MeetingSpeaker], rows: [Row])

    /// Parses the transcript for showing. Granola labels your track "Microphone"; the call side carries
    /// Granola's own guesses at names. Its CSV export has transcripts without times or names: those
    /// are plain paragraphs, with no speaker, and so is any line in a transcript of Oatcake's that
    /// isn't in its form (one added by hand), where it is.
    nonisolated private static func parsed(_ text: String, myName: String) -> ParsedTranscript {
        func named(_ l: TranscriptLine) -> TranscriptLine {
            var l = l
            if l.speaker == "Microphone" { l.speaker = myName } else if l.speaker == "System audio" { l.speaker = "Call audio" }
            return l
        }
        let shown = transcriptRows(text)
        let lines = shown.compactMap { row -> TranscriptLine? in
            if case .said(let l) = row { return named(l) }
            return nil
        }
        let rows = shown.map { row -> Row in
            switch row {
            case .said(let said):
                let l = named(said)
                return Row(speaker: l.speaker, stamp: l.stamp, at: l.at, text: l.text)
            // A call carried on: the line between its parts, which says when.
            case .plain(let line) where isCarriedOnLine(line):
                return Row(text: line.trimmingCharacters(in: CharacterSet(charactersIn: "*")), carriedOn: true)
            case .plain(let line):
                return Row(text: line)
            }
        }
        return (lines, meetingSpeakers(text), rows)
    }

    private func content(_ files: [FileKey: String]) -> some View {
        // Find marks its words on any tab as it's read; on the transcript it also steps through the lines.
        let stepping = tab == .transcript
        let found = finding && stepping && !markdown ? matches(in: rows) : []
        return VStack(spacing: 0) {
            if finding && !markdown {
                findBar(found, stepping: stepping)
                Divider()
            }
            scrolling(files, rows: rows, found: found)
        }
    }

    private func scrolling(_ files: [FileKey: String], rows: [Row], found: [Int]) -> some View {
        let current = found.indices.contains(match) ? found[match] : nil
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 16) {
                        PageTitle(text: meetingTitle(meta.title ?? node.title, folder: node.name)).frame(maxWidth: .infinity, alignment: .leading)
                        viewSwitch.padding(.top, 5)
                    }
                    Text(when.joined(separator: " · ")).foregroundStyle(.secondary).padding(.top, 8)
                    if !others.isEmpty {
                        // Each of them opens that person's page: the page of the name as it's written here.
                        FlowLayout(spacing: 6) {
                            Text("With").foregroundStyle(.secondary).frame(minHeight: 24)
                            ForEach(others, id: \.self) { name in
                                PersonLink(name: plainName(name), boxed: true) {
                                    Avatar(name: name, size: 20)
                                    Text(plainName(name)).lineLimit(1)
                                }
                            }
                        }
                        .padding(.top, 6)
                    }
                    MeetingTags(path: path, tags: keptTags(meta.tags), suggested: keptTags(meta.suggestedTags)) { tags, suggested in
                        meta.tags = tags.isEmpty ? nil : tags
                        meta.suggestedTags = suggested.isEmpty ? nil : suggested
                        // A read still on its way has meeting.json as it was before.
                        loads += 1
                    }
                    .padding(.top, 6)
                    MeetingCategory(path: path, category: keptCategory(meta.category)) { category in
                        meta.category = category
                        // As for its tags.
                        loads += 1
                    }
                    .padding(.top, 6)
                    RecordingPlayerView(url: recordingAudio, playback: playback, chapters: shownChapters,
                                        showInFinder: { model.library.reveal(path) },
                                        // Handed on to the view made in this one's place (MeetingPlace).
                                        keepsPlaying: { [model] in model.foldedPlace?.playback === $0 })
                    if granola {
                        Notice(tone: .grey) { Text(granolaNotice(files)) }.padding(.top, 14)
                    }
                    // A call carried on is checked a part at a time, the first part first.
                    if let id = meta.recordings.first(where: { id in model.jobs.unchecked.contains { $0.id == id } }) {
                        uncheckedNotice(id, unnamed: (meta.participants ?? []).contains { $0.range(of: #"^Voice \d+$"#, options: .regularExpression) != nil })
                            .padding(.top, 14)
                    }
                    // Regenerate Transcript… under way: nothing here changes until its new transcript is saved.
                    if let job = model.jobs.pending.first(where: { $0.regenerates.map { $0.recording.map { meta.recording == $0 } ?? ($0.meeting == path) } ?? false }) {
                        Notice(tone: .grey) {
                            Text("This meeting’s transcript is being regenerated").fontWeight(.semibold)
                            Text("It’s under Who’s who. Until the new transcript is saved from there, this meeting stays as it is.")
                            Button("Show") {
                                flush()
                                model.selection = .job(job.id)
                            }
                            .padding(.top, 6)
                        }
                        .padding(.top, 14)
                    }
                    Spacer().frame(height: 22)
                    if tab == .summary, model.jobs.changing[path] != nil {
                        changeNotice
                    } else if tab == .summary, let part = model.jobs.regenerating[path] {
                        let what = part == .summary ? "summary" : "to-dos"
                        if model.jobs.summarising.contains(path) {
                            Notice(tone: .blue) {
                                Text("Regenerating the \(what)…").fontWeight(.semibold)
                                Text(part == .summary ? "Your summary stays until the new one is ready." : "Your to-dos stay until the new ones are ready.")
                            }.padding(.bottom, 16)
                        } else if let error = model.jobs.summaryErrors[path] {
                            Notice(tone: .red) {
                                ModelError(raw: error, prefix: "Couldn’t regenerate the \(what). ")
                                Text(part == .summary ? "Your previous summary was kept." : "Your previous to-dos were kept.")
                                HStack(spacing: 10) {
                                    Button("Try again") { regenerate(part, template: model.jobs.regeneratingWith[path] ?? .meetings) }
                                        .disabled((files[.transcript] ?? "").trimmed.isEmpty)
                                    SettingsPaneLink(pane: .models, title: "Open Settings").buttonStyle(.link)
                                }
                                .padding(.top, 6)
                            }.padding(.bottom, 16)
                        }
                    } else if tab == .summary, let carried = model.jobs.carryingOn[path] {
                        carriedOnNotice(carried)
                    }
                    if tab == .draft { draftNotice }
                    if markdown {
                        markdownEditors(files)
                    } else {
                        switch tab {
                        case .summary: summary(files)
                        case .transcript: transcript(rows, current: current)
                        case .notes: notes(files, timed: rows.contains { $0.at != nil })
                        case .draft: draft(files)
                        }
                    }
                }
                .padding(.horizontal, 40)
                .padding(.top, 16)
                // In Edit, the same gap under the editor as at the page's sides.
                .padding(.bottom, markdown ? 40 : 120)
                // In Edit the page fills the room under the toolbar and its editor scrolls, not the page:
                // an editor in a scrolling page cut off the end of a long file. It's the same scroll view
                // as in Read, so switching doesn't make the title and player again (that stopped the
                // recording), and a jump or Find from Edit still scrolls to its line. The page is only
                // taller than the room in a window too short for its editors' least heights, and scrolls.
                .frame(maxWidth: 760, minHeight: markdown ? pageHeight : nil, alignment: .topLeading)
                .frame(maxWidth: .infinity)
            }
            .scrollPosition($scrollPosition)
            // How tall the page is in Edit: the container leaves out the room at its top for the toolbar.
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, height in
                pageHeight = height
            }
            // Where you are, kept for a view made again in this one's place (MeetingPlace).
            .onScrollGeometryChange(for: MeetingPlace.ScrollSpot.self) { geometry in
                MeetingPlace.ScrollSpot(offset: geometry.contentOffset.y, inset: geometry.contentInsets.top, height: geometry.contentSize.height)
            } action: { _, spot in
                keepPlace { $0.scroll = spot }
            }
            // The transcript's lines (scroll targets); none on the other tabs.
            .onScrollTargetVisibilityChange(idType: Int.self) { shown in
                let top = shown.min() ?? 0
                keepPlace { $0.topRow = top > 0 ? top : nil }
            }
            .onChange(of: restoreRow) {
                guard let row = restoreRow else { return }
                restoreRow = nil
                proxy.scrollTo(row, anchor: .top)
            }
            .onChange(of: current) {
                if let current { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(current, anchor: UnitPoint(x: 0, y: 0.33)) } }
            }
            .onChange(of: flash) {
                guard flash >= 0 else { return }
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(flash, anchor: UnitPoint(x: 0, y: 0.33)) }
                Task {
                    try? await Task.sleep(for: .seconds(1.8))
                    withAnimation { flash = -1 }
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == stampScheme {
                jumpTo(String(url.absoluteString.dropFirst(stampScheme.count + 1)))
                return .handled
            }
            if let rel = meetingPath(from: url) {
                model.openMeeting(rel)
                return .handled
            }
            // A web link in the summary or the draft doesn't come this way: it goes to openWebLink
            // with its text. Nothing else here is opened.
            return .discarded
        })
    }

    /// A click on a web link in the summary or the draft, which the model wrote from what was said on
    /// the call. One whose text is its address opens in the browser; any other is asked about first,
    /// with the whole address in the question (linkClick). Opening isn't the default answer when
    /// the text names another site or the address hides where it goes.
    func openWebLink(_ text: String, _ url: URL) {
        switch linkClick(text: text, url: url) {
        case .open:
            NSWorkspace.shared.open(url)
        case .ask(let question):
            model.confirm(Confirmation(title: question.title, text: question.text, ok: "Open link", cancel: "Cancel", destructive: question.misleading) {
                NSWorkspace.shared.open(url)
            })
        case .ignore:
            break
        }
    }

    /// Under the title, and in what Copy and Share take: when it was, how long, and who with.
    var metaLine: String {
        (when + (others.isEmpty ? [] : ["with \(others.map(plainName).joined(separator: ", "))"])).joined(separator: " · ")
    }

    /// The meeting's day, time and length.
    private var when: [String] {
        let date = parseISO(meta.startedAt) ?? meetingDate(node)
        // What was recorded, for a call that was paused; otherwise its end minus its start.
        let length = meta.length ?? parseISO(meta.endedAt).flatMap { end in parseISO(meta.startedAt).map { end.timeIntervalSince($0) } }
        return [date.map { longDay($0) }, date.map { timeOfDay($0) }, length.map(longDuration)].compactMap { $0 }
    }

    /// Who the meeting was with, as meeting.json names them: not you, each once, and nobody for a
    /// Granola import.
    private var others: [String] {
        guard !granola else { return [] }
        var names: [String] = []
        for name in meta.participants ?? [] where name != model.config.myName && !names.contains(name) { names.append(name) }
        return names
    }

    /// The summary of a part carried on (Carry On Recording) being written below the meeting's, or why
    /// it couldn't be. With `only: .summary`, that part's section is being written again in its place.
    @ViewBuilder private func carriedOnNotice(_ carried: Jobs.CarriedOnJob) -> some View {
        let again = carried.only == .summary
        if model.jobs.summarising.contains(path) {
            Notice(tone: .blue) {
                Text(model.jobs.summaryWaitsForModel(path) ? "Waiting for the language model…"
                     : again ? "Writing this part of the summary again…" : "Writing the summary of the call after it carried on…").fontWeight(.semibold)
                Text(again ? "The summary stays as it is until the new part is ready."
                     : model.downloads.modelDownloadStatus.map { "\($0). It goes below the summary that’s here as soon as the model is." }
                        ?? "It goes below the summary that’s here, under its own heading.")
            }.padding(.bottom, 16)
        } else if let error = model.jobs.summaryErrors[path] {
            Notice(tone: .red) {
                ModelError(raw: error, prefix: again ? "Couldn’t write this part of the summary again. " : "Couldn’t write the summary of the call after it carried on. ")
                Text(again ? "The summary was kept as it is." : "Its transcript and your notes are saved, and the summary that’s here is as it was.")
                HStack(spacing: 10) {
                    Button("Try again") { model.jobs.writeSummary(path, carriedOn: carried) }
                    SettingsPaneLink(pane: .models, title: "Open Settings").buttonStyle(.link)
                    // Put aside: nothing was written, so there's nothing else to clear up. A part waiting
                    // for this one goes on.
                    Button("Dismiss") { model.jobs.dismissCarriedOn(path) }
                    .buttonStyle(.link)
                }
                .padding(.top, 6)
            }.padding(.bottom, 16)
        }
    }

    /// Saved straight after the call, without anyone checking who's who (Settings › General › After a call).
    /// `unnamed`: some of its voices weren't recognised, so they're "Voice 1", "Voice 2"… for now.
    private func uncheckedNotice(_ id: String, unnamed: Bool) -> some View {
        // Amber, not blue: blue notices carry a spinner, for work in progress.
        Notice(tone: .amber) {
            Text("Saved without checking who’s who").fontWeight(.semibold)
            Text(unnamed
                 ? "Voices Oatcake didn’t recognise are “Voice 1”, “Voice 2”… Name them and this meeting’s transcript, summary and to-dos are updated."
                 : "Oatcake recognised every voice from before and used those names. Change one and this meeting’s transcript, summary and to-dos are updated.")
            HStack(spacing: 10) {
                Button("Check who’s who…") {
                    flush()
                    model.selection = .job(id)
                }
                Button("Keep these names…") {
                    model.confirm(Confirmation(title: "Keep these names?",
                                               text: "This meeting’s voice clips are deleted for good, so its voices can’t be named later. The meeting stays as it is.",
                                               ok: "Keep these names", cancel: "Cancel") { model.jobs.keepAsIs(id) })
                }
            }
            .padding(.top, 6)
        }
    }

    private func granolaNotice(_ files: [FileKey: String]) -> String {
        let transcript = files[.transcript] ?? ""
        let plain = transcriptLines.isEmpty && !transcript.trimmed.isEmpty
        // The raw file: parsing turns "System audio (Jane)" into plain "Jane".
        let guessed = transcript.range(of: #"(?m)^\[[\d:]+\]\s+System audio \("#, options: .regularExpression) != nil
        let sidesOnly = transcript.range(of: #"(?m)^\[[\d:]+\]\s+System audio:"#, options: .regularExpression) != nil
        return ["Imported from Granola.",
                (files[.notes] ?? "").trimmed.isEmpty ? "It didn’t keep your notes." : nil,
                guessed ? "The names on the call side of its transcript are Granola’s own guesses."
                    : sidesOnly ? "Its transcript only tells your side of the call from everyone else’s." : nil,
                plain ? "Its transcript doesn’t say who said what." : nil]
            .compactMap { $0 }.joined(separator: " ")
    }

    private func markdownEditors(_ files: [FileKey: String]) -> some View {
        // Eight lines of the editors' text, a line being 15 points at 12.5-point type.
        let eightLines = 120 * scale
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(editorKeys, id: \.self) { key in
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(folderPath(path)) › \(key.file.rawValue)", systemImage: "doc.text").font(.caption).foregroundStyle(.secondary)
                    // While the model is writing these two files they aren't for typing in: what's typed
                    // and what's written would overwrite each other.
                    if model.jobs.drafting.contains(path), key == .draft {
                        Text("The draft for sharing is being written. This can be edited once it’s here.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line))
                    } else if model.jobs.summarising.contains(path) || readingSummary, key == .summary || key == .todos {
                        Text("The summary is being written. This can be edited once it’s here.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: key == .todos ? 70 : 120, alignment: .topLeading)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line))
                    } else {
                        // Read live state so the binding can return the new text immediately after typing.
                        TextEditor(text: Binding(get: { self.files?[key] ?? "" }, set: { write(key, $0) }))
                            .font(.system(size: 12.5 * scale, design: .monospaced))
                            // Named for VoiceOver by its file, as the line above it names it: with two on
                            // the Summary tab, "text area" alone didn't say which was which.
                            .accessibilityLabel(key.file.rawValue)
                            // The to-dos' box is as tall as its to-dos up to eight lines, then scrolls. The other
                            // file has the rest of the page and never less than eight lines, so it's never the
                            // smaller. An editor's own height is its whole text's: the to-dos' box takes that
                            // (fixedSize), and the other is sized from its least, or the page would be as tall as
                            // its file.
                            .frame(minHeight: key == .todos ? 70 : eightLines, idealHeight: key == .todos ? nil : eightLines,
                                   maxHeight: key == .todos ? eightLines : .infinity)
                            .fixedSize(horizontal: false, vertical: key == .todos)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line))
                            .overlay(alignment: .topLeading) {
                                if key == .todos && (files[key] ?? "").isEmpty {
                                    Text("- [ ] What to do — Owner — due \(exampleDue()) — [12:34]")
                                        .font(.system(size: 12.5 * scale, design: .monospaced)).foregroundStyle(.tertiary)
                                        .padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false)
                                }
                            }
                    }
                }
            }
        }
    }

    /// The files the Markdown view edits on the tab you're on.
    private var editorKeys: [FileKey] {
        switch tab {
        case .summary: model.config.todosEnabled ? [.todos, .summary] : [.summary]
        case .transcript: [.transcript]
        case .notes: [.notes]
        case .draft: [.draft]
        }
    }
}
