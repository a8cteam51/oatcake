// Which microphone records your side of a call: the choices Settings' picker and Record a call's
// offer, and what's said of the one that will record. (During a call, the recorder says which one
// it's using: LiveView's micStatus.)

import Foundation

/// The choice that follows the Mac's own input (a MicChoice of nil).
public let sameAsMac = ""

/// "Same as Mac" (what's said of it names the microphone that is), each microphone, and the saved
/// one if it's gone, marked "(not connected)" when asked.
public func micChoices(_ mic: MicChoice?, _ devices: [InputDevice], markMissing: Bool = true) -> [(value: String, label: String, missing: Bool)] {
    var out: [(String, String, Bool)] = [(sameAsMac, "Same as Mac", false)]
    out += devices.map { ($0.uid, $0.name, false) }
    if let mic, !devices.contains(where: { $0.uid == mic.uid }) { out.append((mic.uid, markMissing ? "\(mic.name) (not connected)" : mic.name, true)) }
    return out
}

/// How what's said of the microphone reads: as a plain note, a warning (the one chosen isn't
/// connected) or a failure (there's none to record from).
public enum MicTone: Equatable, Sendable {
    case plain, warning, failure
}

/// What will record, for the hint under Settings' picker and the help on Record a call's.
public struct MicHint: Equatable, Sendable {
    public var text: String
    public var tone: MicTone
}

public func micHint(_ mic: MicChoice?, _ devices: [InputDevice]) -> MicHint {
    guard let current = devices.first(where: \.isDefault) ?? devices.first else {
        return MicHint(text: "No microphone found. Connect one to record your side of the call.", tone: .failure)
    }
    if let mic, !devices.contains(where: { $0.uid == mic.uid }) {
        return MicHint(text: "\(mic.name) isn’t connected, so Oatcake will use \(current.name).", tone: .warning)
    }
    return MicHint(text: "Records from \(mic?.name ?? current.name).", tone: .plain)
}

/// The microphone that will record, before the call: its name, what to say of it, how, and whether that's a warning.
public struct UpcomingMic: Equatable, Sendable {
    public var name: String
    public var text: String
    public var tone: MicTone
    public var warn: Bool
}

/**
 * Before the call: the microphone that will record (the one chosen, or the Mac's own when "Same as
 * Mac" is chosen or the one chosen isn't connected), what to say of it (micHint), how, and whether
 * that's a warning: the one chosen isn't connected, or there's none. Nothing is said until the
 * microphones have been looked for.
 */
public func upcomingMic(_ mic: MicChoice?, _ devices: [InputDevice]?) -> UpcomingMic {
    guard let devices else { return UpcomingMic(name: mic?.name ?? "Same as Mac", text: "", tone: .plain, warn: false) }
    let hint = micHint(mic, devices)
    let using = devices.first { $0.uid == mic?.uid } ?? devices.first(where: \.isDefault) ?? devices.first
    return UpcomingMic(name: using?.name ?? mic?.name ?? "Same as Mac", text: hint.text, tone: hint.tone,
                       warn: using == nil || (mic != nil && using?.uid != mic?.uid))
}

public func chooseMic(_ value: String, _ devices: [InputDevice], current: MicChoice?) -> MicChoice? {
    if value == sameAsMac { return nil }
    return devices.first { $0.uid == value }.map { MicChoice(uid: $0.uid, name: $0.name) } ?? current
}
