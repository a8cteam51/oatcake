import Foundation

// What passes between Oatcake and the helper that draws its menu bar item (Oatcake run again with
// --menu-bar): what to show goes one way and what was chosen from the menu comes back, each as a
// line of JSON.

/// What the menu bar item shows.
public enum MenuBarContent: Codable, Equatable, Sendable {
    /// Just the app icon, without recording or calendar details.
    case idle
    /// `elapsed` is nil until audio arrives. `paused`: the recorder says it has paused. `asking`: Pause
    /// or Resume has been chosen and the recorder hasn't done it yet (nil is no).
    case recording(title: String, elapsed: Double?, paused: Bool, asking: Bool? = nil)
    /// Record unless I say no: the call `app` is on (under the calendar event called `event`, if
    /// there is one) is recorded at `endsAt` unless Don't Record is chosen. The helper counts the
    /// seconds down itself. The notification says the same, but a Focus, or a screen being shared,
    /// can hold that back; the menu bar item is drawn by Oatcake, so neither hides it.
    case countdown(endsAt: Date, app: String, event: String?)
    /// Timed events that haven't ended, soonest first.
    case upcoming([CalendarEvent])

    /// The call called `title`, as its recorder says it's doing (`status`). Only once audio has arrived
    /// is it being recorded: until then `elapsed` is nil, and the item says it's starting. nil for a
    /// recorder that has just stopped or failed: whether it had recorded anything isn't in its status,
    /// so the item stays as it was for the moment until Oatcake has followed that.
    public static func call(_ title: String, _ status: RecorderStatus, asking: Bool) -> MenuBarContent? {
        guard status.state == .starting || status.state == .recording else { return nil }
        return .recording(title: title, elapsed: status.state == .recording ? status.elapsed ?? 0 : nil, paused: status.paused == true, asking: asking ? true : nil)
    }

    /// How the item shows a call: its symbol, the words beside it, its help, what VoiceOver says, and
    /// its menu's first line.
    public struct CallShown: Equatable, Sendable {
        public var symbol: String
        public var title: String
        public var help: String
        public var spoken: String
        public var menu: String
    }

    /// As it shows the call called `name`.
    public static func shown(call name: String, elapsed: Double?, paused: Bool) -> CallShown {
        guard let elapsed else {
            // The symbol the call's own screen has for "Not recording yet", in the menu bar's own colour.
            return CallShown(symbol: "circle.dashed", title: " Starting…", help: "Oatcake is starting to record “\(name)”",
                             spoken: "Oatcake, starting to record", menu: "Starting to record “\(name)”")
        }
        if paused {
            // The word, not only a symbol: a recording left paused by mistake records nothing more.
            return CallShown(symbol: "pause.circle.fill", title: " Paused " + clock(elapsed), help: "Oatcake has paused recording “\(name)”",
                             spoken: "Oatcake, recording paused after \(longDuration(elapsed))", menu: "Paused “\(name)” · \(clock(elapsed))")
        }
        // What it shows is said too, in words a clock's digits wouldn't be read as.
        return CallShown(symbol: "record.circle.fill", title: " " + clock(elapsed), help: "Oatcake is recording “\(name)”",
                         spoken: "Oatcake, recording for \(longDuration(elapsed))", menu: "Recording “\(name)” · \(clock(elapsed))")
    }

    /// The whole seconds left in a countdown that ends at `endsAt`, as the menu bar item shows them:
    /// rounded up, so it starts at the countdown's full length and shows 1 through its last second.
    /// 0 once it's up, until Oatcake's next look at the microphone records the call (NoticedCall).
    public static func secondsLeft(until endsAt: Date, at now: Date) -> Int {
        // A day at most: an end that's no countdown's (a damaged line) mustn't overflow an Int.
        Int(min(max(0, endsAt.timeIntervalSince(now)), 86_400).rounded(.up))
    }
}

/// What was chosen from the item's menu.
public enum MenuBarAction: Codable, Equatable, Sendable {
    case stop
    case pause
    case resume
    /// Don't Record, during a countdown: as the countdown notification's button.
    case dontRecord
    case open
    case record
    case settings
    case openEvent(CalendarEvent)
    case quit
}

public enum MenuBarLink {
    /// The flag Oatcake's program is run with to be the helper.
    public static let flag = "--menu-bar"

    /// One line, with its newline: JSON never has a newline of its own outside a string, where it's escaped.
    public static func line<T: Encodable>(_ value: T) -> Data {
        ((try? JSONEncoder().encode(value)) ?? Data()) + Data("\n".utf8)
    }

    /// nil for a line that isn't one of these (a stray line of logging, say).
    public static func read<T: Decodable>(_ type: T.Type, _ line: String) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(line.utf8))
    }
}

/// Lines out of the bytes a pipe delivers, which arrive in pieces of any size. The menu bar's link
/// and ChildProcess both read their helpers' output with it.
public struct LineBuffer: Sendable {
    private var pending = Data()
    public init() {}

    /// The complete lines now in hand; the rest waits for more.
    public mutating func add(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
            pending.removeSubrange(pending.startIndex...newline)
        }
        return lines
    }

    /// The pipe has closed: a last line without its newline, if there is one.
    public mutating func finish() -> String? {
        defer { pending = Data() }
        return pending.isEmpty ? nil : String(decoding: pending, as: UTF8.self)
    }
}
