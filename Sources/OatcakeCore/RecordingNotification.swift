// The identifiers of the notifications about one recording. Pressing one gives Oatcake only the
// notification's identifier back, so that's where it reads which recording it was about.

public enum RecordingNotification: String, Sendable {
    /// "Oatcake is recording", for a call recorded when its countdown ran out.
    case started = "recording-"
    /// "Recording paused", after the Mac slept.
    case pausedBySleep = "slept-"
    /// "Ready to check who's who", or that a call couldn't be saved by itself: it's waiting under Who's who.
    case readyToCheck = "review-"

    /// The identifier of this notification about a recording.
    public func id(_ recording: String) -> String { rawValue + recording }

    /// The recording this notification is about, from its identifier; nil when that's another notification's.
    public func recording(in id: String) -> String? {
        id.hasPrefix(rawValue) ? String(id.dropFirst(rawValue.count)) : nil
    }
}
