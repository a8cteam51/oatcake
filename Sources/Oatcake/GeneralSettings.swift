import EventKit
import OatcakeCore
import SwiftUI

extension SettingsView {
    @ViewBuilder var general: some View {
        let config = model.config
        Section("You") {
            TextField(text: bind(\.myName), prompt: Text("Your name")) {
                Text("Your name")
                Text("Labels your microphone track in every transcript.")
            }
        }

        Section("App") {
            Toggle(isOn: bind(\.runInBackground)) {
                Text("Run in the background")
                Text("Keeps Oatcake in the menu bar, but not running in the Dock, after you close its last window. Turn this off to quit when the last window closes and any work has finished.")
            }
        }

        Section("Recording") {
            LabeledContent {
                // At the right-hand edge, where the switches and After a call's pop-up end.
                MicPicker(devices: devices ?? []).frame(width: 270, alignment: .trailing)
            } label: {
                Text("Microphone")
                if let devices {
                    let hint = micHint(config.mic, devices)
                    Text(hint.text).foregroundStyle(hint.color)
                }
            }
            Toggle(isOn: bind(\.liveTranscript)) {
                Text("Live transcript")
                Text("Shows what’s being said beside your notes during the call, transcribed on your Mac.")
            }
            Toggle(isOn: bind(\.liveVoices)) {
                Text("Name voices during the call")
                Text("Names the people Oatcake knows by voice in the live transcript, and lets you click a line to say who said it. Who’s who starts from the names you give. Turned off, a call uses about 180 MB less memory and a little less CPU.")
            }
            .disabled(!config.liveTranscript)
            Picker(selection: bind(\.afterCall)) {
                Text("Wait for me to check who’s who").tag(AfterCall.review)
                Text("Save with a summary").tag(AfterCall.saveWithSummary)
                Text("Save the transcript only").tag(AfterCall.saveTranscript)
            } label: {
                Text("After a call")
                Text(afterCallHint(config.afterCall))
            }
        }

        Section {
            Toggle(isOn: bind(\.callNotice)) {
                Text("Offer to record when a call starts")
                Text("A notification with a Start recording button when a calling app or browser starts using your microphone.")
            }
            if model.config.callNotice { notificationsHint }
            Toggle(isOn: bind(\.autoStop)) {
                Text("Stop recording when the call ends")
                Text("Once the calling app has let go of your microphone and the call audio has been quiet for 15 seconds, Oatcake says the call seems to have ended. It stops recording 30 seconds later, unless you choose Keep recording or the call comes back.")
            }
            TextField(text: bind(\.recordingNotice), prompt: Text(Config.defaultRecordingNotice), axis: .vertical) {
                Text("Recording notice")
                Text("What Copy recording notice, on a call’s screen, puts on the clipboard for the call’s chat. Leave it empty for Oatcake’s own.")
            }
            .lineLimit(1...4)
        } header: {
            Text("Calls")
        } footer: {
            Text("Oatcake notices a call by which apps have the microphone open. It doesn’t listen until you record.").settingsHint()
        }

        Section {
            Toggle(isOn: bind(\.todosEnabled)) {
                Text("Collect to-dos")
                Text("Each summary comes with the to-dos agreed in the call. Turned off, none are collected and the To-dos page is hidden; saved ones stay in each meeting’s todo.md.")
            }
            // Like the other to-do settings, hidden while none are collected; it's kept for when they are.
            if config.todosEnabled { RemindersSettingsRows() }
        } header: {
            Text("To-dos")
        } footer: {
            if config.todosEnabled {
                Text("Reminders usually keeps its lists in your iCloud account, so to-dos added to it leave this Mac that way and show on your other devices.")
                    .settingsHint()
            }
        }
    }

    private func afterCallHint(_ choice: AfterCall) -> String {
        switch choice {
        case .review: "Each call waits under Who’s who until you’ve named its voices and saved it."
        case .saveWithSummary: "Each call is saved once it’s transcribed, and summarised. Voices Oatcake is sure it recognises keep their names; the rest are “Voice 1”, “Voice 2”… until you name them from the meeting."
        case .saveTranscript: "Each call is saved once it’s transcribed, with no summary or to-dos. Voices Oatcake is sure it recognises keep their names; the rest are “Voice 1”, “Voice 2”… until you name them from the meeting."
        }
    }
}

