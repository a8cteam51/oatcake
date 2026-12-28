import OatcakeCore
import SwiftUI

private func eventWhen(_ e: CalendarEvent) -> String {
    let cal = Calendar.current
    let day = cal.isDateInToday(e.startDate) ? "Today" : cal.isDateInTomorrow(e.startDate) ? "Tomorrow" : weekdayName(e.startDate)
    return ["\(day) · \(timeOfDay(e.startDate))–\(timeOfDay(e.endDate))", e.callLink.flatMap(callApp)].compactMap { $0 }.joined(separator: " · ")
}

/**
 * Record a call, before it's recorded. On the left, what gets recorded and where it goes: the title,
 * the event, its attendees, one box of settings, and the buttons, which follow the form and stay in
 * view above the strip when it's taller than the room. On the right, what you bring to the call: the
 * open to-dos and the brief from last time at the top, and the prep notes at the bottom. Across the
 * bottom, the strip the call screen has (CallStrip), with the prep typed into its field, so nothing in
 * it moves when recording starts. Where the two sides don't fit (a narrow window, bigger text) they're
 * one column, with the buttons kept below it.
 */
struct NewRecordingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(TextScale.key) private var textScale = 1.0
    let event: CalendarEvent?

    @ViewState private var folder = topLevel
    /// The folder the screen opened with, before a brief's folder or a choice of yours took its place.
    @ViewState private var suggested = topLevel
    /// Where the calendar event's recording goes before anything is chosen: one with a folder isn't
    /// offered a new one (newFolderChoice).
    @ViewState private var eventFolder = CallFolder.topLevel
    @ViewState private var title = ""
    @ViewState private var summaryTemplate: String?
    /// A calendar call's category: its series' latest meeting's to start with (suggestedCategory),
    /// until another or none is chosen. Saved with the meeting, and its brief reads the category too.
    @ViewState private var category: String?
    /// New Category…: the name being typed, while it's asked for.
    @ViewState private var namingCategory = false
    @ViewState private var categoryDraft = ""
    /// The prep as it was last saved, by this screen or by an app over MCP.
    @ViewState private var prep: [String] = []
    @ViewState private var prepDraft = ""
    /// Watches Oatcake's data folder while the screen is open, for prep an app adds over MCP.
    @ViewState private var prepWatcher: FolderWatcher?
    @ViewState private var error = ""
    @ViewState private var starting = false
    /// The microphones there are, once they've been looked for (by the picker in the strip).
    @ViewState private var devices: [InputDevice]?
    /// Several people are on the microphone: off for each new call, as most calls have only you on it.
    @ViewState private var severalOnMic = false
    @ViewState private var previous: (path: String, date: Date?, todo: String)?
    @ViewState private var ticked = Set<Int>()
    /// The folder's newest meetings (candidates), kept until the folder or a meeting in it changes.
    @ViewState private var sortedCandidates = LastResult<TreeNode?, [TreeNode]>()
    /// The earlier meetings a brief would be written from, newest first: none, and there's no Brief section.
    @ViewState private var briefSources: [String] = []
    /// How many of them are the call's category's, not its own series' (the last ones).
    @ViewState private var briefOthers = 0
    /// The meetings briefSources was read from, by the paths changes to them are told by
    /// (Meetings.toldAs), and the changes in the Meetings folder it's looked for again for.
    @ViewState private var briefRead: [String] = []
    @ViewState private var briefChanges = 0
    @ViewState private var ready = false
    /// Whether the chosen model can start without a download, once that's known. Found in a task, not
    /// the body: the first look at Ollama's copy reads all of it.
    @ViewState private var modelReady: Bool?
    /// How tall the column beside the form is: its prep notes are kept at its bottom.
    @ViewState private var sideHeight: CGFloat = 0
    private enum Field { case title, prep }
    @FocusState private var focus: Field?

    var body: some View {
        GeometryReader { geometry in
            let sideBySide = recordCallSideBySide(width: geometry.size.width, textScale: scale)
            let sideWidth = sideBySide ? recordCallSideColumn * scale : 0
            // The form's column: as wide as there's room for, up to 600 points (more with bigger text),
            // in the middle of its side. Placed from the side's own width, not the scroll view's, so a
            // scroll bar appearing doesn't move it.
            let side = geometry.size.width - sideWidth
            let column = max(0, min(600 * scale, side - 56))
            let inset = max(28, (side - column) / 2)
            // In the order they're read and tabbed through: the form, what's beside it, the strip, then
            // the buttons (RecordCallLayout puts them where they go).
            RecordCallLayout(sideBySide: sideBySide, sideWidth: sideWidth) {
                if sideBySide {
                    ScrollView {
                        form.frame(width: column, alignment: .leading)
                            .padding(.leading, inset)
                            .padding(.top, 36)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilitySortPriority(9)
                    .layoutValue(key: RecordCallPart.self, value: .main)
                    sideColumn.accessibilitySortPriority(8).layoutValue(key: RecordCallPart.self, value: .side)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            form
                            if showsTodos { previousTodos.padding(.top, 32) }
                            if showsBrief { briefSection.padding(.top, 28) }
                            prepNotes.padding(.top, 28)
                        }
                        .frame(width: column, alignment: .leading)
                        .padding(.leading, inset)
                        .padding(.vertical, 36)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilitySortPriority(9)
                    .layoutValue(key: RecordCallPart.self, value: .main)
                }
                LiveMicWarning(source: .upcoming($devices)).accessibilitySortPriority(7).layoutValue(key: RecordCallPart.self, value: .band)
                // The strip's parts are 3, 2 and 1 (CallStrip), and the buttons come after them.
                strip(compact: !sideBySide).layoutValue(key: RecordCallPart.self, value: .strip)
                footer(sideBySide: sideBySide)
                    .frame(width: column, alignment: .leading)
                    .padding(.leading, inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Kept below the column it ends: with a hairline over it when that column scrolls under it.
                    .overlay(alignment: .top) { if !sideBySide { Divider() } }
                    .accessibilitySortPriority(0.5)
                    .layoutValue(key: RecordCallPart.self, value: .footer)
            }
        }
        .task {
            if !ready {
                setUp()
                takeBriefFolder()
                focus = .title
            }
            // prep.json is in the data folder, which the Meetings folder's watch doesn't reach. The same
            // kind of watch, for as long as the screen is open: prep an app adds shows without reopening it.
            // Only prep.json's changes are told: a model downloading or a call recording writes in that folder all the time.
            prepWatcher = FolderWatcher(Paths.prep.deletingLastPathComponent(), only: Paths.prep.lastPathComponent) { _ in reloadPrep() }
            reloadPrep()
        }
        .task(id: modelKey) {
            modelReady = nil
            guard let chosen = model.downloads.chosenModel else { return }
            modelReady = await LocalModels.isReady(chosen)
        }
        .task(id: candidateKey) { await loadPrevious() }
        .task(id: briefKey) { await loadBriefSources() }
        .onChange(of: model.library.change) { old, new in if new.touchesBrief(read: briefRead, since: old) { briefChanges += 1 } }
        .onChange(of: folder) { if ready { forgetBriefForAnotherFolder() } }
        // Record Here chosen in the sidebar while this is open. For an event, it's made again instead.
        .onChange(of: model.recordHereAsked) { if ready, event == nil { folder = model.folder } }
        // The folder chosen is renamed or moved: the call still goes in it, not in a new one with its old
        // name. (The brief follows by itself, so it's still this folder's.)
        .onChange(of: model.renames.count) { seen, _ in
            for rename in model.renames.dropFirst(seen) {
                folder = remapped(folder, from: rename.from, to: rename.to)
                suggested = remapped(suggested, from: rename.from, to: rename.to)
            }
        }
        // VoiceOver hears nothing of a brief arriving unless it's told.
        .onChange(of: brief?.writing) { was, writing in
            guard was == true, writing == false, let brief else { return }
            announce(brief.error.map { "Couldn’t write the brief. \(explainModelError($0))" } ?? "Brief ready")
        }
        // A point typed but not entered is kept too. Not once the call is being recorded, from here
        // or from a reminder: its prep notes have gone into the call, and saving them again would
        // bring them back for the next time.
        .onDisappear {
            prepWatcher = nil
            if !starting && (event == nil || model.recording.live?.eventId != event?.id) { addPrep(prepDraft) }
        }
    }

    // MARK: Sizes

    /// View › Bigger Text's size: every text on the screen grows with it, and its controls.
    private var scale: CGFloat { TextScale.clamped(textScale) }

    /// The system font at `size` points at the default text size.
    private func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size * scale, weight: weight) }

    /// A control a step bigger from 115% and two from 145%, so the text in it fits as it grows.
    private func grown(_ size: ControlSize) -> ControlSize {
        let sizes: [ControlSize] = [.mini, .small, .regular, .large, .extraLarge]
        let steps = scale >= 1.45 ? 2 : scale >= 1.15 ? 1 : 0
        return sizes[min(sizes.count - 1, (sizes.firstIndex(of: size) ?? 2) + steps)]
    }

    /// The edge of the settings box: the separator's colour, or a field's edge with Increase Contrast.
    private var edge: Color { contrast == .increased ? Color.line : Color(nsColor: .separatorColor) }

    /**
     * Where a calendar event's recording goes: the folder named like the event (punctuation ignored),
     * or else where the latest meeting of its series is. Failing both, a recurring event gets a new
     * folder named after it and a one-off goes at the top level. Without an event, the folder selected
     * in the sidebar. (Meetings.folderForEvent makes the same choice for a call started from a notification.)
     */
    private func setUp() {
        ready = true
        title = event?.title ?? ""
        do {
            prep = try PrepNotes.load(event?.id)
        } catch {
            model.toast(error.localizedDescription, isError: true)
        }
        guard let event else {
            folder = model.folder.isEmpty ? topLevel : model.folder
            return
        }
        let tree = model.library.tree
        summaryTemplate = suggestedSummaryTemplate(for: event.title, series: event.seriesId, in: tree, config: model.config)
        // Spelt as the menu lists it, so it's the one ticked there.
        category = keptCategory(suggestedCategory(for: event.title, series: event.seriesId, in: tree), spelledAs: model.library.categories)
        eventFolder = suggestedFolder(forCall: event.title, recurring: event.seriesId != nil, series: event.seriesId, in: tree)
        folder = pickerValue(eventFolder)
    }

    /// The new folder the folder pop-up offers, by the name it's made with: the event's, or the title
    /// as `typed` for a call with no event. None for an event that has a folder. The title isn't read
    /// here: read in the body, a letter typed would draw the whole screen again. What follows it as
    /// it's typed is given it by TypedTitle.
    private func newFolderOffer(typed: String) -> String? {
        newFolderChoice(event: event.map { ($0.title, eventFolder) }, typedTitle: event == nil ? typed : "")
    }

    private func folderName(typed: String) -> String {
        folder == newFolder ? newFolderOffer(typed: typed) ?? "" : folder == topLevel ? "" : baseName(folder)
    }

    /// What a call whose title is left blank is called, which the title's placeholder says: the
    /// folder's name, or "Untitled meeting" at the top level. Worked out for a blank title, which is
    /// the only one it's shown or used for, so the body doesn't read what's typed.
    private var blankTitle: String {
        let name = folderName(typed: "")
        return name.isEmpty ? untitledMeeting : name
    }

    // MARK: The form

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            // No "Record a call" above it: the toolbar says that, directly above.
            TextField(blankTitle, text: $title)
                .textFieldStyle(.plain)
                .font(font(26, .heavy))
                .focused($focus, equals: .title)
                .accessibilityLabel("Title")
            if let event {
                eventLine(event).padding(.top, 6)
                if !others(event).isEmpty { attendees(event).padding(.top, 12) }
                if model.config.suggestsIgnoringSeries(of: event) { ignoreSuggestion(for: event).padding(.top, 18) }
            }
            settings.padding(.top, 22)
        }
        .alert("New category", isPresented: $namingCategory) {
            TextField("Category", text: $categoryDraft)
            Button("Use") { category = keptCategory(categoryDraft, spelledAs: model.library.categories) ?? category }
                .disabled(keptCategory(categoryDraft) == nil)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(categoryHint)
        }
    }

    /// "Today · 12:10–12:40 · Zoom · Fictional demo calendar", after the calendars' dots.
    private func eventLine(_ event: CalendarEvent) -> some View {
        let calendars = model.calendar.labels(for: event)
        let names = calendars.isEmpty ? [] : [calendars.map(\.name).joined(separator: ", ")]
        return HStack(alignment: .center, spacing: 7) {
            CalendarBadges(calendars: calendars)
            Text(([eventWhen(event)] + names).joined(separator: " · "))
                .font(font(13).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Everyone invited except you, as chips that wrap at the form's width.
    private func attendees(_ event: CalendarEvent) -> some View {
        FlowLayout(spacing: 6 * scale) {
            ForEach(others(event), id: \.email) { a in
                HStack(spacing: 6 * scale) {
                    Avatar(name: attendeeName(a, names: model.photos.names), size: 20 * scale)
                    Text(attendeeName(a, names: model.photos.names)).font(font(13))
                }
                .padding(.leading, 2 * scale).padding(.trailing, 10 * scale).padding(.vertical, 2 * scale)
                .background(Capsule().fill(Color.fill))
                .help(a.email)
            }
        }
    }

    /// Everyone invited except you.
    private func others(_ event: CalendarEvent) -> [CalendarEvent.Attendee] {
        otherAttendees(event, myName: model.config.myName, names: model.photos.names)
    }

    /// Grey, a hint rather than a warning: a matching title doesn't show that this series replaced the ignored one.
    private func ignoreSuggestion(for event: CalendarEvent) -> some View {
        Notice(tone: .grey, symbol: "eye.slash", font: font(13)) {
            Text("You ignored another recurring event called “\(event.title)”, and this one may have replaced it. It stays in Upcoming unless you ignore it too.")
                .fixedSize(horizontal: false, vertical: true)
            // Side by side, or one above the other where a narrow window has no room for both.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { ignoreSuggestionActions(for: event) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 6) { ignoreSuggestionActions(for: event) }
            }
            .controlSize(grown(.regular))
            .padding(.top, 6)
        }
    }

    @ViewBuilder private func ignoreSuggestionActions(for event: CalendarEvent) -> some View {
        // The call has gone from Upcoming, so its page goes too rather than offering to record an ignored call.
        Button("Ignore this and following events") {
            model.ignore(event, series: true)
            model.cancelNewRecording()
        }
        Button("Dismiss") {
            model.saveConfig(with(model.config) { $0.dismissIgnoreSuggestion(for: event) })
        }
        .buttonStyle(.link)
    }

    /// One box of settings, a row each: its name, and the control at the row's end.
    private var settings: some View {
        VStack(spacing: 0) {
            settingsRow("Folder") {
                // A call with no event offers a new folder named as its title is typed; an event's is
                // named after the event, whatever the title becomes.
                if event == nil {
                    TypedTitle(title: $title) { folderPopUp(typed: $0) }
                } else {
                    folderPopUp(typed: "")
                }
            }
            let templates = model.config.summaryTemplateChoices
            if model.config.offersSummaryTemplates {
                Divider()
                settingsRow("Summary template") {
                    let chosen = model.config.summaryTemplate(named: summaryTemplate)?.name
                    popUp("Summary template", value: chosen ?? "Default") {
                        Picker("Summary template", selection: Binding(get: { chosen }, set: { summaryTemplate = $0 })) {
                            Text("Default").tag(nil as String?)
                            ForEach(templates, id: \.name) { Text($0.name).tag(Optional($0.name)) }
                        }
                    }
                }
            }
            // A calendar call's: one with no event has only the category its meeting is given.
            if event != nil {
                Divider()
                settingsRow("Category") {
                    popUp("Category", value: category ?? "None") {
                        Picker("Category", selection: $category) {
                            Text("None").tag(nil as String?)
                            // The one chosen stays on offer: its series' may be no other meeting's by now.
                            ForEach(model.library.categories + [category].compactMap { $0 }.filter { !model.library.categories.contains($0) }, id: \.self) {
                                Text($0).tag(Optional($0))
                            }
                        }
                        Divider()
                        Button("New Category…") {
                            categoryDraft = ""
                            namingCategory = true
                        }
                    }
                }
                .help(categoryHint)
            }
            Divider()
            // The name and hint are the switch's to VoiceOver, so they're read once, with it.
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Several people are on this microphone")
                    if severalOnMic {
                        Text(severalHint).font(font(12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                Toggle("Several people are on this microphone", isOn: $severalOnMic)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityHint(severalOnMic ? severalHint : "")
            }
            .help("For a meeting in a room: Oatcake tells apart the voices your microphone hears, instead of labelling them all as you")
            .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 8)
            .frame(minHeight: 44 * scale)
        }
        .font(font(14))
        .controlSize(grown(.regular))
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.fill))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(edge))
    }

    /// The folder pop-up, for the title as it's `typed`.
    private func folderPopUp(typed: String) -> some View {
        popUp("Folder", value: folderChoiceName(typed: typed)) {
            Picker("Folder", selection: $folder) {
                if let offer = newFolderOffer(typed: typed) {
                    Text(newFolderLabel(offer)).tag(newFolder)
                    Divider()
                }
                Text("Meetings (top level)").tag(topLevel)
                ForEach(model.library.tree?.allFolders ?? []) { Text(folderPath($0.path)).tag($0.path) }
            }
        }
    }

    private func newFolderLabel(_ name: String) -> String { "New folder, “\(name)”" }

    /// The folder pop-up's title: the choice as its menu names it.
    private func folderChoiceName(typed: String) -> String {
        folder == newFolder ? newFolderLabel(newFolderOffer(typed: typed) ?? untitledMeeting) : folder == topLevel ? "Meetings (top level)" : folderPath(folder)
    }

    /// What's made from the title as it's typed (the folder pop-up, for a call with no event). A view
    /// of its own, so that only it reads the title: the rest of the screen isn't drawn again for each
    /// letter, as PrepField keeps it from being for the prep.
    private struct TypedTitle<Content: View>: View {
        @Binding var title: String
        @ViewBuilder let content: (String) -> Content

        var body: some View { content(title) }
    }

    /**
     * A pop-up menu of `choices` (a Picker, which ticks the one chosen), titled with the choice. Not a
     * Picker itself: macOS draws a pop-up's title in the control's own font, which View › Bigger Text
     * doesn't reach.
     */
    private func popUp<Choices: View>(_ name: String, value: String, @ViewBuilder choices: () -> Choices) -> some View {
        Menu {
            choices().pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 6 * scale) {
                Text(value).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(font(9, .semibold)).accessibilityHidden(true)
            }
            .font(font(14))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.bordered)
        .fixedSize()
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }

    private let severalHint = "Their voices are told apart after the call, as the call’s are."

    /// A row of the settings box. The name is the pop-up's own label to VoiceOver, so it's read once.
    private func settingsRow<Control: View>(_ name: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 16) {
            Text(name).accessibilityHidden(true)
            Spacer(minLength: 0)
            control().labelsHidden()
        }
        .padding(.leading, 14).padding(.trailing, 10)
        .frame(minHeight: 44 * scale)
    }

    // MARK: Below the form

    /// The model line, then the buttons, and what to tell the people on the call. Beside the other
    /// column it follows the form; in one column it stays below it.
    private func footer(sideBySide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Next to Start recording, where it's seen.
            if !error.isEmpty { Notice(tone: .red, font: font(13)) { Text(error) }.padding(.bottom, 12) }
            modelLine.padding(.leading, sideBySide ? 14 : 0).padding(.bottom, sideBySide ? 16 : 12)
            buttons
            Text("Let the people on the call know you’re recording.")
                .font(.scaled(.caption1, textScale))
                .foregroundStyle(.secondary)
                .padding(.top, 8)
        }
        .padding(.top, sideBySide ? 22 : 12)
        .padding(.bottom, sideBySide ? 24 : 14)
    }

    /// Said before it happens, where it's read before Start recording: the first recording brings a
    /// download of several gigabytes with it, unless Ollama's copy matched.
    @ViewBuilder private var modelLine: some View {
        let _ = model.downloads.modelsVersion
        if let chosen = model.downloads.chosenModel, !LocalModels.isDownloaded(chosen), modelReady != true,
           model.downloads.modelDownloads[chosen.id] == nil {
            let detail = modelReady == nil && OllamaModels.shared.hasCandidate(chosen)
                ? "Oatcake will use the model it found in Ollama if it’s an exact match. Otherwise, it downloads \(chosen.downloadSize)."
                : "The language model that writes summaries (\(chosen.downloadSize)) starts downloading when you start recording."
            HStack(alignment: .firstTextBaseline, spacing: 9 * scale) {
                Image(systemName: "arrow.down.circle").accessibilityHidden(true)
                Text(detail).fixedSize(horizontal: false, vertical: true)
            }
            .font(font(13))
            .foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        let returnStarts = !starting && focus != .prep && !model.searching
        return HStack(spacing: 8) {
            Button(action: start) {
                Label(starting ? "Starting…" : "Start recording", systemImage: "circle.fill")
                    .font(font(14, .semibold))
                    .padding(.horizontal, 6)
            }
            .help(returnStarts ? "Start recording (Return)" : "Start recording")
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(grown(.large))
            .disabled(starting)
            // Return starts the recording, except in the prep field, where it adds the point typed,
            // and while search is open over the window: Return is search's then.
            .keyboardShortcut(returnStarts ? .defaultAction : nil)
            if let link = event?.callLink, let url = URL(string: link) {
                Button { NSWorkspace.shared.open(url) } label: { Label("Join the call", systemImage: "video").font(font(14, .medium)) }
                    .controlSize(grown(.large))
                    .help("Opens \(callApp(link) ?? "the call")")
            }
            // Escape too (but not while search is open: Escape closes that). Back to where you were before.
            Button { model.cancelNewRecording() } label: { Text("Cancel").font(font(14)) }
                .controlSize(grown(.large)).buttonStyle(.borderless)
                .help(model.searching ? "Cancel" : "Cancel (Esc)")
                .keyboardShortcut(model.searching ? nil : .cancelAction)
        }
    }

    // MARK: The strip

    /// The call screen's strip: its levels unlit until the call, the prep typed into its field, and
    /// the microphone that will record.
    private func strip(compact: Bool) -> some View {
        VStack(spacing: 0) {
            Divider()
            CallStrip(mic: .upcoming($devices), compactMic: compact) {
                // "Prep" where the call's time will be.
                StripField { Chip(text: "Prep", style: .pending) } words: {
                    PrepField(text: $prepDraft, focus: $focus, font: font(14), placeholder: prepPlaceholder) { addPrep($0) }
                }
            }
        }
    }

    /// The prep field in the strip. A view of its own, so that only it reads what's typed: the rest of
    /// the screen isn't drawn again for each letter.
    private struct PrepField: View {
        @Binding var text: String
        @FocusState.Binding var focus: Field?
        let font: Font
        let placeholder: String
        let add: (String) -> Void

        var body: some View {
            // Grows to take a pasted list, which then becomes a note per line.
            // The placeholder is drawn here rather than by the field, which would wrap it over
            // several lines where it's narrow: on one line, cut short, as the call screen's is.
            TextField("", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(font)
                .lineLimit(1...8)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(placeholder).font(font).foregroundStyle(Color(nsColor: .placeholderTextColor))
                            .lineLimit(1).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .focused($focus, equals: .prep)
                .accessibilityLabel("New prep note")
                .accessibilityHint(placeholder)
                .onSubmit { add(text) }
                .onChange(of: text) { if text.contains(where: \.isNewline) { add(text) } }
        }
    }

    private let prepPlaceholder = "An agenda point or question, then Return. Or paste a list."

    // MARK: Beside the form

    /// What you bring to the call: the open to-dos and the brief at the top, the prep notes at the
    /// bottom, just above the field they're typed into. Taller than the room, it scrolls as one, and
    /// opens at the bottom.
    private var sideColumn: some View {
        ScrollView {
            // At least as tall as the column, less its margins, so the prep notes are at its bottom.
            TopAndBottom(minHeight: max(0, sideHeight - 42)) {
                if showsTodos { previousTodos.padding(.bottom, 24) }
                if showsBrief { briefSection.padding(.bottom, 28) }
                prepNotes
            }
            .padding(.top, 26).padding(.horizontal, 28).padding(.bottom, 16)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sideHeight = $0 }
        // Over the scroll view's edge rather than beside it: the two scroll views meet under the
        // toolbar, where a gap between them would show as a line through it.
        .overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1).allowsHitTesting(false) }
    }

    /// A heading in the column beside the form, and the hint under it.
    private func heading(_ text: String) -> some View {
        Text(text).font(font(13, .semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(font(12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Open to-dos from last time

    private var showsTodos: Bool { model.config.todosEnabled && !openTodos.isEmpty }

    /// The top level isn't a series, so there's nothing to carry over from "last time". Sorted again
    /// only when the folder or a meeting in it changes: the body asks for these (candidateKey) each
    /// time it runs.
    private var candidates: [TreeNode] {
        folder == newFolder || folder == topLevel ? [] : sortedCandidates(model.library.tree?.find(folder)) { Array(listedIn($0).prefix(8)) }
    }
    /// Re-read only when the folder or its meetings change: ticking a to-do rewrites todo.md, which
    /// refreshes the tree, and that mustn't reset the list (a mis-tick stays visible to undo).
    private var candidateKey: String { folder + "\n" + candidates.map(\.path).joined(separator: "\n") }

    /// Open to-dos from the latest earlier meeting in this folder that had any. Only their todo.md
    /// files are read, off the main thread.
    private func loadPrevious() async {
        previous = nil
        ticked = []
        let meetings = model.library.meetings, paths = candidates.map(\.path)
        let found = await offTaskThreads {
            paths.lazy.compactMap { path in (try? meetings.readTodo(path)).flatMap { parseTodos($0).isEmpty ? nil : (path, $0) } }.first
        }
        // Another folder was chosen meanwhile: its own read is on its way.
        guard !Task.isCancelled, let found, let m = candidates.first(where: { $0.path == found.0 }) else { return }
        previous = (found.0, meetingDate(m), found.1)
    }

    private var openTodos: [Todo] {
        guard let previous else { return [] }
        return parseTodos(previous.todo).filter { !$0.done || ticked.contains($0.line) }
    }

    private var previousTodos: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Open to-dos from \(previous?.date.map { compactDate($0) } ?? "last time")")
            hint("Ticking one ticks it in that meeting").padding(.top, 2)
            VStack(alignment: .leading, spacing: 9 * scale) {
                ForEach(openTodos, id: \.line) { t in
                    TodoRow(todo: t, checkboxSize: 15 * scale, tick: { tick(t) }) {
                        EmptyView()
                    } trailing: {
                        // Lowered to sit on the task's first line, being smaller.
                        Text(ownerLabel(t.owner, model.config.myName)).font(font(12.5)).foregroundStyle(.secondary).padding(.top, 1.5 * scale)
                    }
                }
            }
            .font(font(14))
            .padding(.top, 11)
        }
    }

    private func tick(_ t: Todo) {
        guard let p = previous else { return }
        // The file is ticked as it is now, not written over with the copy this screen has been holding.
        model.library.tick(p.path, t, undo: undoManager) { [previous = $previous, ticked = $ticked] text in
            guard let text else {
                Task { await loadPrevious() }
                return
            }
            previous.wrappedValue = (p.path, p.date, text)
            ticked.wrappedValue.insert(t.line)
        }
    }

    // MARK: Brief

    private var showsBrief: Bool { !briefSources.isEmpty || brief != nil }

    /// This call's brief, when it was written for the folder that's chosen.
    private var brief: CallBrief? { model.briefs[event?.id].flatMap { $0.folder == folder ? $0 : nil } }

    /// The screen is made again each time it's come back to (Back from a meeting the brief links to,
    /// say), on the folder `setUp` suggests. A brief kept for this call may have been written for
    /// another folder, chosen by hand: that folder is taken again, so the brief is still the call's.
    private func takeBriefFolder() {
        suggested = folder
        folder = folderTaken(suggested: suggested, brief: model.briefs[event?.id], tree: model.library.tree)
        forgetBriefForAnotherFolder()
    }

    /// A brief is kept with the folder chosen when it was asked for, which coming back to the screen
    /// chooses again (takeBriefFolder). Choosing another lets it go, and one still being written is
    /// stopped, so the folder taken again is never one you've since moved away from.
    private func forgetBriefForAnotherFolder() {
        if let kept = model.briefs[event?.id], kept.folder != folder { model.briefs.forget(event?.id) }
    }

    /// Looked for again when the folder changes (a call with no event is briefed from the folder
    /// chosen), when another category is chosen, and when a change in the Meetings folder touches what
    /// it was looked for in: a summary may have been written since.
    private var briefKey: String { "\(folder)\n\(briefChanges)\n\(category ?? "")" }

    /// Looked at again when another model is chosen, and when a model's file arrives or goes.
    private var modelKey: String { "\(model.downloads.chosenModel?.id ?? "")\n\(model.downloads.modelsVersion)" }

    /// Which of the call's earlier meetings have a summary: found, and read from their files, off the
    /// main thread.
    private func loadBriefSources() async {
        guard let tree = model.library.tree else { return }
        let meetings = model.library.meetings, folder = folder, event = event, category = category, start = model.library.change
        let (found, others, read) = await offTaskThreads {
            let earlier = earlierMeetingPaths(in: tree, folder: folder, event: event)
            let inCategory = categoryMeetings(in: tree, category: category, besides: earlier)
            let found = OatcakeCore.briefSources(meetings, earlier: earlier, inCategory: inCategory)
            return (found, found.filter(inCategory.contains).count, briefReads(earlier, inCategory: inCategory).map(meetings.toldAs))
        }
        // Another folder was chosen meanwhile: its own read is on its way.
        guard !Task.isCancelled else { return }
        briefSources = found
        briefOthers = others
        briefRead = read
        // Changed while it was looked for, after the tree it was looked for in was read.
        if model.library.change.touchesBrief(read: read, since: start) { briefChanges += 1 }
    }

    /// From the meetings as they are when it's asked for, not as they were when the section was drawn.
    private func writeBrief() {
        guard let tree = model.library.tree else { return }
        let earlier = earlierMeetingPaths(in: tree, folder: folder, event: event)
        model.briefs.write(for: event?.id, folder: folder, suggested: suggested, earlier: earlier,
                           category: category.map { ($0, categoryMeetings(in: tree, category: $0, besides: earlier)) },
                           invitees: event.map { others($0).map { attendeeName($0, names: model.photos.names) } } ?? [],
                           config: model.config, downloads: model.downloads, meetings: model.library.meetings)
    }

    /// "From the last 3 meetings’ summaries and to-dos": what the model is given, said before it's
    /// asked. With the call's category's latest other meeting among them, "…, and the latest other
    /// call in “Acme”", or that call alone when the series has none of its own.
    private var briefFrom: String {
        let todos = model.config.todosEnabled ? " and to-dos" : ""
        let own = briefSources.count - briefOthers
        let other = briefOthers > 0 ? "the latest other call in “\(category ?? "")”" : nil
        guard own > 0 else { return "From \(other ?? ""): its summary\(todos)" }
        return (own == 1 ? "From the last meeting’s summary\(todos)" : "From the last \(own) meetings’ summaries\(todos)") + (other.map { ", and \($0)" } ?? "")
    }

    /// The brief's heading, what it's written from, then where Write a brief is: the button, the brief
    /// being written, the brief, or why it couldn't be.
    private var briefSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Brief")
            if !briefSources.isEmpty { hint(briefFrom).padding(.top, 2) }
            VStack(alignment: .leading, spacing: 8) {
                if let brief, brief.writing {
                    Notice(tone: .blue, font: font(13)) {
                        Text(brief.waitingForModel ? "Waiting for the language model…" : "Writing the brief…").fontWeight(.semibold)
                        if let status = model.downloads.modelDownloadStatus {
                            Text("\(status). The brief is written as soon as it’s here.")
                        } else if brief.text != nil {
                            Text("The brief that’s here stays until the new one is ready.")
                        }
                    }
                } else if let error = brief?.error {
                    Notice(tone: .red, font: font(13)) {
                        ModelError(raw: error, prefix: "Couldn’t write the brief. ")
                        if brief?.text != nil { Text("The brief that was here was kept.") }
                        HStack(spacing: 10) {
                            Button("Try again") { writeBrief() }.disabled(briefSources.isEmpty)
                            // What stopped it is usually put right in Settings: the model, or its download.
                            SettingsPaneLink(pane: .models, title: "Open Settings").buttonStyle(.link)
                        }
                        .controlSize(grown(.regular))
                        .padding(.top, 6)
                    }
                }
                if let text = brief?.text {
                    // One text, so a drag selects all of it (BriefText).
                    BriefText(text: text)
                    if brief?.writing == false, brief?.error == nil {
                        HStack(spacing: 10) {
                            Button("Write it again") { writeBrief() }.disabled(briefSources.isEmpty).controlSize(grown(.regular))
                            Text("Shown during the call too, and kept until it’s over or you quit Oatcake. It isn’t carried into the call’s notes.")
                                .font(.scaled(.caption1, textScale)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else if brief == nil {
                    Button("Write a brief") { writeBrief() }.font(font(13)).controlSize(grown(.regular))
                }
            }
            .padding(.top, 10)
        }
    }

    // MARK: Prep notes

    /// The notes so far, newest last, above the field in the strip that takes them. The hint says
    /// what happens to them until there's one.
    private var prepNotes: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Prep notes")
            if prep.isEmpty {
                hint("Kept until the call, then carried into its notes").padding(.top, 2)
            } else {
                VStack(alignment: .leading, spacing: 9 * scale) {
                    ForEach(Array(prep.enumerated()), id: \.offset) { _, p in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            // The call screen's chip for a prep note, which it keeps there.
                            Chip(text: "Prep", style: .prep).frame(width: 46 * scale, alignment: .leading)
                            Text(p).font(font(15)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button { changePrep { try PrepNotes.remove(event?.id, p) } } label: {
                                // 24 points to click around a small ✕, which stays on the line's baseline.
                                Image(systemName: "xmark").font(.system(size: 9 * scale, weight: .semibold))
                                    .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] }
                                    .frame(width: 24 * scale, height: 24 * scale).contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .help("Remove this prep note").accessibilityLabel("Remove “\(p)”")
                        }
                    }
                }
                .padding(.top, 11)
            }
        }
    }

    /**
     * Prep notes are saved as they change, so they're still here when you come back to this call. Each
     * change is made to the prep as it's saved now, not as this screen last showed it (an app may
     * have added to it over MCP), and the screen then shows what was saved. False when it couldn't be.
     */
    @discardableResult
    private func changePrep(_ change: () throws -> [String]) -> Bool {
        do {
            prep = try change()
            return true
        } catch {
            model.toast(error.localizedDescription, isError: true)
            return false
        }
    }

    private func addPrep(_ text: String) {
        let lines = prepLines(text)
        // Kept in the field if it couldn't be saved, rather than lost.
        if lines.isEmpty || changePrep({ try PrepNotes.add(event?.id, lines) }) { prepDraft = "" }
    }

    /// The prep as it's saved now, when it isn't what's shown: an app has added to it.
    private func reloadPrep() {
        guard let saved = try? PrepNotes.load(event?.id) else { return }
        if saved != prep { prep = saved }
    }

    private func start() {
        guard !starting else { return } // a held or repeated Return
        error = ""
        starting = true
        do {
            var target = folder == topLevel ? "" : folder
            if folder == newFolder {
                // The name the pop-up showed. A top-level folder with this name already exists: use it.
                let named = folderName(typed: title)
                if let existing = model.library.tree?.subfolders.first(where: { loose($0.name) == loose(named) }) {
                    target = existing.path
                } else if model.library.meetings.isMissing {
                    // Made with the meeting once it's saved: making it now would make the Meetings folder again, empty.
                    target = named
                } else {
                    target = try model.library.meetings.createFolder(in: "", named: named)
                }
            }
            // As saved at this moment, with anything an app has added since the screen last looked. Prep
            // that can't be read is what the screen shows: the call isn't held up for it.
            let notes = ((try? PrepNotes.load(event?.id)) ?? prep) + prepLines(prepDraft)
            let name = title.trimmed.isEmpty ? blankTitle : title.trimmed
            try model.recording.startRecording(title: name, folder: target,
                                     options: .init(eventId: event?.id, series: event?.seriesId, prep: notes,
                                                    attendees: event.map { others($0).map { attendeeName($0, names: model.photos.names) } } ?? [],
                                                    attendeeEmails: event.map { attendeeEmails(others($0), among: $0.attendees, names: model.photos.names, voices: model.photos.voices) } ?? [:],
                                                    summaryTemplate: model.config.summaryTemplate(named: summaryTemplate)?.name,
                                                    category: category,
                                                    calendarIDs: event.map { model.calendar.sourceIDs(for: $0) } ?? [],
                                                    severalOnMic: severalOnMic))
        } catch {
            self.error = error.localizedDescription
            starting = false
        }
    }
}

/// Views one under another from the top, the last one at the bottom: as far down as `minHeight` takes
/// it, or under the others when they're taller.
private struct TopAndBottom: Layout {
    let minHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: max(minHeight, sizes.map(\.height).reduce(0, +)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (i, view) in subviews.enumerated() {
            let height = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            if i == subviews.count - 1 { y = max(y, bounds.maxY - height) }
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }
}

/// Record a call's parts, as RecordCallLayout places them.
private enum RecordCallPart: LayoutValueKey {
    /// The form (side by side), or everything above the buttons (one column): it scrolls.
    case main
    /// The column beside the form.
    case side
    /// What's wrong with the microphone, across the screen above the strip.
    case band
    case strip
    /// The model line and the buttons.
    case footer

    static let defaultValue = RecordCallPart.main
}

/**
 * Lays out Record a call, its parts given in the order they're read and tabbed through (the buttons
 * last). The strip is across the bottom, and the microphone's band above it. Side by side, the form
 * is as tall as it is, its buttons directly under it, until that's taller than the room: then the
 * buttons stay above the strip and the form scrolls above them. The column beside it is the full
 * height. In one column, the buttons are always above the strip.
 */
private struct RecordCallLayout: Layout {
    let sideBySide: Bool
    let sideWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        func part(_ part: RecordCallPart) -> LayoutSubview? { subviews.first { $0[RecordCallPart.self] == part } }
        func height(_ view: LayoutSubview?, width: CGFloat) -> CGFloat { view?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height ?? 0 }
        func place(_ view: LayoutSubview?, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
            view?.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: height))
        }
        var bottom = bounds.maxY
        for below in [part(.strip), part(.band)] {
            let h = height(below, width: bounds.width)
            bottom -= h
            place(below, x: bounds.minX, y: bottom, width: bounds.width, height: h)
        }
        let room = max(0, bottom - bounds.minY)
        let formWidth = bounds.width - (sideBySide ? sideWidth : 0)
        let footer = part(.footer), main = part(.main)
        let footerHeight = height(footer, width: formWidth)
        // The scroll view's own height is its content's: as tall as the form, up to what's left.
        let mainHeight = max(0, sideBySide ? min(height(main, width: formWidth), room - footerHeight) : room - footerHeight)
        place(main, x: bounds.minX, y: bounds.minY, width: formWidth, height: mainHeight)
        place(footer, x: bounds.minX, y: bounds.minY + mainHeight, width: formWidth, height: footerHeight)
        place(part(.side), x: bounds.minX + formWidth, y: bounds.minY, width: sideWidth, height: room)
    }
}

