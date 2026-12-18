import OatcakeCore
import SwiftUI

/// A person's page: the meetings they were in, newest first, and the to-dos they own, which is what
/// the Meetings folder already says (each meeting's people, each to-do's owner). Above them, what
/// their public Gravatar profile says, when Settings › People has Gravatar on and Oatcake has their
/// email address (PersonPhotos): the one thing on it that's looked up anywhere; and their notes, from
/// their file in the People folder (PeopleNotes), to read with the profile or edit as Markdown.
struct PersonView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    /// How many open to-dos the list below has just now: a tick there shows in it before the app has
    /// read the file back, and the counts under the name and beside To-dos go with the list. nil until
    /// the list is on screen.
    @ViewState private var openListed: Int?
    /// Their notes as last read: whether notes are kept, and each of their files, newest first, with
    /// what's typed in it and not saved yet. nil until read.
    @ViewState private var notes: (state: PeopleNotesState, files: [NotesShown])?
    /// Counts the reads asked for: one overtaken by a later one isn't shown.
    @ViewState private var loads = 0
    /// Edit: their notes as Markdown, rather than read with the profile.
    @ViewState private var editing = false
    @ViewState private var status = SaveStatus.quiet
    @ViewState private var saveTask: Task<Void, Never>?
    let name: String

    /// One of their files of notes: its text, or why it can't be read.
    struct NotesShown: Sendable {
        var file: NotesFile
        var text: String?
        var problem: String?
    }

    var body: some View {
        let todos = model.config.todosEnabled
        let page = personPage(name, in: model.library.tree, items: model.library.todoItems, myName: model.config.myName, todos: todos)
        let open = todos ? openListed ?? page.open.count : nil
        ScrollView {
            // Lazy: your own page lists every meeting you've saved.
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Avatar(name: page.name, size: 44)
                    // No name beside it: the toolbar says whose page this is, directly above.
                    if !page.isEmpty { Text(counts(meetings: page.meetings.count, open: open)).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    if hasNotes {
                        if editing || status == .failed {
                            HStack(spacing: 6) {
                                Text(status.text).foregroundStyle(status == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                                if status == .failed { Button("Try again") { flush() }.buttonStyle(.link) }
                            }
                            .font(.callout)
                        }
                        viewSwitch
                    }
                }
                let profile = model.photos.profile(for: page.name)
                if editing, hasNotes {
                    noteEditors
                } else if profile != nil || hasNotes {
                    // One piece of text, to select and copy in one drag: the profile and the notes.
                    SelectableMarkdown(markdown: readMarkdown(profile: profile?.markdown), fontSize: 13 * TextScale.clamped(textScale),
                                       label: hasNotes ? "Profile and notes" : "Gravatar profile", onWebLink: openWebLink)
                        // No narrower than nothing: the text alone would ask for 400 points (SelectableMarkdown.narrowest).
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 16)
                        // A web link goes to openWebLink with its text. Nothing else in a profile or
                        // in notes is opened: left to the system, a file or another app's link would be.
                        .environment(\.openURL, OpenURLAction { _ in .discarded })
                }
                notesLines
                if model.library.tree == nil {
                    // The Meetings folder is still being read, just after launch: not "nobody of this name".
                    EmptyView()
                } else if page.isEmpty {
                    nobody(todos: todos)
                } else {
                    // Home's headings and rows: how many beside each heading, and each meeting as Recent
                    // meetings has it.
                    heading("Meetings", count: page.meetings.count, counted: "\(page.meetings.count) meeting\(page.meetings.count == 1 ? "" : "s")")
                    if page.meetings.isEmpty {
                        Text("No meetings under this name.").foregroundStyle(.secondary)
                    }
                    ForEach(page.meetings) { meeting in
                        if meeting.id != page.meetings.first?.id { Divider() }
                        PageMeetingRow(meeting: meeting)
                    }
                    if let open {
                        heading("To-dos", count: open, counted: "\(open) open to-do\(open == 1 ? "" : "s")")
                        // The To-dos page's own rows, ticked and undone as they are there.
                        TodosView(person: name)
                    }
                }
            }
            .pageColumn()
        }
        .navigationTitle(page.name)
        .onPreferenceChange(OpenTodosListed.self) { [listed = $openListed] count in listed.wrappedValue = count }
        .onAppear { load() }
        // Read again for a change in the People folder (made in Finder or another editor, say), not
        // for one anywhere in the Meetings folder; and when another Meetings folder is chosen.
        .onChange(of: model.library.change) { old, new in if new.touches([peopleFolder], since: old) { load() } }
        .onChange(of: model.library.meetings.root) { load() }
        .onDisappear { flush() }
    }

    // MARK: Notes

    /// Whether this page has notes to show or type in: notes are kept, and this is a person (not a
    /// label like "Voice 2").
    private var hasNotes: Bool { notes?.state == .on && isAPerson(name) }

    /// Their files to show: each of theirs, or the one they'd have, to type into, while there's none.
    private var shownFiles: [NotesShown] {
        guard let files = notes?.files else { return [] }
        if !files.isEmpty { return files }
        let stem = notesFileStem(name)
        return stem.isEmpty ? [] : [NotesShown(file: NotesFile(name: stem + ".md", person: plainName(name), key: notesKey(name)), text: "")]
    }

    /// Read: the profile, then their notes, each file of them; a file's name is said only when they
    /// have two. A file that can't be read is said below (notesLines), not here.
    private func readMarkdown(profile: String?) -> String {
        let readable = shownFiles.filter { $0.text != nil }
        let several = readable.count > 1
        let notes = readable.map { shown in
            let text = shown.text ?? ""
            let written = notesAreEmpty(text) ? text.trimmed + "\n\n*No notes yet. Choose Edit to add some.*" : text
            return several ? "*\(shown.file.name)*\n\n" + written : written
        }
        return ([profile] + (hasNotes ? notes : [])).compactMap { $0?.trimmed }.filter { !$0.isEmpty }.joined(separator: "\n\n---\n\n")
    }

    /// What's said about their files under the profile and notes: a copy to tidy up, one that can't be read.
    @ViewBuilder private var notesLines: some View {
        if hasNotes, let files = notes?.files {
            VStack(alignment: .leading, spacing: 6) {
                if files.count > 1 {
                    Label("\(plainName(name)) has \(files.count) files of notes in the People folder, newest first: one is likely a copy left by syncing. Tidy them into one in Finder.",
                          systemImage: "doc.on.doc")
                }
                ForEach(files.filter { $0.text == nil }, id: \.file.name) { shown in
                    Label(shown.problem ?? "“\(shown.file.name)” can’t be read.", systemImage: "exclamationmark.triangle")
                }
            }
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
        }
    }

    /// Edit: each of their files that can be read, as Markdown, the whole file.
    private var noteEditors: some View {
        let scale = TextScale.clamped(textScale)
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(shownFiles.filter { $0.text != nil }, id: \.file.name) { shown in
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(peopleFolder) › \(shown.file.name)", systemImage: "doc.text").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: Binding(get: { text(in: shown.file.name) }, set: { typed($0, in: shown.file.name) }))
                        .font(.system(size: 12.5 * scale, design: .monospaced))
                        .accessibilityLabel(shown.file.name)
                        // As tall as the notes, and never less than eight lines (a line being 15 points
                        // at 12.5-point type): the page scrolls.
                        .frame(minHeight: 120 * scale)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line))
                }
            }
        }
        .padding(.top, 16)
    }

    /// Read or Edit: their notes read with the profile, or as their file's Markdown.
    private var viewSwitch: some View {
        Picker("View", selection: Binding(get: { editing }, set: { flush(); editing = $0; status = .quiet })) {
            Text("Read").tag(false)
            Text("Edit").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .help("Read their notes with their profile, or edit their file’s Markdown")
    }

    private func text(in file: String) -> String {
        notes?.files.first { $0.file.name == file }?.text ?? ""
    }

    /// What's typed is kept by the app (AppModel.noteEdits) and saved 600 ms after the last keystroke,
    /// and straight away on leaving the page or switching to Read.
    private func typed(_ text: String, in file: String) {
        model.noteEdits.typed(text, in: file, before: self.text(in: file), under: model.library.meetings.root)
        if let at = notes?.files.firstIndex(where: { $0.file.name == file }) {
            notes?.files[at].text = text
        } else if let shown = shownFiles.first, shown.file.name == file {
            // Their first file, typed into before it's made.
            notes?.files = [NotesShown(file: shown.file, text: text)]
        }
        status = .saving
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { flush() }
        }
    }

    private func flush() {
        saveTask?.cancel()
        let root = model.library.meetings.root
        guard model.noteEdits.isWaiting(under: root) else { return }
        let outcomes = model.saveNoteEdits()
        // Not one typed in another Meetings folder, chosen before this one: that waits for it.
        if model.noteEdits.hasFailed(under: root) {
            status = .failed
        } else if !outcomes.isEmpty {
            // A file had changed meanwhile, so what was typed went beside it (saveNoteEdits says so):
            // the file as it is now is shown.
            status = .quiet
            load()
        } else {
            // Written. A read begun before this has the file as it was, and would show that over what
            // was typed (and the next keystroke take it as what's on disk), so it's dropped. The write
            // is heard as a change to the People folder, which reads it again.
            loads += 1
            if status == .saving { status = .saved }
        }
    }

    /// Reads their files off the main thread. What's typed in one and not saved yet stays on screen.
    private func load() {
        loads += 1
        let at = loads, root = model.library.meetings.root, name = name
        Task {
            let read = await offTaskThreads { () -> (PeopleNotesState, [NotesShown]) in
                let notes = PeopleNotes(root: root)
                let files = notes.files(for: name).map { file in
                    do { return NotesShown(file: file, text: try notes.read(file)) } catch { return NotesShown(file: file, problem: error.localizedDescription) }
                }
                return (notes.state(), files)
            }
            guard at == loads else { return }
            notes = (read.0, read.1.map { shown in
                var shown = shown
                if shown.text != nil, let typed = model.noteEdits.text(in: shown.file.name, under: root) { shown.text = typed }
                return shown
            })
        }
    }

    /// A verified account's link: the profile is the person's own words, so it's checked as a
    /// summary's links are (linkClick) before the browser is opened.
    private func openWebLink(_ text: String, _ url: URL) {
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

    /// Growing with the text size, as these headings did before they had Home's look.
    private func heading(_ title: String, count: Int, counted: String) -> some View {
        SectionHeading(title: title, count: count, counted: counted, scale: textScale)
            .padding(.top, 28)
            .padding(.bottom, 6)
    }

    /// "3 meetings · 1 open to-do", under their name. `open` is nil with to-dos turned off.
    private func counts(meetings: Int, open: Int?) -> String {
        [meetings == 0 ? "No meetings" : "\(meetings) meeting\(meetings == 1 ? "" : "s")",
         open.map { $0 == 0 ? "No open to-dos" : "\($0) open to-do\($0 == 1 ? "" : "s")" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Nobody of this name has been met: no meetings and no to-dos.
    private func nobody(todos: Bool) -> some View {
        EmptyState(title: todos ? "No meetings or to-dos under this name" : "No meetings under this name", symbol: "person.2",
                   description: "A person’s page lists the meetings saved with their name\(todos ? " and the to-dos they own" : ""). If a meeting has them under another spelling, choose Rename People… in that meeting’s ⋯ menu.")
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
    }
}
