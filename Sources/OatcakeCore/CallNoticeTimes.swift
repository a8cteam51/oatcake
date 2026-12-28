import Foundation

/**
 * The moments the call's screen draws its notices at (LiveNotices' TimelineView): `now`, then when
 * what they say could change, one after another, then a date that never comes. The changes are six
 * seconds into starting (`startedAt`, while nothing has been recorded), each second of the countdown
 * to stopping by itself (`stoppingAt`), and a quiet track's half minute and then each time its "for 40
 * seconds" reads differently (`quietSince`).
 *
 * SwiftUI hands the first date of an explicit timeline to its view at once, whether or not it has
 * come, so without `now` first a notice was drawn as if its time were already up. And it never draws
 * the last one, so without another after it the last change never showed. (Both seen on macOS 27.3.)
 */
public func callNoticeTimes(from now: Date, startedAt: Date?, stoppingAt: Date?, quietSince: [Date]) -> UnfoldSequence<Date, Date?> {
    let startingNotice = startedAt?.addingTimeInterval(6)
    return sequence(state: nil) { last in
        guard let date = last else {
            last = now
            return now
        }
        guard date != .distantFuture else { return nil }
        var next = quietSince.map { since in
            let quiet = date.timeIntervalSince(since)
            return since.addingTimeInterval(quiet < 30 ? 30 : longDurationChange(after: quiet))
        }
        if let startingNotice { next.append(startingNotice) }
        // "Recording stops in 12 seconds" is rounded up: it changes on each whole second before the
        // stop, but not at the stop itself, which can come a moment late: "1 second" stays until then.
        if let left = stoppingAt?.timeIntervalSince(date), left > 1, let stoppingAt { next.append(stoppingAt.addingTimeInterval(1 - left.rounded(.up))) }
        // Only what's after `date`: a schedule that stood still would never end.
        let soonest = next.filter { $0 > date }.min() ?? .distantFuture
        last = soonest
        return soonest
    }
}
