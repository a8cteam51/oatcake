import OatcakeCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A meeting or folder dragged within Oatcake, to move it. Declared in Oatcake's Info.plist.
    static let oatcakeItem = UTType(exportedAs: "local.oatcake.item")
}

/// What a drag from the meeting list or the folder tree carries. Dropped inside Oatcake, the item's
/// path, to move it; on another app, the folder itself (Finder, Mail), or, where only text goes, the
/// meeting's summary. Dragging several meetings picked in the list brings one item for each.
struct MeetingItem: Codable, Transferable {
    /// Relative to the Meetings folder.
    var path: String
    var folder: URL
    /// The Meetings folder, so the summary given as text is read only if it's really inside it.
    var root: URL
    /// The summary given as text keeps its times in the call (Settings › Summaries › Include times
    /// when copying or sharing), as Copy and Share do.
    var times: Bool

    init(_ path: String, in root: URL, times: Bool) {
        self.path = path
        self.root = root
        self.times = times
        folder = root.appendingPathComponent(path, isDirectory: true)
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .oatcakeItem)
        ProxyRepresentation { $0.folder }
        DataRepresentation(exportedContentType: .utf8PlainText) { item in
            // Dropped into another app, so without its "Your notes" section, as Copy and Share leave it out.
            let summary = withoutYourNotes(forReading(fileInside(item.root, item.folder, MeetingFile.summary.rawValue).map(readText) ?? ""))
            return Data((item.times ? summary : withoutTimes(summary)).trimmed.utf8)
        }
    }
}

enum SidebarItem: Hashable {
    case home, live, todos, people, job(String), folder(String), meeting(String)
    /// A category or a tag: its meetings, from every folder.
    case group(MeetingGroup)
}

