import OatcakeCore
import SwiftUI

/// The palette, to choose someone's colour from: it's theirs on every screen from then on.
private struct ColorChoice: View {
    let name: String
    let done: () -> Void

    var body: some View {
        let chosen = chosenColor(name)
        let palette = SwatchColour.allCases
        ColourSwatchPopover(title: "\(name)’s colour", selected: chosen.map { palette[$0] }, choose: { colour in
            chooseColor(palette.firstIndex(of: colour), for: name)
            done()
        }, reset: chosen == nil ? nil : {
            chooseColor(nil, for: name)
            done()
        })
    }
}

/**
 * People: everyone named in a saved meeting, everyone whose voice Oatcake recognises, and anyone with
 * a file of notes in the People folder. Clicking someone opens their page (their notes, the meetings
 * they were in and the to-dos they own). Their ⋯ menu chooses
 * their colour and, for a voice Oatcake recognises, renames, merges or forgets it and adds, changes
 * or removes its email address: what Settings › People used to list.
 */
struct PeopleView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    /// Listed by name, rather than whoever was met most recently first.
    @AppStorage("peopleByName") private var byName = false
    /// The voices Oatcake recognises: nil until they've been read.
    @ViewState private var voices: [KnownVoice]?
    /// Everyone listed, as last worked out: when the Meetings folder, the voices or your name change,
    /// not each time the page is drawn (every letter typed into Rename draws it).
    @ViewState private var everyone: [PersonSummary] = []
    @ViewState private var renaming: KnownVoice?
    /// Whose email address is being added or changed.
    @ViewState private var addressing: KnownVoice?
    @ViewState private var forgetting: KnownVoice?
    /// Who's being merged, and into whom: asked first, as the two can't be told apart again.
    @ViewState private var merging: (voice: KnownVoice, into: KnownVoice, dropsOldest: Bool)?
    /// Whose colour is being chosen (their row's ID).
    @ViewState private var coloring: String?
    @ViewState private var draft = ""
    /// What Find Duplicates… found, still to be checked, while its sheet is open.
    @ViewState private var duplicates: [PossibleDuplicate]?

    var body: some View {
        let todos = model.config.todosEnabled
        let listed = byName ? everyone.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } : everyone
        let known = everyone.filter { $0.voice != nil }.count
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                // No "People" above it: the toolbar says that, directly above.
                // Until the Meetings folder and the voices have been read, just after launch: not "nobody".
                if model.library.tree != nil, voices != nil {
                    if case .heldByMeetings(let folder) = model.notesSeen?.state {
                        // Not taken over: the meetings in it stay where they are (PeopleNotes.state).
                        Label("Notes on people are off: the “\(folder)” folder in your Meetings folder holds meetings. Rename that folder to keep a file of notes for each person in a new People folder.",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 14)
                    }
                    if listed.isEmpty {
                        EmptyState(title: "Nobody yet", symbol: "person.2",
                                   description: "People are listed here once a meeting is saved with their names.")
                            .frame(maxWidth: .infinity).padding(.top, 24)
                    } else {
                        // "and notes" for someone known only by their file of notes.
                        let noted = listed.contains { $0.meetings == 0 && $0.voice == nil }
                        Text("\(listed.count == 1 ? "1 person" : "\(listed.count) people") from your meetings\(noted ? " and notes" : "")\(known == 0 ? "" : ", \(known) recognised by voice"). Click someone for their meetings\(todos ? " and to-dos" : "").")
                            .foregroundStyle(.secondary).padding(.bottom, 14)
                        ForEach(listed) { person in
                            if person.id != listed.first?.id { Divider() }
                            row(person, todos: todos)
                        }
                    }
                }
            }
            .pageColumn()
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Picker("Sort by", selection: $byName) {
                    Text("Most recent first").tag(false)
                    Text("By name").tag(true)
                }
                .fixedSize()
                // Named here too: alone in its toolbar item, the picker was read out as its arrows' image.
                .accessibilityLabel("Sort by")
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
            // What's done to the page as a whole. Nothing is looked for until it's chosen.
            ToolbarItem(placement: .automatic) {
                Menu {
                    Button("Find Duplicates…") { lookForDuplicates() }
                        .disabled(model.library.tree == nil || voices == nil)
                } label: {
                    // Named on the image too: a toolbar menu is read out by its image's name.
                    Label { Text("More") } icon: { Image(systemName: "ellipsis").accessibilityLabel("More") }
                }
                .menuIndicator(.hidden)
                .accessibilityLabel("More")
                .help("Find people who may be listed under two names")
            }
        }
        // Read off the main thread, and again when a meeting is saved: that's when a voice is learnt.
        // A read overtaken by a newer one (its task cancelled) isn't shown: it can finish after it.
        .task(id: model.voicesChanged) {
            let read = await offTaskThreads { knownVoices() }
            if !Task.isCancelled { voices = read }
        }
        .onChange(of: Source(tree: model.library.tree, items: model.library.todoItems, voices: voices, me: model.config.myName, todos: todos,
                             notes: model.notesSeen?.files.map(\.person) ?? []), initial: true) {
            // A label like "Voice 2" is someone different in each meeting, so it isn't a person here.
            everyone = people(in: model.library.tree, voices: voices ?? [], items: model.library.todoItems, myName: model.config.myName, todos: todos,
                              notes: model.notesSeen?.files.map(\.person) ?? [])
                .filter { isAPerson($0.name) }
        }
        .alert("Rename \(renaming?.name ?? "")", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $draft)
            Button("Rename") {
                if let voice = renaming {
                    let renamed = change {
                        try renameVoice(voice.name, to: draft)
                        carryChosenColor(from: voice.name, to: draft.trimmed)
                    }
                    if renamed { renameNotes(voice.name, to: draft.trimmed) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let voice = renaming, draft.trimmed != voice.name, (voices ?? []).contains(where: { $0.name == draft.trimmed }) {
                Text("\(draft.trimmed) is already here: the two become one person.")
            } else {
                Text("The name Oatcake uses when it recognises their voice from now on. Meetings already saved keep the name they were saved with: Rename People… in a meeting’s ⋯ menu changes it there.")
            }
        }
        .alert(merging.map { "Merge \($0.voice.name) into \($0.into.name)?" } ?? "", isPresented: Binding(get: { merging != nil }, set: { if !$0 { merging = nil } })) {
            Button("Merge", role: .destructive) {
                if let m = merging {
                    change {
                        try mergeVoice(m.voice.name, into: m.into.name)
                        carryChosenColor(from: m.voice.name, to: m.into.name)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let m = merging { Text(mergeQuestion(m.voice.name, into: m.into.name, dropsOldest: m.dropsOldest)) }
        }
        .alert(addressing.map { "\($0.email == nil ? "Add" : "Change") \($0.name)’s email address" } ?? "",
               isPresented: Binding(get: { addressing != nil }, set: { if !$0 { addressing = nil } })) {
            TextField("Email address", text: $draft)
            Button("Save") { if let voice = addressing { change { try setVoiceEmail(voice.name, to: draft) } } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Kept with their voice on this Mac. While Settings › People has Gravatar on, their photo and public profile are looked up by a scrambled form of it. A later call whose invite has another address for them under this name replaces it.")
        }
        .alert("Forget \(forgetting?.name ?? "")’s voice?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Forget", role: .destructive) { if let voice = forgetting { change { try forgetVoice(voice.name) } } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Oatcake won’t recognise their voice or suggest their name any more, and their email address goes too. Meetings already saved aren’t changed, so anyone in one stays listed here.")
        }
        .sheet(isPresented: Binding(get: { duplicates != nil }, set: { if !$0 { duplicates = nil } })) {
            DuplicatesSheet(pairs: duplicates ?? [], merge: merge, notTheSame: notTheSame)
        }
    }

    /// A voice renamed takes its person's file of notes with it (PeopleNotes.rename), in place of an
    /// empty one for the new name. If the new name has notes already, both stay, and that's said.
    private func renameNotes(_ old: String, to new: String) {
        let notes = PeopleNotes(root: model.library.meetings.root)
        // Typing waiting to be saved goes into the file under its old name first.
        model.saveNoteEdits()
        switch notes.rename(old, to: new) {
        case .none, .renamed: break
        case .kept(let old, let new):
            model.toast("Both “\(old)” and “\(new)” are kept in the People folder, as \(plainName(String(new.dropLast(3)))) had notes already. Copy what you want from one into the other.",
                        isError: true)
        case .failed(let why):
            model.toast(why, isError: true)
        }
    }

    /// Find Duplicates…: everyone listed, against the voiceprints and the pairs already checked, read
    /// off the main thread. The sheet opens on what it found, or to say it found nobody.
    private func lookForDuplicates() {
        // Not someone known only by their notes: there's no meeting or voice of theirs to merge or rename.
        let listed = everyone.filter { $0.meetings > 0 || $0.voice != nil }
        let me = model.config.myName
        Task {
            switch await offTaskThreads({ Result { try findDuplicates(among: listed, myName: me) } }) {
            case .success(let found): duplicates = found
            case .failure(let error): model.toast(error.localizedDescription, isError: true)
            }
        }
    }

    /// Merge… in Find Duplicates, once asked: what Merge Into does, the one-word name into the fuller
    /// one, or the fuller into the one-word name when that's the one chosen to keep. The pair is
    /// remembered as checked, as both can still be listed: saved meetings keep their names.
    private func merge(_ pair: PossibleDuplicate, intoFirstName: Bool) {
        guard let short = pair.short.voice, let full = pair.full.voice else { return }
        let (voice, into) = intoFirstName ? (full, short) : (short, full)
        let merged = change {
            try mergeVoice(voice.name, into: into.name)
            carryChosenColor(from: voice.name, to: into.name)
        }
        guard merged else { return }
        // Merged, it goes from the list whatever happens next: its Merge… would now find no voice to merge.
        duplicates?.removeAll { $0.id == pair.id }
        do { try CheckedDuplicates.add(pair) } catch { model.toast(error.localizedDescription, isError: true) }
    }

    /// Not the same person, in Find Duplicates: remembered, so the pair isn't listed again.
    private func notTheSame(_ pair: PossibleDuplicate) {
        do {
            try CheckedDuplicates.add(pair)
            duplicates?.removeAll { $0.id == pair.id }
        } catch {
            model.toast(error.localizedDescription, isError: true)
        }
    }

    /// What the list is worked out from: not every change in the Meetings folder (a transcript
    /// edited), only one to the tree, which has who was in each meeting, or to the to-dos. Each is
    /// set again only when a read finds it different, so comparing them is quick until then.
    private struct Source: Equatable {
        var tree: TreeNode?
        var items: [TodoItem]
        var voices: [KnownVoice]?
        var me: String
        var todos: Bool
        /// Whose files of notes are in the People folder.
        var notes: [String]
    }

    /// One person: clicking anywhere but their menu opens their page.
    private func row(_ person: PersonSummary, todos: Bool) -> some View {
        let me = personKey(person.name) == personKey(model.config.myName)
        let what = todos ? "meetings and to-dos" : "meetings"
        return HStack(spacing: 12) {
            Button { model.openPerson(person.name) } label: {
                HStack(spacing: 12) {
                    Avatar(name: person.name, size: 32)
                        .popover(isPresented: Binding(get: { coloring == person.id }, set: { if !$0 { coloring = nil } }), arrowEdge: .bottom) {
                            ColorChoice(name: person.name) { coloring = nil }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(person.name).fontWeight(.medium).lineLimit(1)
                            if me { Text("You").foregroundStyle(.secondary) }
                        }
                        .font(.scaled(.body, textScale))
                        Text(detail(person, todos: todos)).font(.scaled(.callout, textScale)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(me ? "Show your \(what)" : "Show \(person.name)’s \(what)")
            .accessibilityLabel("\(person.name)\(me ? ", you" : ""), \(detail(person, todos: todos))")
            if let voice = person.voice {
                Image(systemName: "waveform").foregroundStyle(.secondary)
                    .help(recognised(voice))
                    .accessibilityLabel(recognised(voice))
            }
            Menu {
                actions(person)
            } label: {
                Image(systemName: "ellipsis").accessibilityLabel("More")
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More for \(person.name)")
            .help(person.voice == nil ? "Show their \(what) or choose their colour" : "Show their \(what), choose their colour, rename, merge or forget their voice, or add or change their email address")
        }
        .padding(.vertical, 8)
        .contextMenu { actions(person) }
    }

    /// What can be done about one person, in their ⋯ menu and when they're right-clicked.
    @ViewBuilder private func actions(_ person: PersonSummary) -> some View {
        Button("Show Meetings") { model.openPerson(person.name) }
        Button("Choose Colour…") { coloring = person.id }
        if let voice = person.voice {
            let others = (voices ?? []).filter { $0.name != voice.name }
            Divider()
            Button("Rename…") {
                draft = voice.name
                renaming = voice
            }
            if !others.isEmpty {
                // Two people Oatcake recognises become one, under the name picked.
                Menu("Merge Into") {
                    ForEach(others) { other in
                        Button(other.name) { merging = (voice, other, mergedFingerprints(voice.name, into: other.name) > maxSamplesPerPerson) }
                    }
                }
            }
            Button("Forget Voice…") { forgetting = voice }
            Button(voice.email == nil ? "Add Email…" : "Change Email…") {
                draft = voice.email ?? ""
                addressing = voice
            }
            if voice.email != nil { Button("Remove Email") { change { try removeVoiceEmail(voice.name) } } }
        }
    }

    /// "3 meetings · last 24 Nov · 2 open to-dos · jane@example.com", under their name.
    private func detail(_ person: PersonSummary, todos: Bool) -> String {
        let meetings = person.meetings == 0 ? "No saved meetings" : "\(person.meetings) meeting\(person.meetings == 1 ? "" : "s")"
        return [meetings,
                person.lastMet.map { "last \(compactDate($0))" },
                todos && person.openTodos > 0 ? "\(person.openTodos) open to-do\(person.openTodos == 1 ? "" : "s")" : nil,
                // Their address, from a calendar invite or typed here, if they have one. It stays on this Mac.
                person.voice?.email]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// What the voice mark beside someone says.
    private func recognised(_ voice: KnownVoice) -> String {
        if voice.calls == 0 { return "Oatcake will recognise their voice again after the next call you save with them" }
        let calls = "Oatcake recognises their voice, from \(voice.calls) call\(voice.calls == 1 ? "" : "s")"
        return voice.lastSaved.map { "\(calls), last \(compactDate($0))" } ?? calls
    }

    /// A change to the voices Oatcake keeps. One that couldn't be made is said in a note; either way
    /// the list is read again. Returns whether it was made.
    @discardableResult
    private func change(_ work: () throws -> Void) -> Bool {
        var made = true
        do { try work() } catch {
            logFailure(.files, "Changing the voices", error)
            model.toast(error.localizedDescription, isError: true)
            made = false
        }
        voices = knownVoices()
        // Someone forgotten, or an email address added, changed, removed or moved to another name: their photo and profile follow.
        model.photos.refresh()
        return made
    }
}

/// What's asked before two voices are merged, from a row's Merge Into or Find Duplicates' Merge…: the
/// two can't be told apart again.
private func mergeQuestion(_ name: String, into other: String, dropsOldest: Bool) -> String {
    "Oatcake recognises both voices as \(other) from now on, and \(name)’s voice is no longer kept apart. Meetings already saved keep the names they have."
        + (dropsOldest ? " Oatcake keeps \(maxSamplesPerPerson) fingerprints for one person, so the oldest of theirs go." : "")
}

/**
 * Find Duplicates…: the pairs it found, each with why it's suspected, Merge… (when both have a voice
 * to merge) and Not the same person. Merge… asks which name to keep, the full one first. A pair goes
 * from the list once either is done. With none, it says so.
 */
private struct DuplicatesSheet: View {
    let pairs: [PossibleDuplicate]
    let merge: (PossibleDuplicate, _ intoFirstName: Bool) -> Void
    let notTheSame: (PossibleDuplicate) -> Void
    @Environment(\.dismiss) private var dismiss
    /// The pair being merged, asked first: which of its two names to keep.
    @ViewState private var merging: (pair: PossibleDuplicate, dropsOldest: Bool)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Find duplicates").font(.headline)
            if pairs.isEmpty {
                Text("Nobody seems to be listed under two names.")
                Text("Find Duplicates looks for a first name on its own and the one full name that starts with it. Pairs you’ve merged here, or said aren’t the same person, aren’t listed again.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Each may be one person listed under two names: a first name on its own, and the one full name that starts with it. Merge… makes their voices one under the name you choose, as Merge Into does; meetings already saved keep the names they have.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(pairs) { pair in
                            if pair.id != pairs.first?.id { Divider() }
                            row(pair).padding(.vertical, 10)
                        }
                    }
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .alert(merging.map { "Merge \($0.pair.short.voice?.name ?? "") and \($0.pair.full.voice?.name ?? "")?" } ?? "",
               isPresented: Binding(get: { merging != nil }, set: { if !$0 { merging = nil } })) {
            if let m = merging, let voice = m.pair.short.voice, let into = m.pair.full.voice {
                Button("Keep \(into.name)", role: .destructive) { merge(m.pair, false) }
                Button("Keep \(voice.name)", role: .destructive) { merge(m.pair, true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            // Either name can be the one kept, so the question names neither as the one that stays.
            if let m = merging {
                Text("Oatcake recognises both voices under the name you keep from now on, and the other is no longer kept apart. Meetings already saved keep the names they have."
                     + (m.dropsOldest ? " Oatcake keeps \(maxSamplesPerPerson) fingerprints for one person, so the oldest of theirs go." : ""))
            }
        }
    }

    private func row(_ pair: PossibleDuplicate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                person(pair.short)
                Image(systemName: "arrow.left.and.right").foregroundStyle(.secondary).accessibilityHidden(true)
                person(pair.full)
            }
            Text(why(pair)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Not the same person") { notTheSame(pair) }
                if pair.canMerge, let voice = pair.short.voice, let into = pair.full.voice {
                    Button("Merge…") { merging = (pair, mergedFingerprints(voice.name, into: into.name) > maxSamplesPerPerson) }
                        .help("Make \(voice.name)’s voice and \(into.name)’s one, under the name you keep")
                }
            }
        }
    }

    /// One of the two: their avatar, name and how many meetings they were in.
    private func person(_ person: PersonSummary) -> some View {
        HStack(spacing: 8) {
            Avatar(name: person.name, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(person.name).fontWeight(.medium).lineLimit(1)
                Text(person.meetings == 0 ? "No saved meetings" : "\(person.meetings) meeting\(person.meetings == 1 ? "" : "s")")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Why the pair is listed, and what to do when their voices can't be merged here.
    private func why(_ pair: PossibleDuplicate) -> String {
        let names = "“\(pair.full.name)” starts with “\(pair.short.name)”"
        if pair.sameVoice { return names + ", and it’s the same voice too." }
        if pair.canMerge { return names + ". Oatcake can’t compare their voices yet, so this is from the names alone." }
        return names + ". Oatcake doesn’t know both their voices, so there’s nothing to merge here: to make them one person, use Rename People… in the ⋯ menu of each meeting with “\(pair.short.name)”."
    }
}
