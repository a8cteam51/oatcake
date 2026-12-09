import Foundation
@testable import OatcakeCore
import Testing

/// The time until the next call, beside Oatcake's icon in the menu bar.
@Suite struct NextCallTests {
    let now = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 10))!

    /// A call starting `minutes` from now (negative: started that long ago) and lasting `length` minutes.
    private func call(_ minutes: Double, for length: Double = 30, allDay: Bool = false) -> CalendarEvent {
        let start = now.addingTimeInterval(minutes * 60)
        return CalendarEvent(id: "\(minutes)", title: "Weekly sync", start: isoString(start), end: isoString(start.addingTimeInterval(length * 60)),
                             allDay: allDay, attendees: [])
    }

    private func label(_ events: [CalendarEvent]) -> (shown: String, spoken: String) {
        (nextCallLabel(events, now: now), nextCallLabel(events, now: now, spoken: true))
    }

    /// The time until the next one, rounded up to the minute: a call half a minute away is a minute away.
    @Test func timeUntilTheNextCall() {
        #expect(label([call(12)]) == ("12m", "in 12 minutes"))
        #expect(label([call(0.5)]) == ("1m", "in 1 minute"))
        #expect(label([call(65)]) == ("1h 5m", "in 1 hour 5 minutes"))
        #expect(label([call(120)]) == ("2h", "in 2 hours"))
        #expect(label([call(24 * 60 - 1)]) == ("23h 59m", "in 23 hours 59 minutes"))
    }

    /// Nothing coming up, or nothing in the next day: nothing beside the icon.
    @Test func nothingComingUp() {
        #expect(label([]) == ("", ""))
        #expect(label([call(24 * 60)]) == ("", ""))
        #expect(label([call(3 * 24 * 60)]) == ("", ""))
        // One that's over.
        #expect(label([call(-60)]) == ("", ""))
        #expect(label([call(-30, for: 30)]) == ("", ""))
    }

    /// A call under way: "now", unless the next is within a quarter of an hour, when that's the time shown.
    @Test func aCallUnderWay() {
        #expect(label([call(-10)]) == ("now", "now"))
        #expect(label([call(0)]) == ("now", "now"))
        #expect(label([call(-10), call(16)]) == ("now", "now"))
        #expect(label([call(-10), call(15)]) == ("15m", "in 15 minutes"))
        #expect(label([call(-10), call(3)]) == ("3m", "in 3 minutes"))
        // Two at once, and the next a day away.
        #expect(label([call(-20, for: 60), call(-5), call(24 * 60)]) == ("now", "now"))
    }

    /// The menu bar is given timed events only (Recording.swift leaves all-day ones out), soonest
    /// first. Given an all-day one, it counts like any other; given them out of order, the first
    /// still to start is taken as the next.
    @Test func whatItIsGiven() {
        #expect(label([call(-10 * 60, for: 24 * 60, allDay: true)]) == ("now", "now"))
        #expect(label([call(40), call(12)]) == ("40m", "in 40 minutes"))
    }
}
