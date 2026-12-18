import OatcakeCore
import SwiftUI

extension SettingsView {
    /// Other apps' MCP access to the Meetings folder. They start `Oatcake --mcp` themselves, so
    /// there's nothing here to start or stop: only whether it may read, and what to give an app.
    var mcp: some View {
        Section {
            Toggle("Let other apps read my meetings", isOn: bind(\.mcpEnabled))
            if model.mcpOffNotSaved, !model.config.mcpEnabled {
                Text(model.mcpAddingOffNotSaved ? "Oatcake couldn’t save this, so apps you’ve added it to can still read your meetings and add to them."
                                                : "Oatcake couldn’t save this, so apps you’ve added it to can still read your meetings.")
                    .settingsHint(.amber)
                Button("Retry saving") { model.retrySavingMCPOff() }
            }
            if model.config.mcpEnabled {
                if model.config.mcpApprovedRoot == nil {
                    Text("Oatcake couldn’t check the Meetings folder, so apps can’t read it yet. Check it above, then turn this off and on again.")
                        .settingsHint(.amber)
                }
                // A switch of its own, off to start with: reading can't change anything, and this can.
                Toggle(isOn: bind(\.mcpWritesEnabled)) {
                    Text("Let other apps add to my meetings")
                    Text("They can tick off and add to-dos, add a line to a meeting’s notes and add prep notes to an upcoming call, but never change a transcript or delete anything. What’s said on a call reaches the app’s model when it reads a meeting, so a sentence in a transcript could steer it into writing to your notes or to-dos: check what it adds.")
                }
                if model.mcpAddingOffNotSaved, !model.config.mcpWritesEnabled {
                    Text("Oatcake couldn’t save this, so apps you’ve added it to can still add to your meetings.")
                        .settingsHint(.amber)
                    Button("Retry saving") { model.retrySavingMCPOff() }
                }
                Text("Add Oatcake to an app that supports MCP with this:").settingsHint()
                // All of it in view: it's short, and it's there to be selected and copied whole.
                Text(verbatim: MCPServer.configuration(executable: Bundle.main.executablePath ?? ""))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                    // Named as a group around the text, not as the text itself: a name on selectable
                    // text sent SwiftUI round in a loop when VoiceOver read it just after it appeared,
                    // and Oatcake crashed (#262). Inside the group, the text can still be read and selected.
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("MCP configuration")
            }
        } header: {
            // What it does, in plain words: MCP is named in the setup shown once it's on.
            Text("Other apps")
        } footer: {
            Text("An app you add Oatcake to starts its reader itself, whether or not Oatcake is open, and can read your whole Meetings folder while this is on. An app that uses an online model may send what it reads to that service.")
                .settingsHint()
        }
    }

    @ViewBuilder var storage: some View {
        Section {
            LabeledContent {
                Button("Choose…") { model.chooseMeetingsFolder() }
            } label: {
                Text("Meetings folder")
                Text(shortPath(model.config.outputDir)).font(.system(.caption, design: .monospaced)).help(model.config.outputDir)
            }
            if model.library.isMissing {
                Text("This folder isn’t there. It may have been moved or renamed, or be on a drive that isn’t plugged in: put it back, or choose it again.")
                    .settingsHint(.amber)
            }
            Toggle(isOn: bind(\.keepAudio)) {
                Text("Keep call audio after saving")
                Text("When off, the audio is deleted once a meeting is saved. The transcript, notes and summary stay.")
            }
        } header: {
            Text("Storage")
        } footer: {
            Text("Choosing another Meetings folder doesn’t move anything: meetings already in the old one stay where they are.").settingsHint()
        }
        AfterSaveSection()
        Section("Import") {
            RecordingImportRow()
            ImportRow(source: "Granola", hint: "Pick the .zip from Granola’s export. Each note becomes a meeting; ones already here are skipped.",
                      pick: model.library.importGranolaExport)
            ImportRow(source: "Quill", hint: "Pick the .zip from Quill’s backup. Each meeting becomes a meeting, with its recording; ones already here are skipped.",
                      pick: model.library.importQuillBackup)
        }
    }
}

