import EventKit
import OatcakeCore
import SwiftUI

extension SettingsView {
    /**
     * Settings › To-dos: whether they're collected, yours added to Reminders, and what counts as one.
     * Everything but Collect to-dos is hidden while none are collected; it's kept for when they are.
     */
    @ViewBuilder var todos: some View {
        let config = model.config
        Section {
            Toggle(isOn: bind(\.todosEnabled)) {
                Text("Collect to-dos")
                Text("Each summary comes with the to-dos agreed in the call. Turned off, none are collected and the To-dos page is hidden; saved ones stay in each meeting’s todo.md.")
            }
            if config.todosEnabled { RemindersSettingsRows() }
        } footer: {
            if config.todosEnabled {
                Text("Reminders usually keeps its lists in your iCloud account, so to-dos added to it leave this Mac that way and show on your other devices.")
                    .settingsHint()
            }
        }
        if config.todosEnabled {
            Section {
                InstructionsRow(title: "To-do instructions", setting: \.todoInstructions, standard: defaultTodoInstructions,
                                applies: "Used for to-dos collected from now on.")
                reasoningToggle(\.todos)
            } header: {
                Text("To-do instructions")
            } footer: {
                Text("What counts as a to-do. Each still comes with its owner, due date and time in the call.").settingsHint()
            }
        }
    }
}

/// Settings › To-dos › Add my to-dos to Reminders: the to-dos that are yours, added to a list in the
/// Reminders app. Turning it on is the only place Oatcake asks for access to Reminders.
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
                Text("Add your name in Settings › General: it’s how Oatcake knows which to-dos are yours.").settingsHint(.amber)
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
        guard on else {
            model.saveConfig(with(model.config) { $0.todosToReminders = false })
            return
        }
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
