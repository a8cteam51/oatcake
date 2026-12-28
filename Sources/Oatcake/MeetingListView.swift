import OatcakeCore
import SwiftUI

/// The middle column: the selected folder's meetings, newest first (every meeting for the top level),
/// or those of the tag or category chosen in the sidebar, from every folder.
struct MeetingListView: View {
    @Environment(AppModel.self) private var model
    /// The meetings selected with ⌘- or ⇧-click. One selected meeting is the open one, so this only
    /// matters when there are several.
    @ViewState private var picked: Set<String> = []
    /// The folder's meetings in order, sorted again only when the folder or a meeting in it changes:
    /// the body runs again for each arrow key through the list, as it reads what's selected.
    @ViewState private var sortedRows = LastResult<Listed, [TreeNode]>()

    /// What the list is of: a folder, and the tag or category that narrows it, if one does.
    private struct Listed: Equatable {
        var folder: TreeNode?
        var group: MeetingGroup?
    }

    var body: some View {
        let folder = model.library.tree?.find(model.folder) ?? model.library.tree
        // A tag or category chosen in the sidebar: its meetings, in place of the folder's.
        let group = model.group
        // The top level lists every meeting, each labelled with the folder it's in; so does a tag or a
        // category, whose meetings are from every folder.
        let everything = folder?.path.isEmpty ?? true
        let rows = sortedRows(Listed(folder: folder, group: group)) { listedIn($0.folder, group: $0.group) }
        // What's listed, and how many, are named in the toolbar above the list, as Mail names a mailbox.
        // A tag's or a category's name says which of the two it is under it.
        let title = group?.name ?? (everything ? "All meetings" : baseName(folder!.path))
        let above = if let group {
            "\(group.kind) · "
        } else if everything || parentOf(folder!.path).isEmpty {
            ""
        } else {
            "\(folderPath(parentOf(folder!.path))) · "
        }
        let subtitle = folder == nil ? "" : "\(above)\(rows.count) meeting\(rows.count == 1 ? "" : "s")"
        Group {
            if folder == nil {
                // The Meetings folder is still being read, just after launch: not "no meetings".
                Color.clear
            } else if rows.isEmpty {
                // Record here is in the main pane beside this, which an empty folder leaves free. A folder
                // lists only its own meetings: one whose meetings are all in the folders inside it says so,
                // and has its page beside this instead.
                let inside = folder?.allMeetings.count ?? 0
                Text(everything ? "No meetings yet."
                     : inside == 1 ? "This folder’s one meeting is in a folder inside it."
                     : inside > 1 ? "This folder’s \(inside) meetings are in the folders inside it."
                     : "No meetings in this folder yet.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Picking a meeting leaves this list as it is, rather than swapping it for the meeting's folder.
                // Picking several (⌘- or ⇧-click) leaves the open meeting open, for acting on them all at once.
                let listed = Set(rows.map(\.path))
                // Worked out once, not again for each row.
                let shown = selected(in: listed)
                let chosen = rows.filter { shown.contains($0.path) }
                List(selection: Binding(get: { shown }, set: { paths in
                    picked = paths
                    if paths.count == 1, let p = paths.first { model.selectMeeting(p) }
                })) {
                    ForEach(rows, id: \.listRow) { m in
                        MeetingListRow(meeting: m, everything: everything, folder: folder?.path ?? "")
                            .draggable(MeetingItem(m.path, in: model.library.meetings.root, times: model.config.timesWhenSharing))
                            .tag(m.path)
                    }
                }
                .listStyle(.plain)
                // Named, as the sidebar's list is: VoiceOver had nothing to tell the two apart by.
                .accessibilityLabel("Meetings")
                // Right-clicking a selected meeting acts on every selected one; any other, on just that one.
                .contextMenu(forSelectionType: String.self) { paths in
                    let nodes = rows.filter { paths.contains($0.path) }
                    if nodes.count == 1, let m = nodes.first {
                        // The same as the meeting's own ⋯ menu.
                        MeetingMenuItems(model: model, node: m)
                    } else if nodes.count > 1 {
                        MoveMenu(model: model, paths: nodes.map(\.path), title: "Move \(nodes.count) Meetings To")
                        Button("Show in Finder") { model.library.reveal(nodes.map(\.path)) }
                        Divider()
                        Button("Move \(nodes.count) Meetings to Trash…") { model.trash(nodes) }
                    }
                }
                // File › Move to Trash (⌘⌫, as in Finder) acts on the selection while the list has the
                // keyboard; the next meeting opens, as in Mail.
                .focusedValue(\.trashMeetings, chosen.isEmpty ? nil : { model.trash(chosen) })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        // Search, over the list: it opens over the window and finds meetings anywhere. A button
        // rather than a field, which didn't fit beside the folder's name with the sidebar hidden.
        .toolbar {
            // The first into the » menu in a window too narrow for the toolbar: Edit › Search Meetings
            // has it too.
            ToolbarItem(placement: .automatic) { SearchButton() }.leavesToolbar(first: true)
        }
        // A meeting opened from elsewhere (the sidebar, a search, a reminder) ends a selection of several.
        .onChange(of: selectedPath) { picked = [] }
    }

    private var selectedPath: String? {
        if case .meeting(let path, _) = model.selection { return path }
        return nil
    }

    /// What the list shows as selected: the meetings picked, while there are several still listed;
    /// otherwise the open meeting.
    private func selected(in listed: Set<String>) -> Set<String> {
        let several = picked.intersection(listed)
        return several.count > 1 ? several : Set([selectedPath].compactMap { $0 })
    }
}

/// Opens search, as ⌥⌘F does: over the meeting list, and in the toolbar of the meeting or the folder's
/// page while the list is folded away for Ask, which would take the only one with it.
struct SearchButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { if model.searching { model.searching = false } else { model.searchMeetings() } } label: {
            Label("Search", systemImage: "magnifyingglass")
        }
        .help("Search every meeting’s title, folder, summary, to-dos, notes and transcript (⌥⌘F)")
    }
}

private extension TreeNode {
    /// What a meeting's row is known by in the list: its path, and what's in its title line and preview
    /// (its title, calendar badges and summary). The list doesn't always measure a row again when
    /// what's in it changes: before every row was the same height, a meeting saved while the list was
    /// showing kept the height it had before its summary was written, with the preview cut off (#272).
    /// Listed under a new name once any of these change, it's measured again.
    var listRow: String {
        [path, title ?? "", (calendarIDs ?? []).map(\.uuidString).joined(separator: ","), preview].joined(separator: "\u{1}")
    }
}

/// A meeting as the meeting list writes it: its day and time, its title (and its folder, among every
/// folder's meetings) and the first line of its summary. A person's page lists their meetings the same way.
struct MeetingListRow: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    let meeting: TreeNode
    /// Listed among every folder's meetings, so each says which folder it's in.
    let everything: Bool
    /// The folder the list is of, whose name a title needn't repeat.
    var folder = ""