/// "~/Documents/…/Meetings": long paths lose their middle; hover shows the full path.
private func shortPath(_ full: String) -> String {
    let p = full.replacingOccurrences(of: #"^/Users/[^/]+"#, with: "~", options: .regularExpression)
    return p.count <= 46 ? p : "\(p.prefix(20))…\(p.suffix(24))"
}

/**
 * Settings › Storage › When a meeting is saved: a script or a Shortcut of yours, run once for each
 * meeting saved while it's set, when the meeting is ready (AfterSave.swift in the core). Off to
 * start with. What a script can do as Oatcake is said under it.
 */
private struct AfterSaveSection: View {
    @Environment(AppModel.self) private var model
    /// The Shortcuts on this Mac, by name, as last listed: nil until they have been.
    @ViewState private var shortcuts: [String]?
    /// `shortcuts list` didn't answer.
    @ViewState private var unlisted = false
    /// What's wrong with the chosen script, as last looked at: it may be made executable in Terminal meanwhile.
    @ViewState private var problem: String?

    var body: some View {
        let config = model.config
        Section {
            Group {
                Picker(selection: Binding(get: { config.afterSave }, set: { choice in model.saveConfig(with(model.config) { $0.afterSave = choice }) })) {
                    Text("Nothing").tag(AfterSave.off)
                    Text("A script").tag(AfterSave.script)
                    Text("A Shortcut").tag(AfterSave.shortcut)
                } label: {
                    Text("Run")
                    Text("Once for each meeting saved from now on, given its folder: when its summary and to-dos have been written, or as soon as it’s saved when no summary is to come.")
                }
                switch config.afterSave {
                case .off: EmptyView()
                case .script: scriptRows(config.afterSaveScript)
                case .shortcut: shortcutRows(config.afterSaveShortcut)
                }
            }
            .task(id: config.afterSaveScript) { look() }
            .task(id: config.afterSave) { if config.afterSave == .shortcut { await list() } }
            // Made executable in Terminal, or a Shortcut made in Shortcuts, while Settings was open.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                look()
                if model.config.afterSave == .shortcut { Task { await list() } }
            }
        } header: {
            Text("When a meeting is saved")
        } footer: {
            switch config.afterSave {
            case .off: EmptyView()
            case .script:
                Text("A script Oatcake runs can use the permissions you’ve given Oatcake: the microphone and system audio, and your calendars, reminders and folders such as Documents once you’ve let Oatcake use them. Its path is kept in Oatcake’s settings file, config.json, which any program running as you can change. Choose only a script you trust. Oatcake itself doesn’t send the meeting anywhere: what the script does with it, such as sending it on, is up to it.")
                    .settingsHint()
            case .shortcut:
                Text("Oatcake itself doesn’t send the meeting anywhere: what the Shortcut does with it, such as sending it on, is up to it.").settingsHint()
            }
        }
    }

    @ViewBuilder private func scriptRows(_ path: String?) -> some View {
        LabeledContent {
            Button("Choose…") { chooseScript() }
        } label: {
            Text("Script")
            if let path {
                Text(shortPath(path)).font(.system(.caption, design: .monospaced)).help(path)
            } else {
                Text("Choose the script to run.").foregroundStyle(Color.amber)
            }
        }
        if path != nil, let problem { Text(problem).settingsHint(.amber) }
        Text("It runs in the meeting’s folder, given the folder’s path as its one argument, and is stopped if it’s still going after 5 minutes. macOS gives apps a short PATH, so name other programs by their full path. What it prints goes in after-save.log, in Oatcake’s data folder.")
            .settingsHint()
    }

    /// The Shortcuts to choose from. One chosen that has gone from Shortcuts (renamed, deleted) is
    /// said, rather than another chosen for you.
    @ViewBuilder private func shortcutRows(_ chosen: String?) -> some View {
        // Until they've been listed, the one chosen is all there is to show.
        let names = shortcuts ?? chosen.map { [$0] } ?? []
        let listed = names.contains { $0 == chosen }
        Picker(selection: Binding(get: { listed ? chosen ?? "" : "" },
                                  set: { name in if !name.isEmpty { model.saveConfig(with(model.config) { $0.afterSaveShortcut = name }) } })) {
            if !listed { Text("Choose a Shortcut").tag("") }
            ForEach(names, id: \.self) { Text($0).tag($0) }
        } label: {
            Text("Shortcut")
            if unlisted {
                Text("Oatcake couldn’t list your Shortcuts.").foregroundStyle(Color.amber)
            } else if shortcuts?.isEmpty == true {
                Text("There are no Shortcuts on this Mac yet. Make one in the Shortcuts app, then choose it here.").foregroundStyle(Color.amber)
            } else if let chosen, shortcuts != nil, !listed {
                Text("There’s no Shortcut called “\(chosen)” any more. Choose another: until you do, it can’t run.").foregroundStyle(Color.amber)
            } else if chosen == nil {
                Text("Choose the Shortcut to run.").foregroundStyle(Color.amber)
            }
        }
        Text("It’s given the meeting’s folder as its input, and is stopped if it’s still going after 5 minutes.").settingsHint()
    }

    private func look() {
        problem = model.config.afterSaveScript.flatMap { OatcakeCore.scriptProblem($0) }
    }

    private func list() async {
        let names = await shortcutNames()
        unlisted = names == nil
        shortcuts = names ?? shortcuts
    }

    /// Any file can be chosen, as a script has no one type (`.sh`, `.py` or none at all): whether it
    /// can run is said under it.
    private func chooseScript() {
        let panel = NSOpenPanel()
        panel.title = "Choose a script"
        panel.message = "Oatcake runs it with the folder of each meeting saved from now on."
        panel.prompt = "Choose"
        panel.canChooseDirectories = false
        if let current = model.config.afterSaveScript { panel.directoryURL = URL(fileURLWithPath: current).deletingLastPathComponent() }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.saveConfig(with(model.config) { $0.afterSaveScript = url.path })
    }
}

