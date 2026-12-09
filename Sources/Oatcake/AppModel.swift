// The app as a whole: its settings, where you are in the window, what it says to you (toasts and
// questions), and the parts that do the work, wired together here. The parts are the Meetings
// folder (Library), the call being recorded (RecordingController), recordings after the call
// (Jobs), the language model's downloads (ModelDownloads) and the calendar (CalendarController).

import AppKit
import OatcakeCore
import SwiftUI

/// What the detail pane shows.
enum Selection: Equatable {
    case home
    /// A meeting, optionally opened on a tab at a transcript time (the nonce makes a repeat jump count).
    case meeting(String, jump: Jump? = nil)
    case todos
    /// The meeting list (`AppModel.folder`) with no meeting open, beside the folder's page
    /// (`AppModel.folderPage`), or, for All meetings or an empty folder, beside nothing to read.
    case folder
    /// New recording, for a calendar event or none. Choosing the same again keeps what's been typed.
    case new(CalendarEvent?)
    case live
    case job(String)
    /// Everyone in your meetings, and everyone whose voice Oatcake recognises.
    case people
    /// A person's page, by their name: the meetings they were in and the to-dos they own.
    case person(String)
}

struct Jump: Equatable {
    var tab: MeetingTab
    var stamp: String?
    /// Words and phrases a search found the meeting by: the meeting opens with them in Find, marked.
    var words: [String] = []
    var nonce = UUID()
}

/// `draft` is shown only in meetings with a draft for sharing (or one on its way).
enum MeetingTab: String, CaseIterable {
    case summary, transcript, notes, draft

    /// The tab meetings open on: the one last chosen, kept from one launch to the next.
    static var last: MeetingTab {
        get { UserDefaults.standard.string(forKey: "meetingTab").flatMap(MeetingTab.init(rawValue:)) ?? .summary }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "meetingTab") }
    }
}

/// Where you were, for Back and Forward: the screen, and the folder the meeting list showed.
struct Place: Equatable {
    var selection: Selection
    var folder: String
}

/// "Discard this call?" and the like: a question asked before an action. `destructive`: the
/// answer deletes or replaces something, so its button is red and Return doesn't press it; otherwise
/// (Stop recording) it's the default button.
struct Confirmation: Identifiable {
    let id = UUID()
    var title: String
    var text: String
    var ok: String
    var cancel: String
    var destructive = true
    var action: () async throws -> Void
}

/// What the parts of the app ask of the app around them: the settings, a word to the person using
/// it, and where they are in the window. Each part is given one; none of them sees AppModel itself.
@MainActor
struct AppServices {
    var config: @MainActor () -> Config = { Config.defaults() }
    var toast: @MainActor (_ text: String, _ isError: Bool) -> Void = { _, _ in }
    /// Asks a question before an action.
    var confirm: @MainActor (Confirmation) -> Void = { _ in }
    /// Takes a question back, on screen or waiting its turn: what it asked about has been settled another way.
    var withdraw: @MainActor (Confirmation.ID) -> Void = { _ in }
    /// The question is on screen, or waiting its turn.
    var isAsking: @MainActor (Confirmation.ID) -> Bool = { _ in false }
    /// Something on disk has changed: read the Meetings folder and the recordings again.
    var refresh: @MainActor () -> Void = {}
    /// The same, returning once what was read is in place.
    var refreshed: @MainActor () async -> Void = {}
    var showWindow: @MainActor () -> Void = {}
    var selection: @MainActor () -> Selection? = { nil }
    var select: @MainActor (Selection?) -> Void = { _ in }
    /// Back from a screen that's done with: to the meeting that was open, or the meeting list.
    var showFolder: @MainActor () -> Void = {}
    /// The people Oatcake recognises may have changed (a call saved, a speaker renamed): their photos are looked at again.
    var peopleChanged: @MainActor () -> Void = {}
    /// The names on people's Gravatar profiles, by address, for invites that only have an address (attendeeName).
    var gravatarNames: @MainActor () -> [String: String] = { [:] }
}

@MainActor @Observable
final class AppModel {
    var config: Config
    let library: Library
    let recording: RecordingController
    let jobs: Jobs
    let downloads: ModelDownloads
    let calendar: CalendarController
    /// The Reminders app's lists, for your to-dos (Settings › To-dos).
    let reminders = MacReminders()
    /// A command from a menu for the open meeting (Find, a tab, Copy…), which acts on it.
    var meetingRequest: MeetingRequest?
    /// What the open meeting last said it can do, for the menus outside it. See `meetingInView`.
    var meetingShowing: OpenMeeting?
    /// The window is too narrow for the sidebar, the meeting list, a meeting and Ask's column at once
    /// (ContentView): while Ask is open beside a meeting, the list folds away to make room.
    var askCrowdsList = false {
        didSet { listMayHaveChanged(was: listShown(selection, askOpen: ask.open, crowded: oldValue)) }
    }
    /// Rename… for a meeting, from any of its menus: the window asks for the new title.
    var renaming: TreeNode?
    /// Search (⌥⌘F, or its button over the meeting list) is open over the window.
    var searching = false
    /// Search's words and what they found, kept while it's closed: opening it again brings them back.
    var search = SearchState()
    /// File › New Folder: the sidebar asks for the new top-level folder's name. It waits here until the
    /// sidebar takes it, which is after the window has opened if it was closed.
    var wantsNewFolder = false
    /// The sidebar chose a screen with the other number of columns: the window's split view, and the
    /// sidebar in it, are made again, and the new sidebar takes the keyboard the old one had.
    @ObservationIgnored var sidebarKeepsKeyboard = false
    /// Where you are in the meeting that's open, kept by its view as you read. Not watched: it changes
    /// with every scroll.
    @ObservationIgnored var meetingPlace: MeetingPlace?
    /// That place as it was when the meeting list last folded away for Ask, or came back, for the
    /// meeting's view made again for it to go back to (listMayHaveChanged). Only for that: choosing
    /// anything (another meeting, a link to a moment) forgets it, and the new view lets go of it.
    @ObservationIgnored var foldedPlace: MeetingPlace?
    var selection: Selection? {
        didSet {
            if selection != oldValue { foldedPlace = nil }
            // The window's split view is about to be made again with the other number of columns: what
            // the one before saved mustn't be what the new one opens on (see ContentView).
            if listShown(oldValue, askOpen: ask.open, crowded: askCrowdsList) != listShown { forgetSavedColumns() }
            // This meeting has nothing to read away from a meeting, and the menu doesn't offer it there.
            if openMeetingPath == nil, ask.scope != ask.scope.withoutOpenMeeting { ask.scope = ask.scope.withoutOpenMeeting }
            // Kept for the next launch: Home, To-dos, People, a folder's page or a meeting. The other
            // screens don't last, and a person's page gives way to Home.
            let screen: String?
            switch selection {
            case .meeting(let path, _):
                lastMeeting = path
                screen = "meeting"
            case .home, .person: screen = "home"
            case .todos: screen = "todos"
            case .people: screen = "people"
            case .folder: screen = "folder"
            default: screen = nil
            }
            if let screen { UserDefaults.standard.set(screen, forKey: "lastScreen") }
            switch selection {
            case .new, .live: recordACallLeft = nil
            default: break
            }
        }
    }
    /// A folder or All meetings chosen, or a meeting open: the meeting list is beside it, unless Ask
    /// is open beside the meeting or the folder's page in a window without room for the list as well.
    var listShown: Bool { listShown(selection, askOpen: ask.open, crowded: askCrowdsList) }