/// A section's header runs closer to the sidebar's edge than its rows do. This brings a button at the
/// end of a header back in line with the counts at the end of the rows.
private let headerButtonInset: CGFloat = 14

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var open: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "openFolders") ?? [])
    @ViewState private var renaming: TreeNode?
    @ViewState private var draft = ""
    @ViewState private var newFolderIn: String?
    /// The folder whose meetings a new category is being named for (Apply Category to All Meetings › New Category…).
    @ViewState private var categoryFor: TreeNode?
    @ViewState private var dropTarget: String?
    @FocusState private var hasKeyboard: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Categories and Tags are each shown or folded away, as they were left: open until one is closed.
    @AppStorage("sidebarCategoriesOpen") private var categoriesOpen = true
    @AppStorage("sidebarTagsOpen") private var tagsOpen = true

    var body: some View {
        List(selection: selectionBinding) {
            if let live = model.recording.live { LiveRow(rec: live).tag(SidebarItem.live) }
            Label("Home", systemImage: "house").tag(SidebarItem.home)
            if model.config.todosEnabled { todosRow.tag(SidebarItem.todos) }
            Label("People", systemImage: "person.2")
                // Highlighted on a person's page too, where the list takes a click on it for no change:
                // it goes to People from there.
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { if case .person = model.selection { model.selection = .people } })
                .tag(SidebarItem.people)
                .help("Everyone in your meetings, and the voices Oatcake recognises")
            if model.calendar.hasCalendars { upcoming }
            // `pending` rather than `list`, which has a row for each of them: `list` reads their
            // progress too, which only JobRows does.
            if !model.jobs.pending.isEmpty || model.library.importingRecording != nil {
                Section("Who’s who") {
                    if let title = model.library.importingRecording { ImportingRow(title: title) }
                    JobRows()
                }
            }
            Section {
                if let tree = model.library.tree {
                    // Every meeting, whatever folder it's in; highlighted while the list shows them.
                    HStack {
                        Label("All meetings", systemImage: "tray.full")
                        Spacer()
                        let count = model.library.meetingCount
                        if count > 0 { Text("\(count)").foregroundStyle(.secondary).monospacedDigit().accessibilityLabel(meetingCount(count)) }
                    }
                    .tag(SidebarItem.folder(""))
                    ForEach(visibleFolders(tree), id: \.node.path) { item in
                        FolderRow(node: item.node, depth: item.depth, open: $open, renaming: $renaming, draft: $draft,
                                  newFolderIn: $newFolderIn, categoryFor: $categoryFor, dropTarget: $dropTarget)
                    }
                    // A one-off call with no folder of its own is saved at the top level. It's listed here
                    // under its call's title, after the folders, to open or to drag into one.
                    ForEach(tree.meetings, id: \.path) { m in
                        topLevelRow(m).tag(SidebarItem.meeting(m.path))
                            .contextMenu { MeetingMenuItems(model: model, node: m) }
                    }
                    if tree.children.isEmpty, !model.library.isMissing { Text("No folders yet.").foregroundStyle(.secondary).font(.callout) }
                }
            } header: {
                HStack {
                    Text("Meetings")
                    Spacer()
                    // 24 points to click; the symbol stays at the frame's end, in line with the counts.
                    Button { newFolderIn = ""; draft = "" } label: { Image(systemName: "folder.badge.plus").frame(width: 24, height: 24, alignment: .trailing).contentShape(Rectangle()) }
                        .buttonStyle(.borderless).help("New folder (⇧⌘N)").accessibilityLabel("New folder")
                        .padding(.trailing, 1.5) // This symbol's badge reaches further right than the refresh arrow.
                }
                .padding(.trailing, headerButtonInset)
                .contentShape(Rectangle())
                // Dropped on the heading: to the top level of the Meetings folder.
                .dropDestination(for: MeetingItem.self) { items, _ in drop(items, on: "") } isTargeted: { dropTarget = $0 ? "" : nil }
            }
            // The same meetings another way: by what they're about, then by what they're tagged,
            // whatever folders they're in. Neither is there until a meeting has one.
            groups("Categories", symbol: "square.stack", model.library.categoryGroups, open: $categoriesOpen)
            groups("Tags", symbol: "tag", model.tagsListed, open: $tagsOpen)
        }
        .listStyle(.sidebar)
        .focused($hasKeyboard)
        // Made again after choosing a screen with the other number of columns: the keyboard comes
        // back, so ↑ and ↓ carry on from the row just chosen. A moment later, once it's in the window.
        .onAppear {
            guard model.sidebarKeepsKeyboard else { return }
            model.sidebarKeepsKeyboard = false
            DispatchQueue.main.async { hasKeyboard = true }
        }
        // The folder tree from the keyboard, as in Finder: → opens a folder, ← closes it (or goes up
        // to the folder it's in), Return renames, and ⌘⌫ (File › Move to Trash) moves it to the Trash.
        .onKeyPress(.rightArrow) { showFolders(true) }
        .onKeyPress(.leftArrow) { showFolders(false) }
        .onKeyPress(.return) { renameSelected() }
        .focusedValue(\.trashMeetings, trashSelected)
        .safeAreaInset(edge: .top) {
            Button { model.newRecording() } label: {
                HStack(spacing: 8) {
                    // During a call it goes back to that call, so it says so.
                    if model.recording.live != nil {
                        Label("Return to the call", systemImage: "waveform")
                    } else {
                        Label("Record a call", systemImage: "circle.fill")
                            .labelStyle(NewRecordingLabelStyle())
                    }
                    ShortcutHint("⌘N")
                }
                .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.bordered)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .help(model.recording.live != nil ? "Return to the call (⌘N)" : "Record a call (⌘N)")
        }
        // Settings is in the Oatcake menu (⌘,) and the menu bar item, as other Mac apps keep it.
        .safeAreaInset(edge: .bottom, spacing: 0) { MissingFolderNotice() }
        .safeAreaInset(edge: .bottom, spacing: 0) { UpdateNotice() }
        .onChange(of: open) { UserDefaults.standard.set(Array(open), forKey: "openFolders") }
        .onChange(of: model.folder) { revealSelectedFolder() }
        // Also when the sidebar first appears: the window may have been closed when New Folder was chosen.
        .onChange(of: model.wantsNewFolder, initial: true) {
            guard model.wantsNewFolder else { return }
            model.wantsNewFolder = false
            newFolderIn = ""
            draft = ""
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $draft)
            Button("Rename") {
                guard let node = renaming, !model.library.rename(node.path, to: draft) else { return }
                askAgain { renaming = node }
            }
            .disabled(draft.trimmed.isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .alert("New folder", isPresented: Binding(get: { newFolderIn != nil }, set: { if !$0 { newFolderIn = nil } })) {
            TextField("Folder name", text: $draft)
            Button("Create") {
                guard let parent = newFolderIn, !draft.trimmed.isEmpty else { return }
                if model.library.createFolder(in: parent, named: draft) == nil {
                    askAgain { newFolderIn = parent }
                } else if !parent.isEmpty {
                    open.insert(parent)
                }
            }
            .disabled(draft.trimmed.isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let parent = newFolderIn, !parent.isEmpty { Text("Inside \(folderPath(parent))") }
        }
        .alert("New category", isPresented: Binding(get: { categoryFor != nil }, set: { if !$0 { categoryFor = nil } })) {
            TextField("Category", text: $draft)
            Button("Continue") {
                // What it would change is asked about next, once this alert has gone.
                guard let node = categoryFor else { return }
                let typed = draft
                askAgain { model.library.applyCategory(typed, to: node) }
            }
            .disabled(keptCategory(draft) == nil)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let node = categoryFor { Text("For every meeting in “\(node.name)” and the folders inside it. \(categoryHint).") }
        }
    }

    /// The row for what the window shows. Until Oatcake has put back where it was, that's Home.
    private var highlighted: SidebarItem? {
        switch model.selection {
        case .home, nil: .home
        case .live: .live
        case .todos: .todos
        // A person's page is one of People's.
        case .people, .person: .people
        case .job(let id): .job(id)
        // A tag's or a category's meetings are listed: its row, whichever of them is open.
        case .meeting where model.group != nil, .folder where model.group != nil: model.group.map(SidebarItem.group)
        case .meeting(let path, _) where parentOf(path).isEmpty: .meeting(path)
        case .meeting, .folder: .folder(model.folder)
        case .new: nil
        }
    }

    private var selectionBinding: Binding<SidebarItem?> {
        Binding {
            highlighted
        } set: { item in
            // The list can hand back the row it was given as it's laid out. That's no choice: taken for
            // one, it could open All meetings before the Meetings folder had been read, and Oatcake then
            // left the window there rather than putting back the screen it was on.
            guard item != highlighted else { return }
            let listShown = model.listShown
            switch item {
            case .home: model.selection = .home
            case .live: model.selection = .live
            case .todos: model.selection = .todos
            case .people: model.selection = .people
            case .job(let id): model.selection = .job(id)
            case .folder(let path): model.openFolder(path)
            case .meeting(let path): model.openMeeting(path)
            case .group(let group): model.openGroup(group)
            case nil: break
            }
            // Only the list itself chooses here, by the arrow keys or a click, either of which leaves
            // it with the keyboard. ⌘N, the menus and the meeting list don't come this way.
            if model.listShown != listShown {
                model.sidebarKeepsKeyboard = true
                // Only for this switch: a sidebar squeezed out of a narrow window doesn't appear to take it,
                // and one made later (from the menus, ⌘N) mustn't take the keyboard from the screen.
                Task { @MainActor [model] in
                    try? await Task.sleep(for: .seconds(1))
                    model.sidebarKeepsKeyboard = false
                }
            }
        }
    }

    /// The folders to show, depth first, skipping the inside of closed ones. They're drawn as flat,
    /// indented rows (as the Electron version did) rather than nested disclosure groups, which left
    /// stale highlights and stray rows behind in the sidebar's outline.
    private func visibleFolders(_ tree: TreeNode) -> [(node: TreeNode, depth: Int)] {
        var out: [(TreeNode, Int)] = []
        func walk(_ node: TreeNode, _ depth: Int) {
            for child in node.subfolders {
                out.append((child, depth))
                if open.contains(child.path) { walk(child, depth + 1) }
            }
        }
        walk(tree, 0)
        return out
    }

    /// A selected folder's parents open, so it's visible.
    private func revealSelectedFolder() {
        let parts = model.folder.split(separator: "/").map(String.init)
        for i in parts.indices.dropLast() { open.insert(parts[...i].joined(separator: "/")) }
    }

    private func drop(_ items: [MeetingItem], on target: String) -> Bool {
        guard !items.isEmpty else { return false }
        model.library.move(items.map(\.path), into: target)
        return true
    }

    // MARK: Keys

    /// The folder or top-level meeting highlighted in the sidebar.
    private var selectedNode: TreeNode? {
        switch highlighted {
        case .folder(let path) where !path.isEmpty, .meeting(let path): model.library.tree?.find(path)
        default: nil
        }
    }

    private func showFolders(_ show: Bool) -> KeyPress.Result {
        guard let node = selectedNode, node.kind == .folder else { return .ignored }
        if show {
            guard !node.subfolders.isEmpty else { return .ignored }
            open.insert(node.path)
        } else if open.contains(node.path) {
            open.remove(node.path)
        } else {
            model.openFolder(parentOf(node.path))
        }
        return .handled
    }

    private func renameSelected() -> KeyPress.Result {
        guard let node = selectedNode else { return .ignored }
        if node.kind == .meeting {
            model.renaming = node
        } else {
            draft = node.name
            renaming = node
        }
        return .handled
    }

    /// File › Move to Trash for what's highlighted: a folder asks first if it holds meetings.
    private var trashSelected: (() -> Void)? {
        guard let node = selectedNode else { return nil }
        return node.kind == .folder ? { model.library.trashFolder(node) } : { model.trash([node]) }
    }

    // MARK: Rows

    /// Categories, or Tags: a row for each in use, with how many meetings, as a folder's row has its
    /// count. The section folds away from its heading. Its rows are only chosen: nothing is dropped on
    /// one, and ←, → and Return, which are the folder tree's, do nothing on one (selectedNode).
    @ViewBuilder private func groups(_ title: String, symbol: String, _ rows: [GroupCount], open: Binding<Bool>) -> some View {
        if !rows.isEmpty {
            Section(title, isExpanded: open) {
                ForEach(rows, id: \.group) { row in
                    HStack(spacing: 4) {
                        Label(row.group.name, systemImage: symbol).lineLimit(1)
                        Spacer()
                        Text("\(row.meetings)").foregroundStyle(.secondary).monospacedDigit().fixedSize().accessibilityLabel(meetingCount(row.meetings))
                    }
                    .tag(SidebarItem.group(row.group))
                }
            }
        }
    }

    private func topLevelRow(_ m: TreeNode) -> some View {
        HStack(spacing: 4) {
            Label(meetingTitle(m), systemImage: "doc.text").lineLimit(1)
            Spacer()
            if let date = meetingDate(m) { Text(compactDate(date)).foregroundStyle(.secondary).monospacedDigit() }
        }
        .draggable(MeetingItem(m.path, in: model.library.meetings.root, times: model.config.timesWhenSharing))
    }

    private var todosRow: some View {
        let counts = model.library.todoCounts
        return HStack {
            Label("To-dos", systemImage: "checkmark.square")
            Spacer()
            if counts.overdue > 0 { Text("\(counts.overdue) overdue").font(.caption.weight(.medium)).foregroundStyle(.red) }
            if counts.open > 0 {
                Text("\(counts.open)").foregroundStyle(.secondary).monospacedDigit().help("Open to-dos")
                    .accessibilityLabel("\(counts.open) open")
            }
        }
        .help("To-dos from every meeting")
    }

    /// Upcoming: the rest of today and tomorrow, timed events only. Its countdowns follow the app's
    /// half-minute tick. (They used to sit in a TimelineView, but a Section built inside one stops
    /// SwiftUI with a fatal error in a sidebar list, so the app couldn't open with a calendar set.)
    @ViewBuilder private var upcoming: some View {
        let calendar = model.calendar
        let now = model.calendar.now
        let events = Array(upcomingCalls(model.calendar.events, at: now).prefix(6))
        let next = events.first { $0.startDate > now }
        Section {
            let timeWidth = upcomingTimeWidth(events, next: next, now: now, recording: model.recording)
            ForEach(events) { event in UpcomingRow(event: event, next: next, now: now, timeWidth: timeWidth) }
            UpcomingNote(empty: events.isEmpty)
        } header: {
            HStack {
                Text("Upcoming")
                Spacer()
                Button { model.calendar.refresh(force: true) } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(calendar.hasFailures ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        .symbolEffect(.rotate, isActive: model.calendar.fetching && !reduceMotion)
                        .frame(width: 24, height: 24, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Refresh calendars")
                .disabled(calendar.fetching)
                .help("Refresh calendars (⌘R)")
            }
            .padding(.trailing, headerButtonInset)
        }
    }
}

/// A name or title that couldn't be used (the note at the bottom of the window says why) is asked for
/// again with what was typed, once the alert that took it has gone.
@MainActor func askAgain(_ ask: @escaping @MainActor () -> Void) {
    Task {
        try? await Task.sleep(for: .milliseconds(300))
        ask()
    }
}

/// A folder's count as VoiceOver reads it: "3 meetings", not a bare "3".
func meetingCount(_ count: Int) -> String { "\(count) meeting\(count == 1 ? "" : "s")" }

/// Said when nothing is left on the calendar today or tomorrow: under Upcoming, and in the menu bar's menu.
let noMoreCalls = "No more calls today or tomorrow"

/// One call under Upcoming, the same in the sidebar and on Home: click it for New recording with it
/// filled in, or right-click it to ignore it.
struct UpcomingRow: View {
    @Environment(AppModel.self) private var model
    let event: CalendarEvent
    /// The next call to start, which counts down.
    let next: CalendarEvent?
    let now: Date
    /// The time column's width: the widest thing it says in this list (`upcomingTimeWidth`).
    let timeWidth: CGFloat

    var body: some View {
        let calendars = model.calendar.labels(for: event)
        let names = calendars.map(\.name).joined(separator: ", ")
        let service = event.callLink.flatMap(callApp).map { " · \($0)" } ?? ""
        Button { model.newRecording(event) } label: { label(calendars) }
            .buttonStyle(.plain)
            .accessibilityValue(names)
            .help("\(event.title) · \(timeOfDay(event.startDate))–\(timeOfDay(event.endDate))\(service) · \(names)")
            // A call you won't record that you can't rename or decline (someone else's
            // recurring meeting): only Oatcake stops showing it.
            .contextMenu {
                if event.seriesId != nil {
                    Button("Ignore This One") { model.ignore(event, series: false) }
                    Button("Ignore This and Following Events") { model.ignore(event, series: true) }
                } else {
                    Button("Ignore This Event") { model.ignore(event, series: false) }
                }
            }
    }

    private func label(_ calendars: [CalendarController.Label]) -> some View {
        // Status and countdown sit in the time column, so they never cut the title short.
        let status = UpcomingStatus(event, next: next, now: now, recording: model.recording)
        return HStack(spacing: 6) {
            Text(status.text).font(.caption.weight(status.bold ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(status.color).fixedSize().frame(minWidth: timeWidth, alignment: .leading)
            CalendarBadges(calendars: calendars)
            Text(event.title).lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// What a call's time column says: its time, or how soon it starts, or that it's on now or being recorded.
struct UpcomingStatus {
    let text: String
    let color: AnyShapeStyle
    let bold: Bool

    @MainActor init(_ e: CalendarEvent, next: CalendarEvent?, now: Date, recording: RecordingController) {
        let minsToNext = next.map { Int(ceil($0.startDate.timeIntervalSince(now) / 60)) } ?? .max
        if recording.live?.eventId == e.id {
            let starting = recording.state != .recording
            (text, color, bold) = starting ? ("Starting…", AnyShapeStyle(.secondary), false) : ("Recording", AnyShapeStyle(.red), true)
        } else if e == next && minsToNext <= 60 {
            (text, color, bold) = ("in \(shortDuration(Double(minsToNext) * 60))", AnyShapeStyle(.tint), true)
        } else if e.startDate <= now {
            (text, color, bold) = ("Now", AnyShapeStyle(.tint), true)
        } else {
            let time = Calendar.current.isDate(e.startDate, inSameDayAs: now) ? timeOfDay(e.startDate) : dayAndTime(e.startDate)
            (text, color, bold) = (time, AnyShapeStyle(.secondary), false)
        }
    }
}

/**
 * The time column's width for a list of calls: as wide as the widest thing it says in that list, so
 * the titles line up a small gap after the times. A fixed column wide enough for a 12-hour clock's
 * "Thu 10:30 pm" left a wide gap after a 24-hour "10:00".
 */
@MainActor func upcomingTimeWidth(_ events: [CalendarEvent], next: CalendarEvent?, now: Date, recording: RecordingController) -> CGFloat {
    let size = NSFont.preferredFont(forTextStyle: .caption1).pointSize
    let widths = events.map { event in
        let status = UpcomingStatus(event, next: next, now: now, recording: recording)
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: status.bold ? .semibold : .regular)
        return ceil((status.text as NSString).size(withAttributes: [.font: font]).width)
    }
    return widths.max() ?? 0
}

/// What Upcoming says when it has no calls to list, or can't be sure it has them all.
struct UpcomingNote: View {
    @Environment(AppModel.self) private var model
    let empty: Bool

    var body: some View {
        Group {
            if model.calendar.hasFailures {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Some calendars couldn’t update.")
                    SettingsPaneLink(pane: .calendar, title: "Settings › Calendars").buttonStyle(.link)
                }
            } else if !model.calendar.hasUpdated {
                Text("Fetching calendars…")
            } else if empty {
                Text("\(noMoreCalls).")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

struct NewRecordingLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.foregroundStyle(.red).font(.system(size: 9))
            configuration.title.fontWeight(.medium)
        }
    }
}

/// The call being recorded. A view of its own, as it reads the recorder's status (twice a second):
/// the rest of the sidebar isn't drawn again each time.
private struct LiveRow: View {
    @Environment(AppModel.self) private var model
    let rec: Recording

    var body: some View {
        // What's true of it: on its way up, recording, or not recording at all.
        let state = model.recording.status.state
        let failed = model.recording.recorderFailure != nil
        let paused = state == .recording && !failed && model.recording.paused
        let recording = state == .recording && !failed && !paused
        let time = clock(model.recording.status.elapsed ?? 0)
        let label = failed ? "Couldn’t record" : state == .starting ? "Not recording yet · \(time)" : paused ? "Paused · \(time)" : recording ? "Recording · \(time)" : "Recording stopped"
        return HStack(spacing: 9) {
            if recording {
                RecDot()
            } else if paused {
                Image(systemName: "pause.fill").foregroundStyle(.secondary).font(.caption2)
            } else if failed {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).font(.caption)
            } else {
                Circle().fill(.secondary).frame(width: 7, height: 7)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(rec.title).lineLimit(1)
                Text(label)
                    .font(.caption).foregroundStyle(recording || failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).monospacedDigit()
            }
        }
    }
}

/// A file being imported as a recording, or a meeting's audio being made one (Regenerate Transcript…). Nothing to open yet: once it's whole, its recording's row
/// takes this one's place. A view of its own, as it reads how far the import has got, which changes a
/// hundred times in one: the rest of the sidebar isn't drawn again each time.
private struct ImportingRow: View {
    @Environment(AppModel.self) private var model
    let title: String

    var body: some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.mini).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                Text("\(model.library.importingToRegenerate ? "Reading its audio" : "Importing") · \(Int(model.library.importFraction * 100))%")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The recordings under Who's who. A view of its own, as it reads their progress, which a call being
/// transcribed writes for every fraction done: the rest of the sidebar isn't drawn again each time.
private struct JobRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(model.jobs.list) { job in jobRow(job).tag(SidebarItem.job(job.id)) }
    }

    private func jobRow(_ job: Jobs.Job) -> some View {
        HStack(spacing: 9) {
            Group {
                switch job.status {
                case .processing: ProgressView().controlSize(.mini)
                case .review: Circle().fill(.tint).frame(width: 8, height: 8)
                case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).font(.caption)
                }
            }
            .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(job.rec.title).lineLimit(1)
                Text("\(jobStatus(job)) · \(jobWhen(job.rec.startedAt))")
                    .font(.caption).foregroundStyle(job.status == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
        }
        .contextMenu { Button("Discard…") { model.jobs.discard(job.rec) } }
    }

    private func jobStatus(_ job: Jobs.Job) -> String {
        switch job.status {
        case .processing: "\(job.rec.regenerates != nil ? "Transcribing again" : "Transcribing") · step \(job.step) of 5"
        case .review: "Ready to check"
        case .failed: "Couldn’t finish"
        }
    }

    /// "21:10" today, otherwise "4 Nov at 21:10": tells two recordings of the same call apart.
    private func jobWhen(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? timeOfDay(d) : dateAndTime(d)
    }
}

/// One folder in the sidebar (meetings are listed in the middle column).
private struct FolderRow: View {
    @Environment(AppModel.self) private var model
    let node: TreeNode
    let depth: Int
    @Binding var open: Set<String>
    @Binding var renaming: TreeNode?
    @Binding var draft: String
    @Binding var newFolderIn: String?
    @Binding var categoryFor: TreeNode?
    @Binding var dropTarget: String?

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                Label(node.name, systemImage: "folder").lineLimit(1)
                if !node.subfolders.isEmpty {
                    Button {
                        if open.contains(node.path) { open.remove(node.path) } else { open.insert(node.path) }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(open.contains(node.path) ? 90 : 0))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(open.contains(node.path) ? "Hide" : "Show") the folders in \(node.name)")
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            let count = node.meetings.count
            if count > 0 { Text("\(count)").foregroundStyle(.secondary).monospacedDigit().fixedSize().accessibilityLabel(meetingCount(count)) }
        }
        .padding(.leading, CGFloat(depth) * 14)
        .background(RoundedRectangle(cornerRadius: 5).fill(dropTarget == node.path ? Color.accentColor.opacity(0.25) : .clear).padding(-3))
        .tag(SidebarItem.folder(node.path))
        .draggable(MeetingItem(node.path, in: model.library.meetings.root, times: model.config.timesWhenSharing))
        .dropDestination(for: MeetingItem.self) { items, _ in
            guard !items.isEmpty else { return false }
            model.library.move(items.map(\.path), into: node.path)
            return true
        } isTargeted: { dropTarget = $0 ? node.path : (dropTarget == node.path ? nil : dropTarget) }
        .contextMenu {
            // As an empty folder's page has. During a call there's nothing to start.
            Button("Record Here") { model.recordHere(node.path) }.disabled(model.recording.live != nil)
            Divider()
            Button("Rename…") { draft = node.name; renaming = node }
            Button("New Folder Inside…") { draft = ""; newFolderIn = node.path }
            Button("Show in Finder") { model.library.reveal(node.path) }
            // Every meeting in it and in the folders inside it, once: asked about before anything changes.
            Menu("Apply Category to All Meetings") {
                ForEach(model.library.categories, id: \.self) { category in
                    Button(category) { model.library.applyCategory(category, to: node) }
                }
                if !model.library.categories.isEmpty { Divider() }
                Button("New Category…") { draft = ""; categoryFor = node }
                Button("No Category") { model.library.applyCategory(nil, to: node) }
            }
            Divider()
            Button("Move to Trash") { model.library.trashFolder(node) }
        }
    }
}

/**
 * The Meetings folder isn't where Settings says: moved or renamed in Finder, or on a drive that isn't
 * plugged in. Oatcake doesn't make it again empty, so this says so until it's back (which Oatcake
 * notices by itself; Look again is for when it doesn't) or another is chosen. It's at the top of
 * Home, which would otherwise only say there are no meetings yet and is where the window opens with
 * the sidebar hidden, and at the foot of the sidebar on every other screen.
 */
struct MissingFolderMessage: View {
    @Environment(AppModel.self) private var model
    var font: Font?

    var body: some View {
        Notice(tone: .amber, font: font) {
            Text("Your Meetings folder isn’t there").fontWeight(.semibold)
            Text("Oatcake can’t find \((model.config.outputDir as NSString).abbreviatingWithTildeInPath). It may have been moved or renamed, or be on a drive that isn’t plugged in. Calls are still recorded, and wait under Who’s who until it’s back.")
            // Side by side when there's room for both, one above the other when not.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(alignment: .leading, spacing: 6) { buttons }
            }
            .padding(.top, 6)
        }
    }

    @ViewBuilder private var buttons: some View {
        Button("Choose folder…") { model.chooseMeetingsFolder() }
        Button("Look again") { model.refresh() }
    }
}

/// The sidebar's own: at its foot while the Meetings folder isn't there, except beside Home, which
/// says it itself.
private struct MissingFolderNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.library.isMissing, model.selection != .home {
            MissingFolderMessage(font: .callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .overlay(alignment: .top) { Divider() }
                .background(.bar)
        }
    }
}