/// Settings › Storage › Import from Granola or Quill: the export's meetings go into a folder named after it.
private struct ImportRow: View {
    @Environment(AppModel.self) private var model
    let source: String
    let hint: String
    let pick: (@escaping ImportProgress) async -> Void
    @ViewState private var running = false
    /// Meetings handled and how many there are: set once a file is picked, 0 of 0 until the export has been read.
    @ViewState private var progress: (done: Int, total: Int)?

    var body: some View {
        LabeledContent {
            // One import at a time: the model knows of one that this row, if it was made afresh since, doesn't.
            Button(running || model.library.importing == source ? "Importing…" : "Import…") { Task { await run() } }
                .disabled(running || model.library.isImporting)
        } label: {
            Text("Import from \(source)")
            if running, let progress, progress.total == 0 {
                ProgressView { Text("Reading the export…").foregroundStyle(.secondary) }.progressViewStyle(.linear)
            } else if running, let progress {
                ProgressView(value: Double(progress.done), total: Double(progress.total)) {
                    Text("Importing \(progress.done) of \(progress.total) meetings…").foregroundStyle(.secondary)
                }
            } else if model.library.importing == source {
                // Settings was closed and opened again while it ran: it's still going, without the count.
                ProgressView { Text("Importing…").foregroundStyle(.secondary) }.progressViewStyle(.linear)
            } else {
                // What the last import did is the app's to remember, so it's here whenever Settings is opened.
                let outcome = model.library.importOutcomes[source]
                Text(outcome?.text ?? hint)
                    .foregroundStyle(outcome?.failed == true ? Color.red : Color.secondary)
            }
        }
    }

    private func run() async {
        running = true
        defer { running = false; progress = nil }
        // On the main queue, in order, as the import reports from its background task.
        await pick { done, total in DispatchQueue.main.async { progress = (done, total) } }
    }
}

/// Settings › Storage › Import a recording: an audio or video file becomes a recording, transcribed
/// and checked in Who's who like a call. Where it has got to is the app's to know (File › Import
/// Recording… starts one too), so this row only shows it.
private struct RecordingImportRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Not a meeting's own audio being read (Regenerate Transcript…), which isn't an import.
        let importing = model.library.importingToRegenerate ? nil : model.library.importingRecording
        LabeledContent {
            Button(importing == nil ? "Import…" : "Importing…") { model.importRecording() }
                .disabled(model.library.isImporting)
        } label: {
            Text("Import a recording")
            if let importing {
                ProgressView(value: model.library.importFraction) { Text("Importing “\(importing)”…").foregroundStyle(.secondary) }
            } else {
                let outcome = model.library.importOutcomes[Library.recordingImport]
                Text(outcome?.text ?? "Pick an audio or video file, such as a voice memo or a call recorded in another app. It’s transcribed like a call, and you name its voices in Who’s who. The file itself isn’t changed or moved.")
                    .foregroundStyle(outcome?.failed == true ? Color.red : Color.secondary)
            }
        }
    }
}
