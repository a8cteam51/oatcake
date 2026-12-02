// Keeps your microphone to what you said to the call. Two things get into it that weren't: whatever
// it heard while you were muted on the call, and other people talking near you. The first is known
// from the calling app itself, read during the call (the app's part, MuteReader) and kept in the
// recording as muted.json; the second from the microphone's own voices, told apart after the call.

import Foundation

// MARK: - While you were muted

/// What a calling app says about your microphone.
public enum MuteState: String, Codable, Sendable { case muted, unmuted }

/// A stretch of the recording during which the calling app said you were muted, in seconds on the
/// recording's own clock (paused time left out), as mic lines are timed.
public struct MutedSpan: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

/// muted.json, written by Oatcake during the call. No file: nothing is known about muting, and the
/// microphone is kept as it was heard.
public enum MuteLog {
    public static let file = "muted.json"

    private struct Contents: Codable { var spans: [MutedSpan] }

    public static func load(_ dir: URL) -> [MutedSpan] {
        tryJSON(Contents.self, dir.appendingPathComponent(file))?.spans ?? []
    }

    public static func save(_ spans: [MutedSpan], in dir: URL) throws {
        try writeAtomic(dir.appendingPathComponent(file), try encodeJSON(Contents(spans: spans)))
    }
}

/**
 * Turns looks at the calling app (every half second or so) into muted stretches. A stretch runs from
 * the first look that saw you muted to the last one that did, not to the look that saw you unmuted:
 * so a stretch ends a moment early rather than late, and what you say just after unmuting is kept.
 * A look that couldn't tell ends a stretch too.
 */
public struct MuteTracker: Sendable {
    public enum Change: Equatable, Sendable { case none, opened, extended, closed }
    public private(set) var spans: [MutedSpan]
    private var open = false

    public init(spans: [MutedSpan] = []) { self.spans = spans }

    public mutating func observe(_ state: MuteState?, at time: Double) -> Change {
        guard state == .muted else {
            defer { open = false }
            return open ? .closed : .none
        }
        if open, let last = spans.indices.last, time >= spans[last].start {
            spans[last].end = time
            return .extended
        }
        spans.append(MutedSpan(start: time, end: time))
        open = true
        return .opened
    }

    /// The recording paused: nothing is recorded until it resumes, and a stretch doesn't run across it.
    public mutating func stop() -> Change {
        defer { open = false }
        return open ? .closed : .none
    }
}

/// How much of a stretch from `start` to `end` falls within muted spans (0–1).
func mutedFraction(_ start: Double, _ end: Double, _ spans: [MutedSpan]) -> Double {
    guard end > start else { return spans.contains { $0.start <= start && start <= $0.end } ? 1 : 0 }
    let covered = spans.reduce(0.0) { $0 + max(0, min(end, $1.end) - max(start, $1.start)) }
    return min(1, covered / (end - start))
}

/// Whether a mic line was mostly said while you were muted.
public func saidWhileMuted(_ start: Double, _ end: Double, _ spans: [MutedSpan]) -> Bool {
    !spans.isEmpty && mutedFraction(start, end, spans) >= 0.5
}

/**
 * What a calling app's button or menu item says about your microphone, from its label. A button
 * offers what it would do: "Unmute audio" means you're muted. Only labels that can be about nothing
 * but your own microphone count, so a participant's "Mute" in Zoom's list, or "Mute video", says
 * nothing. A bare "Mute" or "Unmute" counts only with a keyboard shortcut after it ("Unmute (⌘+Shift+M)"
 * in Teams): that's the toolbar's button, not someone else's.
 */
public enum MuteLabels {
    private static let muted: Set<String> = [
        "unmute audio", "unmute my audio", "unmute mic", "unmute microphone", "unmute my microphone",
        "turn on microphone", "turn on mic", "turn on your microphone",
    ]
    private static let unmuted: Set<String> = [
        "mute audio", "mute my audio", "mute mic", "mute microphone", "mute my microphone",
        "turn off microphone", "turn off mic", "turn off your microphone",
    ]

    public static func state(_ label: String) -> MuteState? {
        var text = label.lowercased()
        // A shortcut in brackets after the words: "(⌘ + d)", "(ctrl+shift+m)".
        var shortcut = false
        if let open = text.lastIndex(of: "("), text.hasSuffix(")") {
            let inside = text[open...]
            shortcut = inside.contains { "⌘⌥⇧⌃".contains($0) } || inside.contains("ctrl") || inside.contains("cmd") || inside.contains("shift")
            text = String(text[..<open])
        }
        text = text.replacingOccurrences(of: #"[\s\u{00A0}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .…:"))
        if muted.contains(text) || (shortcut && text == "unmute") { return .muted }
        if unmuted.contains(text) || (shortcut && text == "mute") { return .unmuted }
        return nil
    }

    /// What several apps say together: unmuted if any of them says so (your microphone is open
    /// somewhere), muted if at least one does and none says otherwise, nil if none can tell.
    public static func combined(_ states: [MuteState?]) -> MuteState? {
        let known = states.compactMap { $0 }
        if known.contains(.unmuted) { return .unmuted }
        return known.isEmpty ? nil : .muted
    }
}

// MARK: - Other voices

/**
 * Your mic lines without the ones in someone else's voice: people talking near you, whom the
 * microphone hears and the call doesn't. The microphone's turns (`turns`, on the lines' clock) are
 * told apart by voice; yours is the one that says most of the lines that are left (after the
 * muted and echoed ones are gone), since it's your microphone. A line goes only when it's clearly
 * someone else's: most of its time in one other voice, with a fingerprint of its own that doesn't
 * sound like yours. Anything less certain stays.
 */
func myVoiceLines(_ lines: [Line], turns: [Turn], prints: [String: [Float]]) -> (kept: [Line], others: Int) {
    guard !turns.isEmpty, !lines.isEmpty else { return (lines, 0) }
    /// Each voice's time within a line.
    func voices(_ line: Line) -> [String: Double] {
        var heard: [String: Double] = [:]
        for turn in turns {
            let overlap = min(line.end, turn.end) - max(line.start, turn.start)
            if overlap > 0 { heard[turn.speaker, default: 0] += overlap }
        }
        return heard
    }
    let heard = lines.map(voices)
    let total = heard.reduce(into: [String: Double]()) { sum, line in line.forEach { sum[$0.key, default: 0] += $0.value } }
    guard let mine = total.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key, let myPrint = prints[mine] else { return (lines, 0) }
    var kept: [Line] = []
    for (line, voices) in zip(lines, heard) {
        let all = voices.values.reduce(0, +)
        if let main = voices.max(by: { $0.value < $1.value }), main.key != mine, main.value >= 0.6 * all,
           let theirs = prints[main.key], cosine(theirs, myPrint) < matchThreshold {
            continue
        }
        kept.append(line)
    }
    return (kept, lines.count - kept.count)
}
