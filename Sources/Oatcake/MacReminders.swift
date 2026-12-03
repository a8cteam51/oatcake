// The Reminders app's lists on this Mac, through EventKit, for Settings › General › Add my to-dos to
// Reminders, which is the only place access is asked for. Which to-dos go, and when, is decided in
// OatcakeCore (TodoReminders.swift); this only adds them. Nothing here opens EventKit's store until
// Oatcake has been given access, so having the setting on never puts macOS's question on screen.
import EventKit
import Foundation
import OatcakeCore

@MainActor @Observable
final class MacReminders {
    enum Access { case notAsked, allowed, refused, restricted }

    /// One of the Reminders app's lists, to choose from.
    struct List: Identifiable, Hashable {
        let id: String
        let title: String
        /// The account it's in ("iCloud", "On My Mac").
        let account: String
    }

    /// Whether Oatcake may add to Reminders, as last looked at. Looking doesn't ask.
    private(set) var access = MacReminders.currentAccess
    /// The lists, as last looked at: nil until they've been looked at, and none without access.
    private(set) var lists: [List]?
    @ObservationIgnored private var store: EKEventStore?

    static var currentAccess: Access {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .notDetermined: .notAsked
        case .fullAccess: .allowed
        case .restricted: .restricted
        // Denied. (Reminders has no write-only access, unlike calendars.)
        default: .refused
        }
    }

    /// Made only once access is given: before that it would hold nothing anyway.
    private func opened() -> EKEventStore? {
        guard Self.currentAccess == .allowed else {
            store = nil
            return nil
        }
        if let store { return store }
        let store = EKEventStore()
        self.store = store
        return store
    }

    /// Looks again at access and the lists: they change in System Settings and in Reminders, and
    /// Settings calls this when it's shown and when EventKit says something changed.
    func refresh() {
        access = Self.currentAccess
        guard let store = opened() else {
            lists = []
            return
        }
        lists = store.calendars(for: .reminder)
            .map { List(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "") }
            .sorted { ($0.account.lowercased(), $0.title.lowercased()) < ($1.account.lowercased(), $1.title.lowercased()) }
    }

    /// The list Reminders adds to unless told otherwise, to start with.
    var defaultList: String? { opened()?.defaultCalendarForNewReminders()?.calendarIdentifier }

    /// macOS asks the first time (its own dialog); afterwards this only says whether it's allowed.
    func requestAccess() async -> Bool {
        guard Self.currentAccess == .notAsked else {
            refresh()
            return access == .allowed
        }
        let asking = EKEventStore()
        // The answer comes on a queue of EventKit's own, so the closure mustn't belong to the main actor.
        let granted = await withCheckedContinuation { answered in
            asking.requestFullAccessToReminders { @Sendable granted, _ in answered.resume(returning: granted) }
        }
        // A store made before access was given may hold nothing: the next look makes a new one.
        store = nil
        refresh()
        return granted
    }

    /// Where the to-dos of a meeting just written go. Without access, a store that says so when
    /// it's used, rather than asking: that's only done from Settings.
    func adding() -> ReminderStore {
        switch Self.currentAccess {
        case .allowed: break
        case .restricted: return Refused(reason: "this Mac doesn’t let apps use Reminders")
        case .notAsked: return Refused(reason: "Oatcake hasn’t been allowed to add to Reminders. Choose Allow access… in Settings › General")
        case .refused:
            return Refused(reason: "Oatcake isn’t allowed to add to Reminders. Give it full access in System Settings › Privacy & Security › Reminders")
        }
        guard let store = opened() else { return Refused(reason: "Oatcake isn’t allowed to add to Reminders") }
        return EventKitReminders(store: store)
    }
}

/// A store that can't be added to, and says why.
private struct Refused: ReminderStore {
    let reason: String
    func add(_ reminders: [NewReminder], toList list: String) throws { throw OatcakeError(reason) }
}

/// Reminders' own store. Used on the main actor, where Jobs writes a meeting's to-dos.
private struct EventKitReminders: ReminderStore {
    let store: EKEventStore

    func add(_ reminders: [NewReminder], toList list: String) throws {
        guard let calendar = store.calendar(withIdentifier: list), calendar.allowedEntityTypes.contains(.reminder) else {
            throw OatcakeError("the list you chose isn’t in Reminders any more. Choose another in Settings › General")
        }
        guard calendar.allowsContentModifications else {
            throw OatcakeError("the list “\(calendar.title)” can’t be added to. Choose another in Settings › General")
        }
        // All or none: each is saved without committing, and the lot committed at the end, so a
        // failure part-way doesn't leave some of a meeting's to-dos in Reminders and not others.
        do {
            for item in reminders {
                let reminder = EKReminder(eventStore: store)
                reminder.calendar = calendar
                reminder.title = item.title
                reminder.notes = item.notes
                if var due = item.due {
                    // A day with no time of day: Reminders shows it as due that day, with no alert of its own.
                    due.calendar = gregorian
                    reminder.dueDateComponents = due
                }
                try store.save(reminder, commit: false)
            }
            try store.commit()
        } catch {
            store.reset()
            throw error
        }
    }
}
