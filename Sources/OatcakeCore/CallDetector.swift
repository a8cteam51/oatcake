// Notices a call without listening to it: Core Audio says which processes have a microphone open,
// and a calling app or a browser among them means you're probably on a call. Oatcake uses that to
// offer to record, or to record unless you say no, and to know when a call it's recording has ended.

import CoreAudio
import Foundation

public enum CallDetector {
    /// Calling apps and browsers, by the start of their bundle IDs (their helper processes included).
    private static let callingApps: [(prefix: String, name: String)] = [
        ("us.zoom.xos", "Zoom"), ("com.microsoft.teams", "Microsoft Teams"), ("com.tinyspeck.slackmacgap", "Slack"),
        ("com.apple.avconferenced", "FaceTime"), ("com.apple.facetime", "FaceTime"), ("com.hnc.discord", "Discord"),
        ("net.whatsapp.whatsapp", "WhatsApp"), ("com.cisco.webexmeetingsapp", "Webex"), ("cisco-systems.spark", "Webex"),
        ("com.skype.skype", "Skype"), ("org.whispersystems.signal-desktop", "Signal"), ("ru.keepcoder.telegram", "Telegram"),
        ("app.tuple.app", "Tuple"),
        ("com.google.chrome", "Google Chrome"), ("org.chromium.chromium", "Chromium"), ("com.apple.webkit", "Safari"),
        ("com.apple.safari", "Safari"), ("org.mozilla.firefox", "Firefox"), ("company.thebrowser.browser", "Arc"),
        ("company.thebrowser.dia", "Dia"), ("com.microsoft.edgemac", "Microsoft Edge"), ("com.brave.browser", "Brave"),
        ("com.vivaldi.vivaldi", "Vivaldi"), ("com.operasoftware.opera", "Opera"),
    ]

    /// The calling app a bundle ID belongs to, if it is one.
    static func callingApp(_ bundleID: String) -> String? {
        let id = bundleID.lowercased()
        return callingApps.first { app in
            guard id.hasPrefix(app.prefix) else { return false }
            // The app itself, one of its helpers ("….helper"), or a later edition of it ("com.microsoft.teams2").
            let rest = id.dropFirst(app.prefix.count).drop(while: \.isNumber)
            return rest.isEmpty || rest.hasPrefix(".")
        }?.name
    }

    /// The calling apps with a microphone open right now, e.g. ["Google Chrome"]. Empty when there are none.
    public static func appsOnCall() -> [String] {
        // For trying this without a call: OATCAKE_CALL_APPS names a file listing the apps to report, one per line.
        if let file = ProcessInfo.processInfo.environment["OATCAKE_CALL_APPS"] {
            return readText(URL(fileURLWithPath: file)).components(separatedBy: "\n").map(\.trimmed).filter { !$0.isEmpty }
        }
        var names: [String] = []
        for process in processes() where (number(process, kAudioProcessPropertyIsRunningInput) ?? 0) != 0 {
            if let name = callingApp(bundleID(process)), !names.contains(name) { names.append(name) }
        }
        return names
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func processes() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func bundleID(_ object: AudioObjectID) -> String {
        var address = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else { return "" }
        return value.takeRetainedValue() as String
    }
}

/**
 * The call the calling apps are on, as Oatcake looks at them every couple of seconds. Once one has
 * had the microphone for a few seconds while nothing is being recorded, the call is answered as
 * Settings › General says (offered, or counted down to: Config.answer), and only once: a call
 * that's being recorded counts as answered, so a recording stopped part-way through a call isn't
 * offered or started again, and nor is one you've said Don't record to. A calling app that lets go
 * for a moment (a change of microphone, a page reloaded) is still on the same call; one that takes
 * the microphone after a quarter of a minute without any is on a new one.
 *
 * Counted down to, the call is recorded `countdown` seconds after the notification that says so,
 * at the first look from then that still finds a calling app on the microphone and nothing being
 * recorded: never sooner. The calling app letting go, or a recording started some other way,
 * calls it off.
 */
public struct NoticedCall: Sendable {
    public enum Step: Equatable, Sendable {
        /// The call is to be answered now.
        case answer
        /// The countdown has run out: the call is to be recorded now.
        case start
        /// The countdown has been called off by itself: its notification is to go.
        case cancel
    }

