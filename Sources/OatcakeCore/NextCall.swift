// The time until the next call, as the menu bar item shows it beside Oatcake's icon.

import Foundation

/// "12m", "1h 5m" or "now" for the menu bar: the time until the next call starts. A call that's
/// under way shows "now" unless the next one is within a quarter of an hour. "" when nothing is
/// coming up in the next day. `spoken`: "in 12 minutes", "in 1 hour 5 minutes", for VoiceOver.
/// `events` are soonest first, and only timed ones (MenuBarContent.upcoming).
public func nextCallLabel(_ events: [CalendarEvent], now: Date, spoken: Bool = false) -> String {
    let next = events.first { $0.startDate > now }
    let minutesAway = next.map { Int(($0.startDate.timeIntervalSince(now) / 60).rounded(.up)) }
    if events.contains(where: { $0.startDate <= now && $0.endDate > now }), (minutesAway ?? .max) > 15 { return "now" }
    guard let minutesAway, minutesAway < 24 * 60 else { return "" }
    if spoken { return "in " + longDuration(Double(minutesAway) * 60) }
    return shortDuration(Double(minutesAway) * 60)
}