// MARK: - Microphones

/// The colours what's said of the microphone is written in (the choices and what's said are the core's: Microphones.swift).
extension MicTone {
    var color: Color {
        switch self {
        case .plain: .secondary
        case .warning: .amber
        case .failure: .red
        }
    }
}

extension MicHint {
    var color: Color { tone.color }
}

extension UpcomingMic {
    var color: Color { tone.color }
}

/// The microphone picker in Settings. (Record a call has the call screen's, in its strip: LiveMicPicker.)
struct MicPicker: View {
    @Environment(AppModel.self) private var model
    let devices: [InputDevice]

    var body: some View {
        Picker("Microphone", selection: Binding(get: { model.config.mic?.uid ?? sameAsMac },
                                                set: { model.setMic(chooseMic($0, devices, current: model.config.mic)) })) {
            ForEach(micChoices(model.config.mic, devices, markMissing: false), id: \.value) { Text($0.label).tag($0.value) }
        }
        .labelsHidden()
    }
}

/// Lays children out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (items: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !current.items.isEmpty && current.width + spacing + size.width > width {
                rows.append(current)
                current = ([], 0, 0)
            }
            current.width += (current.items.isEmpty ? 0 : spacing) + size.width
            current.height = max(current.height, size.height)
            current.items.append(i)
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