/// A newer release: Update installs it and relaunches; Details (when this copy can't update itself) opens Settings.
private struct UpdateNotice: View {
    @Environment(AppModel.self) private var model
    @ViewState private var confirming = false

    var body: some View {
        let u = model.updater
        if let available = u.available {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(u.installing ?? "Oatcake \(available.version) is available").font(.callout.weight(.medium))
                    if let error = u.error, u.installing == nil {
                        Text(error).font(.caption).foregroundStyle(.red).lineLimit(2).help(error)
                    }
                }
                Spacer(minLength: 0)
                if u.installing != nil {
                    ProgressView().controlSize(.small)
                } else if u.blocked != nil {
                    // Opens Settings on its Updates pane.
                    SettingsPaneLink(pane: .updates, title: "Details")
                } else {
                    Button("Update…") { confirming = true }.buttonStyle(.borderedProminent)
                        .installQuestion(available.version, isPresented: $confirming) { Task { await u.install() } }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .overlay(alignment: .top) { Divider() }
            .background(.bar)
        }
    }
}

extension View {
    /// Asked before an update is installed, from the sidebar or Settings: it quits Oatcake, and
    /// whatever is half done in a window goes with it.
    func installQuestion(_ version: String, isPresented: Binding<Bool>, install: @escaping () -> Void) -> some View {
        alert("Install Oatcake \(version)?", isPresented: isPresented) {
            Button("Install and relaunch", action: install)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Oatcake downloads it, quits and reopens on the new version. A Who’s who you haven’t saved yet keeps its audio, but not the names you’ve typed.")
        }
    }
}