    /// `folder`: the folder the list shows, when it isn't the one it shows now (it has just changed).
    private func listShown(_ selection: Selection?, askOpen: Bool, crowded: Bool, folder: String? = nil) -> Bool {
        switch selection {
        case .meeting: !(askOpen && crowded)
        // An empty folder and All meetings have no page, so Ask isn't beside them to make room for.
        case .folder: !(askOpen && crowded && hasPage(folder ?? self.folder))
        default: false
        }
    }

    /**
     * The meeting list folds away for Ask's column, or comes back, with the same meeting open. The
     * window's split view is made again for it, and the meeting's view with it: what the split view
     * before saved mustn't be what the new one opens on (see ContentView), and the meeting mustn't
     * jump again to where a link once took it, off the tab you've gone to since. The new view goes
     * back to where you were instead, with the recording still playing (foldedPlace).
     */
    private func listMayHaveChanged(was: Bool) {
        guard was != listShown else { return }
        forgetSavedColumns()
        if case .meeting(let path, _?) = selection { selection = .meeting(path) }
        // After the line above, which forgets any place left before.
        if let place = meetingPlace, place.path == openMeetingPath { foldedPlace = place }
    }

    /// The meeting that's open, if one is.
    var openMeetingPath: String? {
        if case .meeting(let path, _) = selection { path } else { nil }
    }

    /// Ask's column can show here: on Home once a meeting is saved, beside a meeting or a folder's
    /// page, or on the screen of a call being recorded (not one that couldn't be: there's nothing to
    /// ask about).
    var canAsk: Bool {
        switch selection {
        case .home, nil: !(library.tree?.allMeetings.isEmpty ?? true)
        case .meeting(let path, _): library.tree?.find(path)?.kind == .meeting
        case .folder: folderPage != nil
        case .live: askingAboutCall
        default: false
        }
    }

    /// On the call's screen, Ask's questions are about the call so far.
    var askingAboutCall: Bool { selection == .live && recording.live != nil && recording.recorderFailure == nil }

    /// Ask's column is showing in the window.
    var askShown: Bool { ask.open && canAsk }

    /// The Ask button, and Edit › Ask About Your Meetings (⌘L): Ask's column opens, or closes.
    func toggleAsk() {
        if askShown { ask.open = false } else { ask.show(meetingOpen: openMeetingPath != nil, folder: folderPage) }
    }

    /// The folder whose page is showing: one chosen in the sidebar, other than All meetings, with a
    /// meeting in it or in the folders inside it. An empty one has Record here instead.
    var folderPage: String? { selection == .folder && hasPage(folder) ? folder : nil }

    private func hasPage(_ folder: String) -> Bool {
        guard !folder.isEmpty, let node = library.tree?.find(folder), node.kind == .folder else { return false }
        return !node.allMeetings.isEmpty
    }

    /// A question asked on the call's screen: about the call as far as it has got now.
    func askAboutCall(_ question: String) {
        guard let call = recording.callSoFar() else { return }
        ask.sendDuringCall(question, call: call, config: config, downloads: downloads)
    }

    /// The folder the middle column lists.
    var folder = "" {
        didSet {
            UserDefaults.standard.set(folder, forKey: "lastFolder")
            // One folder can have a page where another has none, so Ask may fold the list away or
            // bring it back: the split view is made again (see `selection`).
            if listShown(selection, askOpen: ask.open, crowded: askCrowdsList, folder: oldValue) != listShown { forgetSavedColumns() }
        }
    }
    /// The meeting last open, kept while another screen shows: a recording discarded or cancelled comes back to it.
    private(set) var lastMeeting: String? { didSet { UserDefaults.standard.set(lastMeeting, forKey: "lastMeeting") } }
    private var history = History<Place>()
    /// Record a call as it was when a link in it was followed (its brief links to the meetings it's
    /// written from): Back returns to it, until it has, or another recording is begun.
    private var recordACallLeft: Place?
    /// The first read of the Meetings folder has put back where Oatcake was when it last closed.
    private var placeRestored = false
    /// The question on screen. One asked while it's up waits its turn: put in its place, the alert's
    /// buttons would answer a question it didn't show.
    private(set) var confirmation: Confirmation?
    private var waitingQuestions: [Confirmation] = []
    /// Markdown typed in meetings and not written yet, kept here rather than by the meeting's view so
    /// that quitting and updating can write it too (saveEdits).
    var edits = MeetingEdits()
    var toastText: String?
    /// The toast showing says something went wrong: it stays until it's clicked.
    var toastIsError = false
    let updater = Updater()
    let ask = AskChat()
    let briefs = CallBriefs()
    /// Photos and profiles from Gravatar for the people with an email address, for Avatar and a person's page:
    /// empty while Settings › People has Gravatar off.
    let photos = PersonPhotos()
    /// Turning off "Let other apps read my meetings", or "Let other apps add to my meetings", couldn't
    /// be saved, so apps can still do what it allowed.
    private(set) var mcpOffNotSaved = false
    /// What couldn't be saved turned adding off as well, so apps can still add as well as read.
    private(set) var mcpAddingOffNotSaved = false
    /// Why the settings couldn't be read at launch, until it has been shown.
    private var configProblem: String?
    private var timers: [Timer] = []
    private var toastTask: Task<Void, Never>?
    /// A read of the Meetings folder is under way, and another has been asked for since it began.
    private var refreshing = false
    private var refreshWanted = false
    /// The read under way hasn't begun reading: it waits a moment first (refresh()).
    private var readStarting = false
    /// Waiting for a read that starts after they asked (refreshed()).
    private var waitingForRead: [CheckedContinuation<Void, Never>] = []
    // Set by the menus as they're built; nothing on screen shows them.
    @ObservationIgnored var openMainWindow: (() -> Void)?
    @ObservationIgnored var openSettingsWindow: (() -> Void)?

