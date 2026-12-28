/// How big the reading text is: summaries, answers, transcripts (the meeting's, the live one and Who's
/// who's), your notes, the Markdown editors, the meeting list, to-dos, times and section labels. View ›
/// Bigger Text and Smaller Text move it a step; everything else stays the size it is.
public enum TextScale {
    public static let key = "textScale"
    public static let steps: [Double] = [0.85, 1, 1.15, 1.3, 1.45, 1.6]

    public static func bigger(_ scale: Double) -> Double { steps.first { $0 > scale + 0.001 } ?? steps.last! }
    public static func smaller(_ scale: Double) -> Double { steps.last { $0 < scale - 0.001 } ?? steps.first! }
    /// A stored value that isn't one of the steps (edited by hand) is kept within them.
    public static func clamped(_ scale: Double) -> Double { min(steps.last!, max(steps.first!, scale)) }
}