    /// How long a calling app has had the microphone before its call is answered: one that only
    /// takes it for a moment isn't on a call.
    public static let settle: TimeInterval = 4
    /// How long without a calling app on the microphone before the next call is a new one.
    public static let gap: TimeInterval = 15
    /// Record unless I say no: how long the notification gives you to say Don't record.
    public static let countdown: TimeInterval = 10
    /// How long after a call could first be answered its calendar event waits for a calendar that's
    /// being fetched. Shorter than the countdown, so a call is recorded no later for it.
    public static let calendarWait: TimeInterval = 4
    /// Since when a calling app has had the microphone, without letting go.
    private var since: Date?
    /// When a calling app last had the microphone.
    private var lastOnMic: Date?
    /// The call has been offered, counted down to or recorded, or is being recorded.
    private var answered = false
    /// When the call counted down to is to be recorded, while it is.
    private var startsAt: Date?

    public init() {}

    /// A countdown to recording the call is under way.
    public var countingDown: Bool { startsAt != nil }

    /// The notification saying the call will be recorded is up: the countdown starts now.
    public mutating func countDown(at now: Date) { startsAt = now.addingTimeInterval(Self.countdown) }

    /// Don't record, or a change to When a call starts: the countdown stops, and the call stays answered.
    public mutating func callOff() { startsAt = nil }

    /// Whether the call's event is still to be waited for. `due`: a calendar's saved events are too old
    /// to go by until its fetch comes in or fails (CalendarFeedCaches.isAwaitingFetch). Once the wait
    /// is over, what's saved is used.
    public func waits(forCalendar due: Bool, at now: Date) -> Bool {
        due && since.map { now.timeIntervalSince($0) < Self.settle + Self.calendarWait } ?? false
    }

    /// The call isn't answered after all, for now: the next look says to again.
    public mutating func answerLater() { answered = false }

    /// No calling app has had the microphone for a quarter of a minute, or none has since Oatcake
    /// opened: the call that was answered is over (the next one would be a new call), and an offer to
    /// record it has nothing left to record.
    public func isOver(at now: Date) -> Bool { lastOnMic.map { now.timeIntervalSince($0) >= Self.gap } ?? true }

    /// The latest look. `recording`: a call is being recorded now. A quarter of a minute without a
    /// look counts as a quarter of a minute without a calling app: Oatcake doesn't look while
    /// there's nothing it would do about a call.
    public mutating func look(onMic: Bool, recording: Bool, at now: Date) -> Step? {
        guard onMic else {
            since = nil
            // Nobody said no and nothing started: if a calling app takes the microphone again (a
            // call's page that takes it again as you join, say), the call is answered again.
            if startsAt != nil { answered = false }
            return stopCountdown()
        }
        let newCall = lastOnMic.map { now.timeIntervalSince($0) >= Self.gap } ?? false
        if newCall {
            since = nil
            answered = false
        }
        lastOnMic = now
        let since = self.since ?? now
        self.since = since
        if recording {
            answered = true
            return stopCountdown()
        }
        // A countdown from before a quarter of a minute without a look was for another call.
        if newCall, let step = stopCountdown() { return step }
        if let startsAt {
            guard now >= startsAt else { return nil }
            self.startsAt = nil
            return .start
        }
        guard !answered, now.timeIntervalSince(since) >= Self.settle else { return nil }
        answered = true
        return .answer
    }

    private mutating func stopCountdown() -> Step? {
        guard startsAt != nil else { return nil }
        startsAt = nil
        return .cancel
    }
}

extension Config {
    /**
     * How a call Oatcake has noticed by itself is answered (NoticedCall): as Settings › General says,
     * except that a call isn't counted down to and recorded during a calendar event you've ignored,
     * by itself or by its title (Settings › Calendars), or one that has been recorded already, which
     * may be the call you've just stopped, joined again. Those are offered instead. The event is the
     * one happening now as eventHappening picks it from all of `events`, ignored ones included, so a
     * call during an ignored event inside a longer one is taken for the ignored event, as it would
     * be if it weren't ignored.
     */
    public func answer(toCallAt now: Date, events: [CalendarEvent], recorded: Set<String>) -> CallStart {
        guard callStart == .record, let event = eventHappening(events, at: now) else { return callStart }
        let ignored = ignoredEvent(event.title, ignoredEvents) || isIgnored(event, ignoredCalendarEvents)
        return ignored || recorded.contains(event.id) ? .offer : .record
    }

    /**
     * The same while the call's event may be `waiting` for a calendar (NoticedCall.waits): nil to look
     * again before answering. An offer can wait. A call to be recorded can't, or its start would be
     * lost: it's counted down to at once, and its event looked up before the countdown is over. But
     * one the saved calendar says only to offer waits too: the fetch may say it can be recorded.
     */
    public func answer(toCallAt now: Date, events: [CalendarEvent], recorded: Set<String>, waiting: Bool) -> CallStart? {
        let answer = answer(toCallAt: now, events: events, recorded: recorded)
        return waiting && answer == .offer ? nil : answer
    }
}
