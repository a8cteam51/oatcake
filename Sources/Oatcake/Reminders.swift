import Foundation
import OatcakeCore
import UserNotifications

/// Call reminders through Notification Center, with one button.
enum Reminders {
    static let category = "call-reminder"
    static let startAction = "start"

    static let callCategory = "call-noticed"
    static let recordAction = "record"

    static let stopCategory = "call-ending"
    static let keepAction = "keep"

    static let countdownCategory = "call-countdown"
    static let dontRecordAction = "dont-record"

    static let recordingCategory = "call-recording"
    static let stopAction = "stop"

    static let sleptCategory = "call-paused-by-sleep"
    static let resumeAction = "resume"

    /// When Oatcake last posted a notification with a sound. The sound comes out of the Mac like any
    /// other, so a recording in progress hears it as call audio (see RecordingController.callAudioQuiet).
    @MainActor private(set) static var lastSound = Date.distantPast

    static func register() {
        let center = UNUserNotificationCenter.current()
        let start = UNNotificationAction(identifier: startAction, title: "Join and start recording", options: [.foreground])
        let record = UNNotificationAction(identifier: recordAction, title: "Start recording", options: [.foreground])
        // Not in the foreground: keeping a recording going, stopping it, or saying no to one, shouldn't take you away from the call.
        let keep = UNNotificationAction(identifier: keepAction, title: "Keep recording", options: [])
        let stop = UNNotificationAction(identifier: stopAction, title: "Stop", options: [])
        let dontRecord = UNNotificationAction(identifier: dontRecordAction, title: "Don’t record", options: [])
        let resume = UNNotificationAction(identifier: resumeAction, title: "Resume", options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: category, actions: [start], intentIdentifiers: []),
                                          UNNotificationCategory(identifier: callCategory, actions: [record], intentIdentifiers: []),
                                          UNNotificationCategory(identifier: stopCategory, actions: [keep], intentIdentifiers: []),
                                          UNNotificationCategory(identifier: countdownCategory, actions: [dontRecord], intentIdentifiers: []),
                                          UNNotificationCategory(identifier: recordingCategory, actions: [stop], intentIdentifiers: []),
                                          UNNotificationCategory(identifier: sleptCategory, actions: [resume], intentIdentifiers: [])])
    }

    /// Something about the recording you'd want to know while looking at the call, not at Oatcake.
    /// One with the same `id` replaces the one before it.
    @MainActor static func say(_ title: String, _ body: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        post(content, id: id)
    }

    /// The call seems to be over: recording stops in half a minute unless Keep recording is chosen.
    @MainActor static func warnOfStop() {
        let content = UNMutableNotificationContent()
        content.title = "The call seems to have ended"
        content.body = "Recording stops in 30 seconds."
        content.categoryIdentifier = stopCategory
        content.sound = .default
        post(content, id: stopCategory)
    }

    static func withdrawStopWarning() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [stopCategory])
        center.removePendingNotificationRequests(withIdentifiers: [stopCategory])
    }

    /// Whether a notification from Oatcake would be seen now: it's allowed, as banners or alerts. Not
    /// asked for here: a countdown nobody can see is one nobody can say no to. The menu bar item counts
    /// down too, but isn't always on screen either (the menu bar hides over a full-screen app, and an
    /// item that doesn't fit in it isn't shown), so a countdown still needs the notification.
    static func canBeSeen() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized && settings.alertStyle != .none
    }

    /// Whether Oatcake may show notifications, asking the first time.
    private static func allowed() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
    }

    @MainActor private static func post(_ content: sending UNMutableNotificationContent, id: String) {
        if content.sound != nil { lastSound = Date() }
        Task {
            guard await allowed() else { return }
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    /// A calling app has started using the microphone and nothing is being recorded.
    @MainActor static func offerRecording(app: String, event: CalendarEvent?) {
        let content = UNMutableNotificationContent()
        content.title = "On a call?"
        content.body = "\(app) is using your microphone\(event.map { " (\($0.title))" } ?? ""). Oatcake isn’t recording."
        content.categoryIdentifier = callCategory
        content.sound = .default
        post(content, id: callCategory)
    }

    /// The call has ended, or a recording has started: "On a call?" has nothing left to offer.
    static func withdrawCallOffer() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [callCategory])
        center.removePendingNotificationRequests(withIdentifiers: [callCategory])
    }

    /// Record unless I say no (Settings › General › When a call starts): a calling app has started
    /// using the microphone, and the call is recorded when the countdown runs out (NoticedCall)
    /// unless Don't record is pressed.
    @MainActor static func countdown(app: String, event: String?) {
        let content = UNMutableNotificationContent()
        content.title = "Oatcake will start recording in \(Int(NoticedCall.countdown)) seconds"
        content.body = "\(app) is using your microphone\(event.map { " (\($0))" } ?? ""). Press Don’t record if this isn’t a call to record."
        content.categoryIdentifier = countdownCategory
        content.sound = .default
        post(content, id: countdownCategory)
    }

    /// The countdown has run out or been called off: what it said is no longer coming.
    static func withdrawCountdown() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [countdownCategory])
        center.removePendingNotificationRequests(withIdentifiers: [countdownCategory])
    }

    /// The countdown ran out and Oatcake has started recording. Nobody clicked to record this call,
    /// so it's said, with Stop, and with the reminder to tell the people on it.
    @MainActor static func recordingStarted(app: String, event: String?, recording id: String) {
        let content = UNMutableNotificationContent()
        content.title = "Oatcake is recording"
        content.body = "\(app) is using your microphone\(event.map { " (\($0))" } ?? ""), so Oatcake started recording. Let everyone know you’re recording."
        content.categoryIdentifier = recordingCategory
        content.sound = .default
        post(content, id: startedPrefix + id)
    }

    /// The recording has ended: its "Oatcake is recording" notification, and its Stop, have nothing left to do.
    static func withdrawRecordingStarted(_ id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [startedPrefix + id])
    }

    /// The recording an "Oatcake is recording" notification is about, from the notification's identifier.
    static func recording(started notification: String) -> String? {
        notification.hasPrefix(startedPrefix) ? String(notification.dropFirst(startedPrefix.count)) : nil
    }

    private static let startedPrefix = "recording-"

    /// The Mac slept during a recording, which paused it, and it's still paused now the Mac is awake
    /// (the recorder says so in its status). Said, with Resume, because nothing else speaks up: someone
    /// who opens the lid and carries on talking is recording nothing until they notice.
    @MainActor static func pausedBySleep(_ title: String, recording id: String) {
        let content = UNMutableNotificationContent()
        content.title = "Recording paused"
        content.body = "Your Mac went to sleep, so Oatcake paused “\(title)”. Nothing is recorded until you resume."
        content.categoryIdentifier = sleptCategory
        content.sound = .default
        post(content, id: sleptPrefix + id)
    }

    /// The recording has carried on, or ended: there's nothing left to resume.
    static func withdrawPausedBySleep(_ id: String) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [sleptPrefix + id])
        center.removePendingNotificationRequests(withIdentifiers: [sleptPrefix + id])
    }

    /// At quit: withdrawing is only asked of macOS, and an app that has gone by the time it's done may
    /// never have asked. What's still showing is asked for after it, so an answer means it was heard.
    /// A second at most, so nothing macOS is slow at holds up quitting.
    static func waitUntilWithdrawn() {
        let answered = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().getDeliveredNotifications { _ in answered.signal() }
        _ = answered.wait(timeout: .now() + 1)
    }

    /// The recording a "Recording paused" notification is about, from the notification's identifier.
    static func recording(pausedBySleep notification: String) -> String? {
        notification.hasPrefix(sleptPrefix) ? String(notification.dropFirst(sleptPrefix.count)) : nil
    }

    private static let sleptPrefix = "slept-"

    /// A recording stopped by itself because its call ended.
    @MainActor static func stopped(_ title: String) {
        let content = UNMutableNotificationContent()
        content.title = "Recording stopped"
        content.body = "The call ended, so Oatcake stopped recording “\(title)” and is transcribing it."
        post(content, id: "call-ended")
    }

    /// A call has been processed and waits in Who's who. No sound: it can wait until you're back.
    @MainActor static func readyToCheck(_ title: String, id: String) {
        waiting("Ready to check who’s who", "“\(title)” is waiting under Who’s who.", id: id)
    }

    /// A call that was to be saved by itself couldn't be. Why is in the note at the bottom of the window,
    /// which stays until it's clicked: an error can name files, which a notification needn't show.
    @MainActor static func couldntSave(_ title: String, id: String) {
        waiting("Oatcake couldn’t save a call", "“\(title)” couldn’t be saved by itself. It’s waiting under Who’s who.", id: id)
    }

    /// A call that was to be saved by itself had no speech in it, so it waits to be looked at.
    @MainActor static func noSpeechFound(_ title: String, id: String) {
        waiting("No speech was found in a call", "“\(title)” wasn’t saved by itself. It’s waiting under Who’s who.", id: id)
    }

    @MainActor private static func waiting(_ heading: String, _ body: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = heading
        content.body = body
        post(content, id: readyPrefix + id)
    }

    /// The recording has been saved or discarded: its notification has nothing left to say.
    static func withdrawReadyToCheck(_ id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [readyPrefix + id])
    }

    /// The recording a notification that one is waiting under Who's who is about, from the notification's identifier.
    static func recording(readyToCheck notification: String) -> String? {
        notification.hasPrefix(readyPrefix) ? String(notification.dropFirst(readyPrefix.count)) : nil
    }

    private static let readyPrefix = "review-"

    @MainActor static func show(_ event: CalendarEvent) {
        lastSound = Date()
        Task {
            guard await allowed() else { return }
            let minutes = Int((event.startDate.timeIntervalSinceNow / 60).rounded())
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = [minutes > 0 ? "In \(longDuration(Double(minutes) * 60))" : "Starting now", "\(timeOfDay(event.startDate))–\(timeOfDay(event.endDate))",
                            event.callLink.flatMap(callApp)].compactMap { $0 }.joined(separator: " · ")
            content.categoryIdentifier = category
            // The request ID identifies the occurrence; Notification Center doesn’t need the invite.
            content.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: event.id, content: content, trigger: nil))
        }
    }

}