    var body: some View {
        let m = meeting
        let date = meetingDate(m)
        let title = meetingTitle(m)
        let calendars = model.calendar.labels(for: m.calendarIDs)
        // Every row is the same height, whatever it has to show (#304), so a meeting with no title
        // line or no summary yet isn't a bare date among taller rows, and a row doesn't grow when its
        // summary arrives.
        let titled = everything || !sameAsFolder(title, folder) || !calendars.isEmpty
        let writing = m.preview.isEmpty && model.jobs.summarising.contains(m.path)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(date.map { shortDay($0) } ?? m.name).fontWeight(.semibold).lineLimit(1)
                if let date {
                    // Read out, it was an element of its own between the date and the time.
                    Text("·").foregroundStyle(.tertiary).accessibilityHidden(true)
                    Text(timeOfDay(date)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 4)
                if m.granola {
                    // Its background reaches past the word rather than padding it: padded, the label
                    // made the line, and so the row, a point taller at some text sizes.
                    Text("Granola").font(.scaled(.caption2, textScale, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.fill).padding(.vertical, -1))
                }
            }
            ZStack(alignment: .topLeading) {
                // What holds the height, never seen: a title line and two lines of preview.
                // `lineLimit(2, reservesSpace: true)` held less: much less for an empty preview, and a
                // point or two less than two real lines at some text sizes.
                VStack(alignment: .leading, spacing: 3) {
                    Text(" ").fontWeight(.medium).lineLimit(1)
                    Text("\n").font(.scaled(.caption1, textScale))
                }
                .hidden().accessibilityHidden(true)
                // What there is to show, from the top: with no title line (it would only repeat the
                // folder's name) the preview moves up and has the line's room for a third line of its
                // own. With no summary and none being written (saved without one, or it couldn't be
                // written), there's no preview.
                VStack(alignment: .leading, spacing: 3) {
                    if titled {
                        let parent = parentOf(m.path)
                        HStack(spacing: 5) {
                            CalendarBadges(calendars: calendars, describe: true)
                            if everything, !parent.isEmpty {
                                (Text(folderPath(parent)).fontWeight(.medium) + Text(sameAsFolder(title, parent) ? "" : " · \(title)").foregroundStyle(.secondary))
                                    .lineLimit(1)
                            } else {
                                Text(title).fontWeight(.medium).lineLimit(1)
                            }
                        }
                    }
                    if writing || !m.preview.isEmpty {
                        // As the meeting's page says it: waiting its turn for the model (ModelServer), or writing.
                        Text(writing ? (model.jobs.summaryWaitsForModel(m.path) ? "Waiting for the language model…" : "Writing the summary…") : m.preview)
                            .font(.scaled(.caption1, textScale)).foregroundStyle(.secondary)
                            .lineLimit(titled ? 2 : 3)
                    }
                }
            }
        }
        .font(.scaled(.body, textScale))
        .padding(.vertical, 4)
    }
}