/// Settings › General › To-dos: the to-dos that are yours, added to a list in the Reminders app.
/// Turning it on is the only place Oatcake asks for access to Reminders.
struct RemindersSettingsRows: View {
    @Environment(AppModel.self) private var model
    /// Turning it on was just refused: said, with where to change that, though the switch stays off.
    @ViewState private var refused = false
    private var reminders: MacReminders { model.reminders }

    var body: some View {
        let config = model.config
        Group {
            Toggle(isOn: Binding(get: { config.todosToReminders }, set: { turn($0) })) {
                Text("Add my to-dos to Reminders")
                Text("The to-dos that are yours from each call saved from now on go to a list in the Reminders app, with their due date and the meeting’s name. Ticking one off in Reminders doesn’t tick it off here.")
            }
            if config.todosToReminders, reminders.access == .allowed, let lists = reminders.lists { listPicker(lists, chosen: config.remindersList) }
            if config.todosToReminders || refused { accessHint(on: config.todosToReminders) }
            if config.todosToReminders, config.myName.trimmed.isEmpty {
                Text("Add your name at the top of this pane: it’s how Oatcake knows which to-dos are yours.").settingsHint(.amber)
            }
        }
        .onAppear { reminders.refresh() }
        // Lists added, renamed or deleted in Reminders, and access changed in System Settings (looked
        // at again when you come back from there, as EventKit only says so once it has a store).
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in reminders.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reminders.refresh() }
    }

    /// The list they go to, by account. One that has gone from Reminders is said, rather than another
    /// chosen for you.
    @ViewBuilder private func listPicker(_ lists: [MacReminders.List], chosen: String?) -> some View {
        let missing = !lists.contains { $0.id == chosen }
        Picker(selection: Binding(get: { missing ? "" : chosen ?? "" },
                                  set: { id in if !id.isEmpty { model.saveConfig(with(model.config) { $0.remindersList = id }) } })) {
            if missing { Text("Choose a list").tag("") }
            ForEach(Array(Set(lists.map(\.account))).sorted { $0.lowercased() < $1.lowercased() }, id: \.self) { account in
                Section(account) {
                    ForEach(lists.filter { $0.account == account }) { Text($0.title).tag($0.id) }
                }
            }
        } label: {
            Text("List")
            if missing {
                Text(chosen == nil ? "Choose the list your to-dos go to." : "The list you chose isn’t in Reminders any more. Choose another: until then, your to-dos aren’t added.")
                    .foregroundStyle(Color.amber)
            }
        }
    }

    /// Why Oatcake can't add to Reminders, and where to change that.
    @ViewBuilder private func accessHint(on: Bool) -> some View {
        switch reminders.access {
        case .allowed: EmptyView()
        case .notAsked:
            // Only with the switch on (its permission was withdrawn with tccutil, say): otherwise
            // macOS is asking right now.
            if on {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Oatcake needs your permission to add to Reminders.").settingsHint(.amber)
                    Button("Allow access…") { Task { await reminders.requestAccess() } }.controlSize(.small)
                }
            }
        case .refused:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Oatcake isn’t allowed to add to Reminders\(on ? ", so your to-dos aren’t added" : ""). Give it full access in System Settings › Privacy & Security › Reminders.")
                    .settingsHint(.amber)
                Button("Open Privacy & Security") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") { NSWorkspace.shared.open(url) }
                }
                .controlSize(.small)
            }
        case .restricted:
            Text("This Mac doesn’t let apps use Reminders: that’s set by Screen Time, or by whoever manages this Mac.").settingsHint(.amber)
        }
    }

    /// On asks macOS first, the first time; refused, the switch stays off. The list is Reminders' own
    /// default until you choose another, and a list chosen before that has gone since is replaced.
    private func turn(_ on: Bool) {
        refused = false
        guard on else { return model.saveConfig(with(model.config) { $0.todosToReminders = false }) }
        Task {
            guard await reminders.requestAccess() else {
                refused = true
                return
            }
            let lists = reminders.lists ?? []
            model.saveConfig(with(model.config) { config in
                config.todosToReminders = true
                if !lists.contains(where: { $0.id == config.remindersList }) { config.remindersList = reminders.defaultList ?? lists.first?.id }
            })
        }
    }
}