    init() {
        // No settings yet: a first run, which makes the Meetings folder, so a fresh install works with
        // nothing to set up. After this it's made only when it's chosen in Settings: one that has gone
        // missing is said, not made again empty (Meetings.isMissing).
        let firstRun = !FileManager.default.fileExists(atPath: Paths.config.path)
        let (config, problem) = Config.loadWithProblem()
        if firstRun { try? FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true) }
        self.config = config
        configProblem = problem
        library = Library(root: config.meetingsRoot)
        downloads = ModelDownloads()
        calendar = CalendarController()
        jobs = Jobs(downloads: downloads, reminders: reminders)
        recording = RecordingController(calendar: calendar, downloads: downloads)
        wire()
    }

    /// Gives each part what it asks of the app, and of the other parts.
    private func wire() {
        let app = AppServices(config: { [unowned self] in self.config },
                              toast: { [unowned self] text, isError in self.toast(text, isError: isError) },
                              confirm: { [unowned self] in self.confirm($0) },
                              withdraw: { [unowned self] in self.endConfirmation($0) },
                              isAsking: { [unowned self] in self.isAsking($0) },
                              refresh: { [unowned self] in self.refresh() },
                              refreshed: { [unowned self] in await self.refreshed() },
                              showWindow: { [unowned self] in self.showWindow() },
                              selection: { [unowned self] in self.selection },
                              select: { [unowned self] in self.selection = $0 },
                              showFolder: { [unowned self] in self.backToMeetings() },
                              peopleChanged: { [unowned self] in self.photos.refresh() },
                              gravatarNames: { [unowned self] in self.photos.names })
        photos.config = { [unowned self] in self.config }
        photos.events = { [unowned self] in self.calendar.events }
        library.app = app
        recording.app = app
        jobs.app = app
        downloads.app = app
        calendar.app = app
        library.whenMoved = { [unowned self] from, to in self.moved(from: from, to: to) }
        // What Ask answered during the call now links to the meeting it was saved as.
        jobs.callSaved = { [unowned self] recording, meeting, start in self.ask.callSaved(recording, as: meeting, after: start) }
        jobs.isLive = { [unowned self] in self.recording.activeIDs.contains($0) }
        // A meeting saved without checking who's who keeps voice clips in Oatcake's own folder: they go with it.
        // Edits still waiting for them have nowhere to go.
        library.whenTrashed = { [unowned self] paths in
            self.jobs.tidySavedRecordings()
            self.edits.discard(paths)
        }
        // Ask opening or closing beside a meeting can fold the meeting list away or bring it back.
        ask.openChanged = { [unowned self] was in
            self.listMayHaveChanged(was: self.listShown(self.selection, askOpen: was, crowded: self.askCrowdsList))
        }
        calendar.changed = { [unowned self] in
            self.recording.updateMenuBar()
            // Someone new on an invite is looked up on Gravatar.
            self.photos.calendarChanged()
        }
        calendar.recordingEvent = { [unowned self] in self.recording.live?.eventId }
        recording.folderForEvent = { [unowned self] event in
            try self.library.meetings.folderForEvent(title: event.title, recurring: event.seriesId != nil, series: event.seriesId,
                                                     in: self.library.tree)
        }
        recording.summaryTemplateForEvent = { [unowned self] event in
            suggestedSummaryTemplate(for: event.title, series: event.seriesId, in: self.library.tree ?? self.library.meetings.tree(),
                                     config: self.config)
        }
        // The call's brief was for before it. It isn't carried into the call, and one still being
        // written would keep the language model busy as the call starts.
        recording.began = { [unowned self] event in self.briefs.forget(event) }
        recording.ended = { [unowned self] rec in
            self.jobs.progress[rec.id] = JobProgress()
            self.jobs.callEnded(rec.id)
        }
    }

    /// Why the settings couldn't be read at launch, once: Oatcake is on its defaults, and should say so.
    func takeConfigProblem() -> String? {
        defer { configProblem = nil }
        return configProblem
    }

    func start() {
        // Left by the Electron version: its secrets move into private.json, its speech models and
        // Chromium caches go. Once: after that there's nothing of its to find. (A secret that couldn't
        // be moved stays in its file, and this is tried again at the next launch.)
        if !UserDefaults.standard.bool(forKey: "electronCleanUpDone") {
            Secrets.migrateFromElectron()
            SpeechModels.removeOldModels()
            try? FileManager.default.removeItem(at: Paths.data.appendingPathComponent("Chromium"))
            if !FileManager.default.fileExists(atPath: Paths.data.appendingPathComponent("secrets.json").path) {
                UserDefaults.standard.set(true, forKey: "electronCleanUpDone")
            }
        }
        // Kept in the Keychain by 0.4.0 to 0.5.2: the calendar's address moves to private.json, once.
        if movesFromKeychain, !UserDefaults.standard.bool(forKey: keychainMoveDone), Secrets.moveFromKeychain() {
            UserDefaults.standard.set(true, forKey: keychainMoveDone)
        }
        Secrets.forgetRetired()
        // The recording permissions given to earlier versions are withdrawn, to be asked for again by
        // this one (Recordings.withdrawEarlierPermissions). Once, and only by a copy whose signature
        // says which versions it stands for: a development build's doesn't. Tried again at the next
        // launch if it couldn't be done.
        if !UserDefaults.standard.bool(forKey: "earlierPermissionsWithdrawn"), let id = Bundle.main.bundleIdentifier {
            let bundle = Bundle.main.bundleURL
            Task.detached {
                guard let requirement = try? Update.designatedRequirement(bundle), requirement.contains("CFBundleShortVersionString") else { return }
                if Recordings.withdrawEarlierPermissions(of: id) { UserDefaults.standard.set(true, forKey: "earlierPermissionsWithdrawn") }
            }
        }
        // A language model left running by a copy of Oatcake that didn't get to stop it.
        ModelServer.stopLeftover()
        jobs.tidySavedRecordings()
        // After the clear-up above, which a script queued here waits for.
        jobs.takeUpWhatWasLeft()
        // What's left of a file that was being imported when Oatcake last quit.
        Recordings.clearUnfinishedImports()

        recording.resumeRecordings()
        library.watchMeetings()
        // The library is read by refresh() below, off the main thread, so a big one doesn't hold up the window.
        jobs.pending = Recordings.waiting(except: recording.activeIDs)
        jobs.unchecked = Recordings.unchecked()
        // Where Oatcake was is put back once that read is in (restorePlace).
        refresh()
        // With the switch off, this asks nothing and clears away anything fetched that was left on disk.
        photos.refresh()
        calendar.start()
        timers.append(Timer.common(every: 30) { _ in
            Task { @MainActor in
                self.calendar.now = Date()
                self.library.countTodosIfNewDay()
                self.calendar.checkReminders()
                self.recording.updateMenuBar()
                self.photos.refreshIfStale()
                // The language model gives its memory back after ten minutes with nothing to write.
                await ModelServer.shared.stopIfIdle(for: 600)
            }
        })
        recording.startChecks()
        recording.menuBar.stop = { [weak self] in self?.stopFromMenuBar() }
        recording.menuBar.pause = { [weak self] paused in self?.recording.setPaused(paused) }
        recording.menuBar.open = { [weak self] in self?.showWindow() }
        recording.menuBar.record = { [weak self] in self?.newRecording() }
        recording.menuBar.settings = { [weak self] in self?.showSettings() }
        recording.menuBar.openEvent = { [weak self] event in self?.openEvent(event) }
        recording.updateMenuBar()
        updater.start(autoCheck: { [weak self] in self?.config.updateCheck ?? false },
                      busy: { [weak self] in self?.whyUpdateWaits() })
    }

    // MARK: - Meetings folder

    /// Reads the Meetings folder and the recordings again, for every part that shows them.
    func refresh() {
        // One read at a time. However many more are asked for while it runs, there's one more after
        // it: that one sees everything that changed, and no earlier read can land on top of a later one.
        if refreshing {
            // Asked for again before it has begun reading, it's the same read.
            if !readStarting { refreshWanted = true }
            return
        }
        refreshing = true
        readStarting = true
        Task {
            // A change Oatcake makes asks for a read, and the folder watcher tells of that same write a
            // few milliseconds later: waiting a moment lets that join this read, rather than ask for a
            // second one after it. Whatever is told once it has begun reading still asks for another.
            try? await Task.sleep(for: .milliseconds(50))
            readStarting = false
            read()
        }
    }

    private func read() {
        let meetings = library.meetings
        // This read sees everything those waiting asked for; anyone asking from now on waits for the next.
        let waiting = waitingForRead
        waitingForRead = []
        let live = recording.activeIDs
        let shown = library.tree
        let changedOnDisk = library.takeChangedOnDisk()
        let previousItems = library.todoItems
        // With to-dos turned off nothing shows them, so their files aren't read (saveConfig reads
        // them again when they're turned on).
        let todosOn = config.todosEnabled
        Task {
            let (missing, tree, pending, unchecked, todos, items) = await Task.detached {
                let missing = meetings.isMissing
                // The folder is walked once: the to-dos are read from the tree just built, and only
                // the meetings whose to-dos changed have their due dates worked out again.
                let tree = meetings.tree()
                let todos = todosOn ? meetings.allTodos(in: tree) : []
                return (missing, tree == shown ? nil : tree, Recordings.waiting(except: live), Recordings.unchecked(),
                        todos, allTodoItems(todos, reusing: previousItems))
            }.value
            refreshing = false
            defer {
                for continuation in waiting { continuation.resume() }
                if refreshWanted {
                    refreshWanted = false
                    refresh()
                }
            }
            // Another Meetings folder was chosen while this one was being read: its read is on its way.
            guard library.meetings === meetings else { return }
            let previous = library.tree
            // A folder's page comes or goes with what's read (its last meeting moved away, or one
            // added), and with it the list Ask folds away: the split view is made again (see `selection`).
            let listWas = listShown
            // Without animation: the sidebar's outline animates rows in when a section (Needs review)
            // appears, and leaves a stray copy of an expanded folder's selected row behind.
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                self.library.landed(tree, changedOnDisk: changedOnDisk, missing: missing)
                // Without what's live now, not only what was when the read began: a call started
                // meanwhile looks like a recording waiting until its recorder has said it's there.
                let liveNow = self.recording.activeIDs
                self.jobs.pending = pending.filter { !liveNow.contains($0.id) }
                self.jobs.unchecked = unchecked
                self.library.setTodos(todos, items: items)
                // In the same transaction as the read it follows. Set after it, under another, the
                // screen being put back was sometimes never shown: SwiftUI brings the window up to
                // date with the first transaction before it takes a change under a second, and does
                // that while the change is being announced, before it's made. The pane was worked
                // out again then, from the screen as it still was, and not again afterwards.
                if !self.placeRestored, let tree = self.library.tree {
                    self.placeRestored = true
                    self.restorePlace(in: tree)
                } else if let tree {
                    // nil: the same tree as before, so nothing has gone.
                    self.keepPlace(previous: previous, tree: tree)
                }
                if self.listShown != listWas { forgetSavedColumns() }
            }
            jobs.startWaiting()
            jobs.updateBadge()
        }
    }

    /// Reads the Meetings folder and the recordings again, and returns once what's read is in place.
    func refreshed() async {
        await withCheckedContinuation { continuation in
            waitingForRead.append(continuation)
            refresh()
        }
    }

    /// Writes the Markdown edits waiting to be saved, in one meeting or in all. An edit whose file was
    /// changed meanwhile is put beside it, and that's said; one that can't be written stays waiting.
    @discardableResult
    func saveEdits(in meeting: String? = nil) -> [MeetingEdits.Outcome] {
        let outcomes = edits.save(to: library.meetings, in: meeting)
        for case .setAside(let key, let name) in outcomes {
            toast("\(key.file.rawValue) changed while you were typing in it, so Oatcake didn’t save over it. What you typed is in “\(name)”, beside it in the meeting’s folder.",
                  isError: true)
        }
        return outcomes
    }

    /// Where Oatcake was when it last closed: the folder listed, and Home, To-dos, People, the folder's
    /// page or the meeting that was open (on the tab last chosen). One that has gone since gives way
    /// to the nearest folder, or Home.
    private func restorePlace(in tree: TreeNode) {
        let defaults = UserDefaults.standard
        folder = nearestFolder(defaults.string(forKey: "lastFolder") ?? "", in: tree)
        lastMeeting = defaults.string(forKey: "lastMeeting").flatMap { tree.find($0)?.kind == .meeting ? $0 : nil }
        // A recording picked up again has opened its live view already.
        guard selection == nil else { return }
        switch defaults.string(forKey: "lastScreen") {
        case "todos" where config.todosEnabled: selection = .todos
        case "people": selection = .people
        case "folder" where !folder.isEmpty: selection = .folder
        case "meeting": selection = lastMeeting.map { .meeting($0) } ?? .home
        default: selection = .home
        }
    }

    /// After a new read of the Meetings folder: a folder or meeting that was there before and has gone
    /// (moved to the Trash, renamed or deleted in Finder, another Meetings folder chosen) isn't kept as
    /// if it were still there. One that isn't there yet (just saved, renamed in Oatcake) is left: the
    /// read that has it is on its way.
    private func keepPlace(previous: TreeNode?, tree: TreeNode) {
        let gone = { (path: String) in previous?.find(path) != nil && tree.find(path) == nil }
        if gone(folder) { folder = nearestFolder(folder, in: tree) }
        if let meeting = lastMeeting, gone(meeting) { lastMeeting = nil }
        if case .meeting(let path, _) = selection, gone(path) { selection = .folder }
    }

    /// Follows a link to a meeting (a to-do's, a citation in Ask, a search result…), into its folder's
    /// list. Back (⌘[) returns to where you were.
    func openMeeting(_ path: String, jump: Jump? = nil) {
        guard library.tree?.find(path)?.kind == .meeting else { return }
        if let here {
            history.leave(here)
            if case .new = here.selection { recordACallLeft = here }
        }
        folder = parentOf(path)
        selection = .meeting(path, jump: jump)
    }

    /// Where you are, as Back and Forward keep it: a meeting without the jump it was opened with.
    private var here: Place? {
        guard var selection else { return nil }
        if case .meeting(let path, _) = selection { selection = .meeting(path) }
        return Place(selection: selection, folder: folder)
    }

    private func stillThere(_ place: Place) -> Bool {
        switch place.selection {
        case .meeting(let path, _): library.tree?.find(path)?.kind == .meeting
        case .home, .people: true
        case .todos: config.todosEnabled
        case .folder: library.tree?.find(place.folder)?.kind == .folder
        case .live: recording.live != nil
        case .job(let id): jobs.pending.contains { $0.id == id } || jobs.unchecked.contains { $0.id == id }
        // Someone whose meetings have all gone since still has a page, which says so.
        case .person: true
        // A New recording gone back to would be a new one, so only the one a link was just followed
        // from is: what's kept for its call (prep notes, a brief) is there again.
        case .new: place == recordACallLeft && recording.live == nil
        }
    }

    var canGoBack: Bool { here.map { history.canGoBack(from: $0, where: stillThere) } ?? false }
    var canGoForward: Bool { here.map { history.canGoForward(from: $0, where: stillThere) } ?? false }

    func goBack() {
        guard let here, let place = history.goBack(from: here, where: stillThere) else { return }
        go(to: place)
    }

    func goForward() {
        guard let here, let place = history.goForward(from: here, where: stillThere) else { return }
        go(to: place)
    }

    private func go(to place: Place) {
        showWindow()
        // The folder may have gone since, though the meeting is still there.
        folder = library.tree.map { nearestFolder(place.folder, in: $0) } ?? place.folder
        selection = place.selection
    }

    /// New recording's Cancel: back to where you were before it (Home, a meeting…), as Back goes.
    func cancelNewRecording() {
        if canGoBack { goBack() } else { backToMeetings() }
    }

    /// Back from a screen that's done with (a recording discarded or cancelled): to the meeting that
    /// was open, in the list that was showing; failing that, the folder as choosing it shows it.
    func backToMeetings() {
        if let lastMeeting, library.tree?.find(lastMeeting)?.kind == .meeting {
            selection = .meeting(lastMeeting)
        } else {
            openFolder(folder)
        }
    }

    /// Opens a meeting picked in the middle column, which stays as it is (all meetings, a folder, or
    /// search results) rather than switching to the meeting's own folder. Picked beside the folder's
    /// page, Back (⌘[) returns to the page: choosing the folder again in the sidebar does nothing, as
    /// it's still the one chosen.
    func selectMeeting(_ path: String) {
        guard library.tree?.find(path)?.kind == .meeting else { return }
        if selection == .folder, let here { history.leave(here) }
        selection = .meeting(path)
    }

    /// ⌥⌘F: search, over whatever is open.
    func searchMeetings() {
        showWindow()
        searching = true
    }

    /// A tag's chip in a meeting's header: search, over the window, for the meetings with that tag
    /// (`tag:`). The chip is in the window, so it's in front already.
    func searchTag(_ tag: String) {
        search.query = tagSearch(tag)
        searching = true
    }

    /// What the open meeting said it can do, while it's still the one open.
    var meetingInView: OpenMeeting? {
        guard case .meeting(let path, _) = selection, meetingShowing?.path == path else { return nil }
        return meetingShowing
    }

    /// Edit › Ask a Saved Question: asked about the open meeting, or from Home or a folder's page, as
    /// choosing it on Ask's field would.
    func askSaved(_ question: SavedQuestion) {
        guard ask.running == nil else { return }
        showWindow()
        if askingAboutCall { return askAboutCall(question.question.trimmed) }
        let meeting: String? = if case .meeting(let path, _) = selection { path } else { nil }
        // Opened first, so a conversation that starts here starts on the folder, as the Ask button's does.
        ask.show(meetingOpen: meeting != nil, folder: folderPage)
        ask.send(question.question.trimmed, meeting: meeting, config: config, downloads: downloads, meetings: library.meetings)
    }

    /// Asks the open meeting to do something chosen from a menu outside it.
    func request(_ command: MeetingCommand) {
        showWindow()
        meetingRequest = MeetingRequest(command: command)
    }

    /// A folder chosen in the sidebar: its meetings in the list, beside its page. All meetings has no
    /// page (Home, To-dos and People sum up everything), so it opens its newest meeting.
    func openFolder(_ path: String) {
        folder = path
        if path.isEmpty, let first = newestIn(library.tree?.find(path), 1).first {
            selection = .meeting(first.path)
        } else {
            selection = .folder
        }
    }

    /// A folder or meeting now lives at `to` (renamed or moved).
    func moved(from: String, to: String) {
        let remap = { (p: String) in remapped(p, from: from, to: to) }
        folder = remap(folder)
        lastMeeting = lastMeeting.map(remap)
        jobs.moved(remap)
        edits.moved(remap)
        // A call being recorded or waiting to be saved goes where its folder is now, and its screen says so.
        Recordings.folderMoved(from: from, to: to)
        if let folder = recording.live?.folder { recording.live?.folder = remap(folder) }
        if case .folder(let asked) = ask.scope { ask.scope = .folder(remap(asked)) }
        if case .meeting(let p, let jump) = selection { selection = .meeting(remap(p), jump: jump) }
        refresh()
    }

    /// Move to Trash, from the meeting list or any meeting's menu. When the open meeting goes, the next
    /// one in the list opens, as in Mail, so the keyboard carries on from there.
    func trash(_ nodes: [TreeNode]) {
        let listed = listedIn(library.tree?.find(folder) ?? library.tree).map(\.path)
        // Several are asked about first, so what went is known only once they've gone.
        library.trash(nodes) { [self] trashed in
            let gone = Set(trashed)
            if case .meeting(let open, _) = selection, gone.contains(open) {
                selection = rowAfterRemoving(gone, from: listed).map { .meeting($0) } ?? .folder
            }
        }
    }

    /// Carry On Recording, from a meeting's menu: records more of a call that's saved already, and it's
    /// saved into that meeting when it's done (saveMeeting). The call's screen opens as for any call,
    /// under the meeting's title and in its folder, and Back goes back to where you were.
    func carryOn(_ node: TreeNode) {
        guard let id = node.recording, recording.live == nil else { return }
        let before = here
        let me = config.myName.trimmed.isEmpty ? "Me" : config.myName.trimmed
        // The people in it so far are offered as names in Who's who, as an invite's are: not you, and
        // not a voice nobody named.
        let people = node.participants.filter { $0 != me && $0 != "Several people" && $0.range(of: #"^Voice \d+$"#, options: .regularExpression) == nil }
        do {
            try recording.startRecording(title: meetingTitle(node), folder: parentOf(node.path),
                                         options: .init(series: node.series, attendees: people, summaryTemplate: node.summaryTemplate,
                                                        calendarIDs: node.calendarIDs ?? [], carriesOn: CarryOn(meeting: node.path, recording: id)))
            if let before, before.selection != .live { history.leave(before) }
            showWindow()
        } catch {
            toast(error.localizedDescription, isError: true)
        }
    }

    /// File › Import Recording… and Settings › Storage: an audio or video file becomes a recording.
    /// Its meeting goes into the folder that's showing, as a new recording's does, unless Who's who
    /// is given another.
    func importRecording() {
        Task { await library.importRecording(into: folder) }
    }

    /// The sentence that says a call is being recorded goes on the clipboard, to paste into the call's
    /// chat. Oatcake sends nothing itself: it has no part in the call.
    func copyRecordingNotice() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(config.recordingNoticeText, forType: .string)
        // Copied during a call, from wherever: its screen stops asking for it.
        recording.answerNotice()
        toast("Copied. Paste it into the call’s chat.")
    }

    /// A passing note at the bottom of the window. One that says something went wrong stays until
    /// it's clicked (or another note takes its place), so it isn't gone before it's been read. Each is
    /// read out by VoiceOver, which never sees the note itself; one that says something went wrong,
    /// before anything else it's saying.
    func toast(_ text: String, isError: Bool = false) {
        withAnimation {
            toastText = text
            toastIsError = isError
        }
        toastTask?.cancel()
        toastTask = isError ? nil : Task {
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled { withAnimation { toastText = nil } }
        }
        announce(text, priority: isError ? .high : .medium)
    }

    func confirm(_ question: Confirmation) {
        if confirmation == nil { confirmation = question } else { waitingQuestions.append(question) }
    }

    /// The question is on screen, or waiting to be.
    func isAsking(_ id: Confirmation.ID) -> Bool {
        confirmation?.id == id || waitingQuestions.contains { $0.id == id }
    }

    /// A question has been answered, or taken back because what it asked about was settled another
    /// way. The next one waiting is asked a moment later, once the alert has gone.
    func endConfirmation(_ id: Confirmation.ID) {
        waitingQuestions.removeAll { $0.id == id }
        guard confirmation?.id == id else { return }
        confirmation = nil
        guard !waitingQuestions.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if confirmation == nil, !waitingQuestions.isEmpty { confirmation = waitingQuestions.removeFirst() }
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        withAnimation { toastText = nil }
    }

    // MARK: - Settings

    func saveConfig(_ new: Config) {
        // The Meetings folder only changes through the folder picker.
        var saved = new
        saved.outputDir = config.outputDir
        // A control that sets what it already shows (a picker redrawn, a field losing focus) changes nothing.
        guard saved != config else { return }
        // Turning MCP on approves the Meetings folder as it is now: one put in its place later isn't read.
        let mcpChanged = saved.mcpEnabled != config.mcpEnabled
        saved.mcpApprovedRoot = mcpChanged
            ? (saved.mcpEnabled ? try? MCPServer.RootIdentity.approve(saved.meetingsRoot) : nil)
            : config.mcpApprovedRoot
        // Adding goes with reading: turned on again later, apps may read, and adding waits to be asked for.
        if !saved.mcpEnabled { saved.mcpWritesEnabled = false }
        let writesOff = config.mcpWritesEnabled && !saved.mcpWritesEnabled
        let photosChanged = saved.gravatarPhotos != config.gravatarPhotos
        let todosTurnedOn = saved.todosEnabled && !config.todosEnabled
        config = saved
        persistSettings(disablingMCP: (mcpChanged && !saved.mcpEnabled) || writesOff, disablingAdding: writesOff)
        recording.settingsChanged(saved)
        // Turned on: Gravatar is asked. Turned off: whatever is still being asked is stopped, and what was fetched is deleted.
        if photosChanged { photos.refresh() }
        // To-dos turned off while their page is open: back to the meetings.
        if !saved.todosEnabled, selection == .todos { openFolder(folder) }
        // Turned on: the to-dos, unread while they were off (refresh), are read now, and what shows
        // them as it reads the disk (People) is told, as it is when a file changes.
        if todosTurnedOn {
            Task {
                await refreshed()
                library.diskVersion += 1
            }
        }
    }

    /// Upcoming's Ignore: this occurrence, or with `series` every occurrence of its recurring event, is
    /// left out of Upcoming, the menu bar, reminders and call notices. Only in Oatcake: the calendar
    /// isn't changed. Settings › Calendars lists them, to bring one back. Ones that have ended are
    /// forgotten as this is saved.
    func ignore(_ event: CalendarEvent, series: Bool) {
        guard let item = series ? IgnoredEvent.series(of: event) : .occurrence(event) else { return }
        saveConfig(with(config) {
            $0.ignoredCalendarEvents = withoutEnded($0.ignoredCalendarEvents, now: Date()).filter { !$0.covers(item) } + [item]
            $0.pruneDismissedIgnoreSuggestions()
        })
        toast(series ? "Ignoring “\(event.title)” from now on" : "Ignoring “\(event.title)” on \(dayAndTime(event.startDate))")
    }

    func stopIgnoring(_ item: IgnoredEvent) {
        saveConfig(with(config) {
            $0.ignoredCalendarEvents = withoutEnded($0.ignoredCalendarEvents, now: Date()).filter { !$0.covers(item) }
            $0.pruneDismissedIgnoreSuggestions()
        })
    }

    /// Saves the microphone choice and switches any running recording to it.
    func setMic(_ mic: MicChoice?) {
        var c = config
        c.mic = mic
        saveConfig(c)
    }

    func retrySavingMCPOff() {
        guard mcpOffNotSaved, !config.mcpEnabled || !config.mcpWritesEnabled else { return }
        persistSettings(disablingMCP: true)
    }

    private func persistSettings(disablingMCP: Bool = false, disablingAdding: Bool = false, movingLibrary: Bool = false) {
        do {
            try config.save()
            mcpOffNotSaved = false
            mcpAddingOffNotSaved = false
        } catch {
            if disablingMCP { mcpOffNotSaved = true }
            if disablingAdding { mcpAddingOffNotSaved = true }
            let detail = movingLibrary ? ", so Oatcake will be back on the old folder next time" : ""
            toast("Couldn’t save your settings\(detail): \(error.localizedDescription)", isError: true)
        }
    }

    func chooseMeetingsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Into the folder they were typed in, before it's another.
        saveEdits()
        config.outputDir = url.path
        config.mcpApprovedRoot = config.mcpEnabled ? try? MCPServer.RootIdentity.approve(config.meetingsRoot) : nil
        persistSettings(movingLibrary: true)
        library.open(url)
        refresh()
    }

    /// Whether this copy moves the calendar's address out of the Keychain. Not a development copy
    /// pointed at another data folder: it would copy your real address into that folder, and its
    /// flag (in the UserDefaults it shares with your own copy) would stop your own copy's move.
    private var movesFromKeychain: Bool { ProcessInfo.processInfo.environment["OATCAKE_DATA_DIR"] == nil }
    private let keychainMoveDone = "secretsMovedFromKeychain"

    // MARK: - Around the window

    /// A clicked reminder: New recording for its event, unless a call is already being recorded.
    func openEvent(_ event: CalendarEvent) {
        showWindow()
        leave(for: recording.live != nil ? .live : .new(event))
    }

    func showWindow() {
        // Restore the Dock icon and app menus when coming back from menu-bar-only mode.
        if NSApp.activationPolicy() == .accessory { NSApp.setActivationPolicy(.regular) }
        NSApp.activate()
        // A window in the Dock isn't visible, but it's there to bring back.
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" && ($0.isVisible || $0.isMiniaturized) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
    }

    /// Menu bar › Settings: the Settings window, without the main one. Oatcake may be running in the
    /// menu bar only, out of the Dock: its Dock icon and menus come back first, as they do for its window.
    func showSettings() {
        if NSApp.activationPolicy() == .accessory { NSApp.setActivationPolicy(.regular) }
        NSApp.activate()
        openSettingsWindow?()
    }

    private var mainWindowIsUp: Bool { NSApp.windows.contains { $0.identifier?.rawValue == "main" && $0.isVisible } }

    /// Stop Recording…, in the menu bar item or the Recording menu: asks first, as the window's Stop
    /// does, and the question is asked in the window, which comes forward. A window that was closed
    /// has to be there before anything can be asked in it, so the question waits for it. If no window
    /// comes, the recording is stopped: that's what was chosen, and it mustn't carry on with you
    /// thinking it had ended. A call that ends while the window comes (it stopped by itself, say) is
    /// asked nothing about.
    func stopFromMenuBar() {
        let wasUp = mainWindowIsUp
        let call = recording.live?.id
        showWindow()
        if wasUp { return recording.confirmStop() }
        let stillRecording = { [unowned self] in call != nil && recording.live?.id == call && recording.recorderFailure == nil }
        Task {
            for _ in 0..<30 where !mainWindowIsUp { try? await Task.sleep(for: .milliseconds(100)) }
            guard stillRecording() else { return }
            guard mainWindowIsUp else {
                await recording.stopLive()
                return
            }
            // The window is there a moment before what's in it is.
            try? await Task.sleep(for: .milliseconds(300))
            if stillRecording() { recording.confirmStop() }
        }
    }

    /// New recording (⌘N, the sidebar button, the menu bar): the screen to start one, or the call already being recorded.
    func newRecording(_ event: CalendarEvent? = nil) {
        showWindow()
        leave(for: recording.live != nil ? .live : .new(event))
    }

    /// Follows a person's name or avatar (in a meeting, on a to-do, on the People page) to their
    /// page, in the main window, which comes forward. Back (⌘[) returns to where you were. The page
    /// is kept by their name without a note in brackets after it, so "Jane Doe (Acme)" and "Jane Doe"
    /// are one place to go back to, as they're one page.
    func openPerson(_ name: String) {
        guard !name.trimmed.isEmpty else { return }
        showWindow()
        leave(for: .person(plainName(name)))
    }

    /// To another screen, which Back (and New recording's Cancel) comes back from.
    private func leave(for screen: Selection) {
        if screen != selection, let here { history.leave(here) }
        selection = screen
    }

    // MARK: - Status

    /// Work that closing the window shouldn't end: anything an update waits for, a model on its way
    /// down, and a read of the recordings under way (a call that has just stopped is no longer being
    /// recorded, but isn't being analysed until that read finds it).
    var hasWorkInFlight: Bool { refreshing || busyReason != nil || downloads.isDownloading }

    /// What quitting now would interrupt or lose, as a question to ask first; nil when it would do
    /// neither. Edits waiting to be saved are written before this is asked (saveEdits), so only those
    /// that couldn't be are counted. (The updater's own quit never gets here with one: it checks
    /// `whyUpdateWaits`, which covers the rest, just before it quits.)
    var quitQuestion: (title: String, text: String, ok: String)? {
        if let live = recording.live, recording.recorderFailure == nil {
            return ("Stop recording and quit?",
                    "Oatcake is recording “\(live.title)”. Quitting stops recording. What’s been recorded so far is transcribed the next time you open Oatcake.",
                    "Stop recording and quit")
        }
        var doing: [String] = []
        var after: [String] = []
        if jobs.saving > 0 { doing.append("saving a meeting") }
        if jobs.isAnalysingAny {
            doing.append("transcribing a call")
            after.append("Transcribing starts again the next time you open Oatcake.")
        }
        if !jobs.summarising.isEmpty {
            doing.append("writing a summary")
            if jobs.isWritingMeetingSummary { after.append("A summary that isn’t finished can be written later, with Write summary in its meeting.") }
        }
        // A part's isn't: Write summary only shows on a meeting with no summary. It's kept, and taken up
        // again at the next launch (Jobs.takeUpWhatWasLeft), one that couldn't be written too: so that
        // one is no reason to ask by itself, or to hold up an update.
        if jobs.hasPartsOwed {
            after.append("A part carried on whose summary isn’t written yet has its summary and to-dos written the next time you open Oatcake.")
        }
        if jobs.tidyingRuns > 0 {
            doing.append("putting a saved call’s audio into its meeting")
            after.append("Audio that isn’t in its meeting yet goes in the next time you open Oatcake.")
        }
        if jobs.afterSaveQueued > 0 {
            doing.append("running your script or Shortcut for a saved meeting")
            after.append("One that hasn’t started yet runs the next time you open Oatcake.")
        }
        if !jobs.drafting.isEmpty {
            doing.append("writing a draft for sharing")
            after.append("A draft that isn’t finished can be written later, with Draft for Sharing… in its meeting.")
        }
        if ask.running != nil {
            doing.append("answering a question")
            after.append("You can ask it again the next time you open Oatcake.")
        }
        if briefs.isWriting {
            doing.append("writing a brief for a call")
            after.append("A brief that isn’t finished can be written again on Record a call.")
        }
        if let importing = library.importing {
            doing.append("importing from \(importing)")
            after.append("Importing again carries on with the meetings that didn’t come in.")
        }
        if let importing = library.importingRecording {
            doing.append("importing “\(importing.title)”")
            after.append("A file that isn’t fully imported is left out. Import it again the next time you open Oatcake.")
        }
        // Typed, and kept nowhere that outlasts Oatcake.
        var lost: [String] = []
        if let title = notesOfCallNotRecorded { lost.append("the notes you’ve typed for “\(title)”, a call that wasn’t recorded") }
        if edits.hasFailed(in: library.meetings) { lost.append("edits that couldn’t be saved") }
        // Not while an update is under way: it said so before it started, and its quit isn't asked again.
        if updater.installing == nil, jobs.hasNamesTyped { lost.append("the names you’ve typed in Who’s who") }
        guard !doing.isEmpty || !lost.isEmpty else { return nil }
        func listed(_ items: [String]) -> String { items.count > 1 ? items.dropLast().joined(separator: ", ") + " and " + items.last! : items[0] }
        let text = [doing.isEmpty ? nil : "Oatcake is \(listed(doing)).", lost.isEmpty ? nil : "Quitting loses \(listed(lost))."].compactMap { $0 } + after
        return ("Quit Oatcake?", text.joined(separator: " "), "Quit")
    }

    /// The title of the call on the live screen that couldn't be recorded, when notes have been typed
    /// for it: quitting deletes it, notes and all, as Close does.
    private var notesOfCallNotRecorded: String? {
        guard let live = recording.live, recording.recorderFailure != nil,
              recording.liveNotes[live.id]?.contains(where: { !$0.text.trimmed.isEmpty }) == true else { return nil }
        return live.title
    }

    /// Why an update has to wait, if it does.
    var busyReason: String? {
        if recording.isRecording { return "Oatcake is recording a call. Install the update after you stop." }
        if jobs.saving > 0 { return "Oatcake is saving a meeting. Try again in a moment." }
        if jobs.tidyingRuns > 0 { return "Oatcake is putting a saved call’s audio into its meeting. Try again in a moment." }
        if jobs.afterSaveQueued > 0 { return "Oatcake is running your script or Shortcut for a saved meeting. Install the update when it’s done." }
        if jobs.isAnalysingAny { return "Oatcake is transcribing a call. Install the update when it’s done." }
        if !jobs.summarising.isEmpty { return "Oatcake is writing a summary. Try again in a moment." }
        if !jobs.drafting.isEmpty { return "Oatcake is writing a draft for sharing. Try again in a moment." }
        if ask.running != nil { return "Oatcake is answering a question. Try again in a moment." }
        if briefs.isWriting { return "Oatcake is writing a brief for a call. Try again in a moment." }
        if library.importing != nil { return "Oatcake is importing meetings. Install the update when it’s done." }
        if library.importingRecording != nil { return "Oatcake is importing a recording. Install the update when it’s done." }
        return nil
    }

    /// The updater asks this as it starts and again just before it quits. Edits waiting to be saved are
    /// written first. Any that can't be, and notes typed for a call that wasn't recorded, would be lost,
    /// so they're reasons to wait too: unlike `busyReason`, they don't end by themselves, so closing the
    /// window doesn't wait for them (quitting asks instead).
    private func whyUpdateWaits() -> String? {
        saveEdits()
        if edits.hasFailed(in: library.meetings) { return "Oatcake couldn’t save some edits to a meeting. Choose Try again in the meeting, then install the update." }
        if let title = notesOfCallNotRecorded {
            return "Installing the update would delete the notes you’ve typed for “\(title)”, a call that wasn’t recorded. Copy them somewhere else and close the call first."
        }
        return busyReason
    }
}
