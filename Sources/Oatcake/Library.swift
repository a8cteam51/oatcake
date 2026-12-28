// The Meetings folder as the window shows it: its folders and meetings, their to-dos, and everything
// that renames, moves, trashes, reads or writes them. Imports from Granola and Quill land here too,
// and a file imported as a recording starts here.

import AppKit
import OatcakeCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class Library {
    /// What this part asks of the app around it.
    var app = AppServices()
    /// A folder or meeting now lives somewhere else: whatever knew it by its old path follows it.
    var whenMoved: @MainActor (_ from: String, _ to: String) -> Void = { _, _ in }
    /// Meetings (or folders) have gone to the Trash, by their paths: what was kept for them elsewhere can go too.
    var whenTrashed: @MainActor (_ paths: [String]) -> Void = { _ in }
    /// Undo has put some of them back.
    var whenPutBack: @MainActor () -> Void = {}
    private var config: Config { app.config() }
    private func toast(_ text: String, isError: Bool = false) { app.toast(text, isError) }
    private func refresh() { app.refresh() }
    private func moved(from: String, to: String) { whenMoved(from, to) }

    private(set) var meetings: Meetings
    var tree: TreeNode? {
        didSet {
            tagGroups = tree.map(OatcakeCore.tagGroups) ?? []
            categoryGroups = tree.map(OatcakeCore.categoryGroups) ?? []
            tags = tagGroups.map(\.group.name)
            categories = categoryGroups.map(\.group.name)
            meetingCount = tree?.allMeetings.count ?? 0
        }
    }
    /// Every tag the meetings have (tagsInUse), worked out when the tree is read rather than each time
    /// a tag being typed is completed from them.
    private(set) var tags: [String] = []
    /// Every category the meetings have (categoriesInUse), worked out with them.
    private(set) var categories: [String] = []
    /// The same tags and categories, each with how many meetings: the sidebar's Tags and Categories.
    private(set) var tagGroups: [GroupCount] = []
    private(set) var categoryGroups: [GroupCount] = []
    /// How many meetings there are, in every folder: All meetings' count in the sidebar. Counted when
    /// the tree is read, not each time the sidebar is drawn (a click on a meeting, the half-minute tick).
    private(set) var meetingCount = 0
    /// What changed in the Meetings folder, as the latest read to find a change found it. What shows
    /// some meetings' files reads them again when it touches them (MeetingsChange.touches); search,
    /// which reads them all, goes again for any.
    private(set) var change = MeetingsChange()
    /// What macOS has told of since the last read began, by path in the Meetings folder, for the
    /// next read; nil when anything may have changed.
    @ObservationIgnored private var told: Set<String>? = []
    /// The folders macOS has said were renamed or moved within the Meetings folder since the last read
    /// began, and where to, in the order it said, for what's kept by path to follow (renamesToFollow).
    @ObservationIgnored private var renamed: [Renamed] = []
    /// Every meeting's to-dos as last read, and what's worked out from them when they're read (not
    /// each time something that shows them is redrawn): each to-do as an item, and the sidebar's counts.
    private(set) var todoMeetings: [MeetingTodos] = []
    private(set) var todoItems: [TodoItem] = []
    private(set) var todoCounts: (open: Int, overdue: Int) = (0, 0)
    /// The day the counts were made on: what's overdue changes at midnight.
    private var countedOn = Date.distantPast
    /// What the last import from Granola or Quill, or of a recording, did, in words, and whether it
    /// failed. Kept here rather than in Settings' row, so it's still there if Settings was closed while it ran.
    var importOutcomes: [String: (text: String, failed: Bool)] = [:]
    /// The Meetings folder isn't there (moved or renamed in Finder, or on a drive that isn't plugged
    /// in), as the last read found it: the window says so until it's back or another is chosen.
    private(set) var isMissing = false
    private var watcher: FolderWatcher?
    @ObservationIgnored private var drives: [NSObjectProtocol] = []

    init(root: URL) {
        meetings = Meetings(root: root)
    }

    /// The Meetings folder is somewhere else from now on, chosen in Settings: made if it isn't there,
    /// as on a first run. Otherwise it's never made by Oatcake (Meetings.isMissing).
    func open(_ root: URL) {
        orLog(.files, "Making the Meetings folder") { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        meetings = Meetings(root: root)
        // Its tree can't be held up against the other folder's to say what changed.
        told = nil
        renamed = []
        watchMeetings()
    }

    // Keep the sidebar in step with Finder, and with the folder itself being moved, renamed or put back.
    func watchMeetings() {
        watcher = FolderWatcher(meetings.root, renamed: { [weak self] in self?.renamed += $0 }) { [weak self] changed in
            self?.tell(changed)
            self?.refresh()
        }
        // A drive plugged in or out can bring the folder back or take it away, which the folder's own
        // watcher may not hear of.
        guard drives.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        drives = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.tell(nil)
                    self?.refresh()
                }
            }
        }
    }

    /// Adds what macOS has told of (nil: anything may have changed) to what the next read takes.
    private func tell(_ changed: Set<String>?) {
        told = told.flatMap { told in changed.map { told.union($0) } }
    }

    /// What macOS has told of since the last read began, for the read starting now: what changed,
    /// and the folders renamed or moved.
    func takeTold() -> (changed: Set<String>?, renamed: [Renamed]) {
        defer { (told, renamed) = ([], []) }
        return (told, renamed)
    }

    /// What a read of the Meetings folder found: the tree, when it isn't the one already shown, what
    /// changed since the read before (what macOS told of, `told`, and what the tree shows, `found`),
    /// and whether the folder is there at all. A read that found nothing new redraws nothing, and
    /// nothing is read again for it.
    func landed(_ tree: TreeNode?, told: Set<String>?, found: TreeChanges?, missing: Bool) {
        if let tree { self.tree = tree }
        var told = told
        // Gone, or back: watched afresh, so what changes inside the folder that's there now is heard.
        if missing != isMissing {
            isMissing = missing
            watchMeetings()
            told = nil
        }
        let next = change.next(told: told, tree: found)
        if next != change { change = next }
    }

    /// What shows the Meetings folder reads it again, as for a read that couldn't tell what changed.
    func anythingChanged() {
        change = change.next(told: nil, tree: TreeChanges())
    }

    /// False when it couldn't be renamed: the note at the bottom of the window says why.
    @discardableResult
    func rename(_ path: String, to name: String) -> Bool {
        guard !name.trimmed.isEmpty, name.trimmed != baseName(path) else { return true }
        return attempt { moved(from: path, to: try meetings.rename(path, to: name)) }
    }

    /// A meeting's new title, in meeting.json and in its folder's name. False when it couldn't be changed.
    @discardableResult
    func retitle(_ path: String, to title: String) -> Bool {
        guard !title.trimmed.isEmpty else { return true }
        return attempt { moved(from: path, to: try meetings.retitle(path, to: title)) }
    }

    /// Moves what was dropped on a folder: one meeting or folder, or every meeting picked in the list.
    /// Ones already there are left alone. One that can't be moved stops the rest, and the toast says
    /// how many went before it and why, as Move to Trash does.
    func move(_ paths: [String], into target: String) {
        let paths = paths.filter { $0 != target && !target.hasPrefix($0 + "/") && parentOf($0) != target }
        guard !paths.isEmpty else { return }
        var count = 0
        do {
            for path in paths {
                moved(from: path, to: try meetings.move(path, into: target))
                count += 1
            }
        } catch {
            toast(paths.count == 1 ? error.localizedDescription
                                   : "Moved \(count) of \(paths.count) meetings to \(folderPath(target)) — \(error.localizedDescription)", isError: true)
            return
        }
        toast(paths.count == 1 ? "Moved to \(folderPath(target))" : "Moved \(paths.count) meetings to \(folderPath(target))")
    }

    @discardableResult
    func createFolder(in parent: String, named name: String) -> String? {
        var made: String?
        attempt { made = try meetings.createFolder(in: parent, named: name) }
        refresh()
        return made
    }

    /// Moves meetings or folders to the Trash. Several at once ask first, as a folder with meetings in it
    /// does. `done` is given the paths that went, once they have.
    func trash(_ nodes: [TreeNode], done: @escaping ([String]) -> Void = { _ in }) {
        guard nodes.count > 1 else { return done(moveToTrash(nodes)) }
        app.confirm(Confirmation(title: "Move \(nodes.count) meetings to the Trash?",
                                 text: "You can put them back from the Trash in Finder.",
                                 ok: "Move to Trash", cancel: "Cancel") { [self] in done(moveToTrash(nodes)) })
    }

    /// Returns the paths that went. One that can't be moved stops the rest, and the toast says how many
    /// went before it and why. Edit › Undo (⌘Z) puts them back.
    @discardableResult
    private func moveToTrash(_ nodes: [TreeNode]) -> [String] {
        var gone: [String] = []
        var inTrash: [(node: TreeNode, url: URL)] = []
        // Put back into the Meetings folder they came from, even if another has been chosen since.
        let from = meetings
        defer {
            whenTrashed(gone)
            refresh()
            if !inTrash.isEmpty, let undo = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })?.undoManager {
                let items = inTrash
                undo.registerUndo(withTarget: self) { $0.putBack(items, into: from) }
                undo.setActionName("Move to Trash")
            }
        }
        do {
            for node in nodes {
                if let url = try from.trash(node.path) { inTrash.append((node, url)) }
                gone.append(node.path)
            }
        } catch {
            toast(nodes.count == 1 ? error.localizedDescription
                                   : "Moved \(gone.count) of \(nodes.count) meetings to the Trash — \(error.localizedDescription)", isError: true)
            return gone
        }
        if nodes.count == 1, let node = nodes.first {
            toast("Moved “\(name(node))” to the Trash")
        } else if !nodes.isEmpty {
            toast("Moved \(nodes.count) meetings to the Trash")
        }
        return gone
    }

    /// Undo for Move to Trash: back from the Trash to where they were, the last to go first.
    private func putBack(_ items: [(node: TreeNode, url: URL)], into meetings: Meetings) {
        defer {
            whenPutBack()
            refresh()
        }
        var back = 0
        do {
            for item in items.reversed() {
                try meetings.putBack(item.url, to: item.node.path)
                back += 1
            }
        } catch {
            toast("Couldn’t put “\(name(items[items.count - 1 - back].node))” back: \(error.localizedDescription). It’s still in the Trash.", isError: true)
            return
        }
        toast(items.count == 1 ? "Put “\(name(items[0].node))” back from the Trash" : "Put \(items.count) meetings back from the Trash")
    }

    private func name(_ node: TreeNode) -> String { node.kind == .meeting ? meetingTitle(node) : node.name }

    /// A folder's Move to Trash. One with meetings in it asks first: it takes them all with it.
    func trashFolder(_ node: TreeNode) {
        let count = node.allMeetings.count
        guard count > 0 else {
            moveToTrash([node])
            return
        }
        app.confirm(Confirmation(title: "Move “\(node.name)” to the Trash?",
                                    text: "It holds \(count == 1 ? "1 meeting, which goes" : "\(count) meetings, which go") with it. You can put \(count == 1 ? "it" : "them") back from the Trash in Finder.",
                                    ok: "Move to Trash", cancel: "Cancel") { [self] in moveToTrash([node]) })
    }

    func reveal(_ path: String) { reveal([path]) }

    func reveal(_ paths: [String]) {
        let urls = paths.compactMap { try? resolveInside(meetings.root, $0) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Ticks or unticks a to-do in todo.md as it is now, not as a view last read it: a tick never
    /// writes back over to-dos that have arrived since (the summary's, say). `todo` is as the view
    /// read it: what it says finds it if its line has moved. "" is the Meetings folder's own list.
    /// False when the to-do isn't in the file any more (it was reworded or removed there), or another
    /// says the same and there's no telling which it is: nothing was written.
    @discardableResult
    func toggleTodo(_ path: String, _ todo: Todo) throws -> Bool {
        let ticked = try meetings.toggleTodo(path, todo)
        refresh()
        return ticked
    }

    /// Adds a to-do to the end of todo.md as it is now.
    func addTodo(_ path: String, _ text: String) throws {
        try meetings.addTodo(path, text)
        refresh()
    }

    /// Rewrites a to-do in todo.md as it is now, or takes it out (`body` nil). False when it can't be
    /// found there as toggleTodo finds it: nothing was written.
    func editTodo(_ path: String, _ todo: Todo, to body: String?) throws -> Bool {
        let changed = try meetings.editTodo(path, todo, to: body)
        refresh()
        return changed
    }

    /// A meeting's todo.md alone, as it is now; nil when it can't be read.
    func readTodo(_ path: String) -> String? { try? meetings.readTodo(path) }

    /**
     * Ticks or unticks a to-do, wherever it's shown, in todo.md as it is now (toggleTodo), and ⌘Z
     * ticks it back. `shown` is given the file as it is afterwards, for the screen to show at once,
     * or nil when nothing was ticked: the to-do isn't in the file as shown (which the toast says)
     * or the file couldn't be written. The screen then reads its to-dos again.
     */
    func tick(_ path: String, _ todo: Todo, undo: UndoManager?, shown: @escaping @MainActor (String?) -> Void) {
        do {
            guard try toggleTodo(path, todo) else {
                toast(todoChangedMessage)
                return shown(nil)
            }
            shown(readTodo(path))
            undo?.registerUndo(withTarget: self) { library in
                MainActor.assumeIsolated { library.tick(path, todo, undo: undo, shown: shown) }
            }
        } catch {
            toast(error.localizedDescription, isError: true)
            shown(nil)
        }
    }

    /// Rename speakers…: other names for a saved meeting's speakers, in that meeting only.
    func renameSpeakers(_ path: String, _ renames: [String: String]) {
        attempt { try meetings.renameSpeakers(path, renames, me: config.myName) }
        // A fingerprint that moved may have left someone with none, who is then forgotten.
        app.peopleChanged()
        refresh()
    }

    /// Tags a meeting, in its meeting.json as it is now, spelt as the tag already is in other meetings.
    /// Returns its tags afterwards, or nil when they couldn't be changed: the toast says why.
    func addTag(_ path: String, _ typed: String) -> [String]? {
        changeTags { try meetings.addTag(path, typed, spelledAs: tags) }
    }

    /// Takes a tag off a meeting. Returns its tags afterwards, or nil as addTag does.
    func removeTag(_ path: String, _ tag: String) -> [String]? {
        changeTags { try meetings.removeTag(path, tag) }
    }

    /// Tags a meeting with a tag suggested for it, spelt as the tag already is in other meetings, and
    /// takes it out of its suggestions. Returns its tags and suggestions afterwards, or nil as addTag does.
    func addSuggestedTag(_ path: String, _ tag: String) -> (tags: [String], suggested: [String])? {
        changeTags { try meetings.addSuggestedTag(path, tag, spelledAs: tags) }
    }

    /// Takes a suggestion away without tagging the meeting. Returns its tags and suggestions afterwards,
    /// or nil as addTag does.
    func dismissSuggestedTag(_ path: String, _ tag: String) -> (tags: [String], suggested: [String])? {
        changeTags { try meetings.dismissSuggestedTag(path, tag) }
    }

    /// Gives a meeting a category, spelt as it already is in other meetings, or takes its category away
    /// (nil). Returns its category afterwards, or nil (not a category of nil) as addTag does. In other
    /// meetings: typed again in other capitals, a category only this meeting has takes the new spelling.
    func setCategory(_ path: String, _ typed: String?) -> String?? {
        let known = tree.map { categoriesInUse($0, besides: path) } ?? []
        return changeTags { try meetings.setCategory(path, typed, spelledAs: known) }
    }

    /**
     * A folder's Apply Category to All Meetings: gives every meeting in it, and in the folders inside
     * it, the category `typed`, or takes theirs away (nil). Once, for the meetings there now: one put
     * in the folder later isn't changed. Asks first, saying how many meetings change and how many of
     * them have another category now. A meeting whose meeting.json can't be read or written is left
     * as it is, and the note at the bottom of the window names those skipped, until it's clicked.
     */
    func applyCategory(_ typed: String?, to folder: TreeNode) {
        let category = keptCategory(typed, spelledAs: categories)
        let change = categoryChange(in: folder, to: category)
        let count = change.meetings.count, replacing = change.replacing
        guard count > 0 else {
            if folder.allMeetings.isEmpty { return toast("There are no meetings in “\(folder.name)”.") }
            return toast(category.map { "Every meeting in “\(folder.name)” is in “\($0)” already." } ?? "No meeting in “\(folder.name)” has a category.")
        }
        let meetings = count == 1 ? "1 meeting" : "\(count) meetings"
        let later = "Meetings added to the folder later aren’t changed."
        guard let category else {
            return app.confirm(Confirmation(title: "Clear the category of \(meetings)?",
                                            text: "That’s every meeting in “\(folder.name)” and the folders inside it that has one. \(later)",
                                            ok: "Clear Category", cancel: "Cancel") { [self] in await apply(nil, to: change.meetings) })
        }
        let others = replacing == count ? (count == 1 ? "It has" : "All of them have") : "\(replacing) of them \(replacing == 1 ? "has" : "have")"
        let replaced = replacing == 0 ? "" : "\(others) another category now, which this replaces. "
        // Asked with Return for Apply only when nothing a meeting has is replaced.
        app.confirm(Confirmation(title: "Put \(meetings) in the category “\(category)”?",
                                 text: "That’s every meeting in “\(folder.name)” and the folders inside it that isn’t in it already. \(replaced)\(later)",
                                 ok: "Apply Category", cancel: "Cancel", destructive: replacing > 0) { [self] in await apply(category, to: change.meetings) })
    }

    /// Off the main thread: a big folder is a file read and written for each meeting.
    private func apply(_ category: String?, to paths: [String]) async {
        let meetings = meetings, known = categories
        let skipped = await offTaskThreads { meetings.setCategory(of: paths, to: category, spelledAs: known) }
        refresh()
        let done = paths.count - skipped.count
        let changed = done == 1 ? "1 meeting" : "\(done) meetings"
        let said = category.map { "Put \(changed) in “\($0)”" } ?? "Cleared the category of \(changed)"
        guard !skipped.isEmpty else { return toast(said) }
        let names = skipped.prefix(3).map { "“\(tree?.find($0).map(meetingTitle) ?? baseName($0))”" }.joined(separator: ", ")
            + (skipped.count > 3 ? " and \(skipped.count - 3) more" : "")
        toast("\(said). \(skipped.count == 1 ? "1 was skipped, as its" : "\(skipped.count) were skipped, as their") meeting.json couldn’t be read or changed: \(names).",
              isError: true)
    }

    private func changeTags<T>(_ change: () throws -> T) -> T? {
        var tags: T?
        attempt { tags = try change() }
        // The meeting list, search and the tags offered to complete one go by the tree.
        refresh()
        return tags
    }

    @discardableResult
    private func attempt(_ work: () throws -> Void) -> Bool {
        do {
            try work()
            return true
        } catch {
            toast(error.localizedDescription, isError: true)
            return false
        }
    }

    /// What's being imported ("Granola", "Quill"), if anything. Kept here rather than in the Settings
    /// row, which starts afresh if its window is closed and opened again: one import at a time.
    var importing: String?

    /// Settings › Import from Granola: pick the export, import it, and show the new meetings.
    func importGranolaExport(progress: @escaping ImportProgress) async {
        await runImport("Granola", types: [.zip, .commaSeparatedText], progress: progress) { url, root in
            try importGranola(url, into: root, progress: progress)
        }
    }

    /// Settings › Import from Quill: pick Quill's backup, import it, and show the new meetings.
    func importQuillBackup(progress: @escaping ImportProgress) async {
        let me = config.myName
        await runImport("Quill", types: [.zip], progress: progress) { url, root in
            try importQuill(url, into: root, me: me, progress: progress)
        }
    }

    /// Picks the file, imports it off the main thread, and leaves what happened in `importOutcomes`.
    private func runImport(_ source: String, types: [UTType], progress: @escaping ImportProgress,
                           _ work: @escaping @Sendable (URL, URL) throws -> ImportResult) async {
        let panel = NSOpenPanel()
        panel.title = "Import from \(source)"
        panel.prompt = "Import"
        panel.allowedContentTypes = types
        guard !isImporting, panel.runModal() == .OK, let url = panel.url else { return }
        importing = source
        defer { importing = nil }
        let root = meetings.root
        progress(0, 0)
        func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        do {
            // On a thread of its own: an import unpacks the export with ditto or unzip, and reads Quill's with sqlite3.
            let r = try await offTaskThreads { Result { try work(url, root) } }.get()
            let text = [r.imported > 0 ? "Imported \(plural(r.imported, "meeting")) into the \(r.folder) folder." : "Nothing new to import.",
                        r.skipped > 0 ? "\(plural(r.skipped, "meeting")) already here." : nil,
                        r.unreadable > 0 ? "\(plural(r.unreadable, "meeting")) couldn’t be read." : nil].compactMap { $0 }.joined(separator: " ")
            importOutcomes[source] = (text, false)
            refresh()
        } catch {
            logFailure(.files, "Importing meetings", error)
            importOutcomes[source] = (error.localizedDescription, true)
        }
    }

    /// The file being imported as a recording, by the title it will have. Kept here as `importing` is,
    /// and for the sidebar, which shows it meanwhile.
    var importingRecording: String?
    /// How far converting it has got (0 to 1). Kept apart from it: what only asks whether there's an
    /// import (the sidebar, the menus) isn't drawn again at each step of one.
    var importFraction = 0.0

    /// The file being made a recording is a saved meeting's own audio (Regenerate Transcript…), under
    /// the meeting's title: nothing is being imported.
    private(set) var importingToRegenerate = false

    /// One import at a time, of whichever kind.
    var isImporting: Bool { importing != nil || importingRecording != nil }

    /// What a recording's import is remembered under in `importOutcomes`.
    static let recordingImport = "recording"

    /// Settings › Import a recording, and File › Import Recording…: pick an audio or video file and
    /// make a recording of it, whose meeting goes into `folder`. From there it's transcribed and
    /// checked like a call that has just ended.
    func importRecording(into folder: String) async {
        let panel = NSOpenPanel()
        panel.title = "Import a recording"
        panel.prompt = "Import"
        panel.allowedContentTypes = [.audio, .movie]
        guard !isImporting, panel.runModal() == .OK, let url = panel.url else { return }
        let title = importedTitle(of: url)
        importFraction = 0
        importingRecording = title
        defer { importingRecording = nil }
        do {
            _ = try await Task.detached {
                // On the main queue, in order, as the import reports from its background task.
                try await OatcakeCore.importRecording(url, folder: folder, progress: { fraction in
                    DispatchQueue.main.async { if self.importingRecording != nil { self.importFraction = fraction } }
                })
            }.value
            // What Settings goes on saying, so in words that stay true once it has been transcribed and saved.
            importOutcomes[Self.recordingImport] = ("“\(title)” was imported, and went to Who’s who to be transcribed.", false)
            // Once the recordings have been read again: its row under Who's who takes over from the one that says it's importing.
            await app.refreshed()
            toast("Imported “\(title)”. It’s being transcribed under Who’s who.")
        } catch {
            logFailure(.files, "Importing a recording", error)
            importOutcomes[Self.recordingImport] = (error.localizedDescription, true)
            // Said in the window too: from the File menu, Settings may not be open to say it.
            toast(error.localizedDescription, isError: true)
        }
    }

    /// Regenerate Transcript…: makes a recording of a saved meeting's audio, to be transcribed with the
    /// speech-to-text model picked for it. From there it goes as a file that's imported does, under
    /// Who's who, and takes the place of the meeting's transcript when it's saved (Jobs.saveRecording).
    /// The meeting isn't touched here.
    func regenerateTranscript(of path: String, title: String, asrModel: String, asrLanguage: String) async {
        guard !isImporting else { return toast("Oatcake is making a recording from another file just now. Try again when that’s done.", isError: true) }
        importFraction = 0
        importingRecording = title
        importingToRegenerate = true
        defer { (importingRecording, importingToRegenerate) = (nil, false) }
        let root = meetings.root
        do {
            _ = try await Task.detached {
                try await OatcakeCore.regenerateTranscript(of: path, asrModel: asrModel, asrLanguage: asrLanguage, meetingsRoot: root, progress: { fraction in
                    DispatchQueue.main.async { if self.importingRecording != nil { self.importFraction = fraction } }
                })
            }.value
            // Once the recordings have been read again: its row under Who's who takes over from this one.
            await app.refreshed()
            toast("“\(title)” is being transcribed again under Who’s who. The meeting stays as it is until that’s done.")
        } catch {
            logFailure(.calls, "Regenerating a transcript", error)
            toast("Couldn’t regenerate the transcript of “\(title)”: \(error.localizedDescription)", isError: true)
        }
    }

    /// The to-dos as just read from the Meetings folder, and their items when they were worked out
    /// with them (off the main thread); otherwise only the meetings whose to-dos changed are worked out.
    func setTodos(_ todos: [MeetingTodos], items: [TodoItem]? = nil) {
        // Unchanged, on the same day: what was worked out still stands.
        if todos == todoMeetings, Calendar.current.isDateInToday(countedOn) { return }
        todoMeetings = todos
        todoItems = items ?? allTodoItems(todos, reusing: todoItems)
        countTodos()
    }

    /// Counted again when the day has changed since, so yesterday's "due today" becomes overdue.
    func countTodosIfNewDay() {
        guard !Calendar.current.isDateInToday(countedOn) else { return }
        // Your own list's "due tomorrow" counts from today (allTodoItems), so it's worked out again.
        todoItems = allTodoItems(todoMeetings, reusing: todoItems)
        countTodos()
    }

    private func countTodos() {
        todoCounts = (todoItems.filter { !$0.todo.done }.count, todoItems.filter { $0.isOverdue() }.count)
        countedOn = Date()
    }
}
