// A feed's events as the occurrences in a window of time: recurring events expanded (RRULE, EXDATE,
// RDATE, and moved or cancelled occurrences), in each event's own time zone.

import CryptoKit
import Foundation

struct ICalEvent {
    let component: ICalComponent
    let uid: String
    let start: ICalTime
    let duration: TimeInterval
    /// An all-day event's length in days: each occurrence ends at midnight, also across a clock
    /// change, where a length in seconds would make the day after it 23 or 25 hours long.
    let days: Int?

    init?(_ component: ICalComponent, aliases: [String: TimeZone]) {
        guard let dtstart = component.first("DTSTART"),
              let start = parseICalTime(dtstart.value, tzid: dtstart.params["TZID"], valueType: dtstart.params["VALUE"], aliases: aliases) else { return nil }
        self.component = component
        uid = eventUID(component)
        self.start = start
        // An end before the start is read as one that can't be read: the event would otherwise be
        // over before it began, gone from Upcoming early and never the call happening now.
        if let dtend = component.first("DTEND"),
           let end = parseICalTime(dtend.value, tzid: dtend.params["TZID"], valueType: dtend.params["VALUE"], aliases: aliases), end.date >= start.date {
            duration = end.date.timeIntervalSince(start.date)
        } else if let d = component.first("DURATION").flatMap({ parseDuration($0.value) }), d >= 0 {
            duration = d
        } else {
            // No end, as RFC 5545 says: a time lasts no time, a date its one day.
            duration = start.isDate ? 86_400 : 0
        }
        days = start.isDate ? Int((duration / 86_400).rounded()) : nil
    }

    var summary: String { component.first("SUMMARY").map { unescapeText($0.value) } ?? "" }

    /// When an occurrence that starts at `start` ends.
    func end(from start: Date) -> Date {
        guard let days, let end = gregorian.date(byAdding: .day, value: days, to: start) else { return start.addingTimeInterval(duration) }
        return end
    }
}

/**
 * An event's UID, or for one without (which RFC 5545 doesn't allow, but a feed can do anything) one
 * made from its start and title: the same at every fetch, so it keeps its ID (and what's kept by it,
 * such as prep notes and ignoring it), and two such events don't take each other's place.
 */
func eventUID(_ component: ICalComponent) -> String {
    if let uid = component.first("UID")?.value, !uid.isEmpty { return uid }
    let made = [component.first("DTSTART")?.value, component.first("SUMMARY")?.value].map { $0 ?? "" }.joined(separator: "\n")
    return "no-uid-" + SHA256.hash(data: Data(made.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
}

/// Expands an iCalendar feed into the occurrences that overlap [from, to).
public func parseCalendar(_ text: String, from: Date, to: Date) -> [CalendarEvent] {
    parseCalendar(parseICal(text), from: from, to: to)
}

/// `fromFirstDate` walks every rule from its first date, as daily and longer ones were before they
/// started near the window: the tests compare the two. Past `limit` events the rest of the feed is
/// left unread and one event more than the limit comes back: which ones doesn't matter, since a feed
/// that goes over is refused (fetchCalendar).
func parseCalendar(_ calendar: ICalComponent, from: Date, to: Date, fromFirstDate: Bool = false, limit: Int = .max) -> [CalendarEvent] {
    // VTIMEZONE blocks name zones; Outlook's own names ("GMT Standard Time") are matched through
    // the IANA location some feeds include alongside.
    var aliases: [String: TimeZone] = [:]
    for zone in calendar.components("VTIMEZONE") {
        guard let tzid = zone.first("TZID")?.value else { continue }
        if let location = zone.first("X-LIC-LOCATION")?.value, let tz = TimeZone(identifier: location) {
            aliases[tzid] = tz
        } else if TimeZone(identifier: tzid) == nil, let tz = zoneFromRules(zone) {
            aliases[tzid] = tz
        }
    }
    // A Google calendar named after its owner's address: used to drop events they declined.
    let owner = (calendar.first("X-WR-CALNAME")?.value ?? "").lowercased()

    var masters: [String: ICalEvent] = [:]
    // Moved, edited or cancelled occurrences of a recurring event come as separate entries with the
    // same UID, keyed here by the instant they replace (matching by instant works whatever time zone
    // either entry is written in).
    var replaced: [String: [Date: ICalComponent]] = [:]
    // A change made to one occurrence and every one after it (RANGE=THISANDFUTURE), by the instant it starts from.
    var onwards: [String: [(from: Date, component: ICalComponent)]] = [:]
    for component in calendar.components("VEVENT") {
        let uid = eventUID(component)
        if let rid = component.first("RECURRENCE-ID") {
            // One whose occurrence can't be read is left out: taken for the series, it would replace it.
            guard let instant = parseICalTime(rid.value, tzid: rid.params["TZID"], valueType: rid.params["VALUE"], aliases: aliases) else { continue }
            replaced[uid, default: [:]][instant.date] = component
            if (rid.params["RANGE"] ?? "").uppercased() == "THISANDFUTURE" { onwards[uid, default: []].append((instant.date, component)) }
        } else if let event = ICalEvent(component, aliases: aliases) {
            masters[uid] = event
        }
    }

    var events: [CalendarEvent] = []
    func add(_ event: ICalEvent, start: Date, end: Date, isDate: Bool, seriesId: String?) {
        guard events.count <= limit, end > from, start < to else { return }
        let c = event.component
        if (c.first("STATUS")?.value ?? "").uppercased() == "CANCELLED" { return }
        let attendees = c.all("ATTENDEE").map { p -> (email: String, name: String?, declined: Bool, resource: Bool) in
            let email = p.value.replacingOccurrences(of: "^mailto:", with: "", options: [.regularExpression, .caseInsensitive]).lowercased()
            let name = p.params["CN"].flatMap { $0.isEmpty ? nil : $0 }
            return (email, name, (p.params["PARTSTAT"] ?? "").uppercased() == "DECLINED", ["RESOURCE", "ROOM"].contains((p.params["CUTYPE"] ?? "").uppercased()))
        }
        if !owner.isEmpty, attendees.contains(where: { $0.email == owner && $0.declined }) { return }
        // Google's own conference field first, then wherever else a link was pasted.
        let links = [c.first("X-GOOGLE-CONFERENCE")?.value, c.first("LOCATION")?.value, c.first("DESCRIPTION")?.value]
            .compactMap { $0.map(unescapeText) }.joined(separator: " ")
        let title = event.summary
        let stampedStart = isoString(start)
        events.append(CalendarEvent(
            id: occurrenceID(uid: event.uid, start: stampedStart), seriesId: seriesId, title: title.isEmpty ? CalendarEvent.untitled : title,
            start: stampedStart, end: isoString(end), allDay: isDate,
            attendees: attendees.map {
                CalendarEvent.Attendee(name: $0.name == $0.email ? nil : $0.name, email: $0.email, declined: $0.declined ? true : nil, resource: $0.resource ? true : nil)
            },
            meetUrl: findCallLink(links)))
    }

    for (uid, event) in masters {
        // Each rule is walked before its occurrences are added, so the walking stops here.
        if events.count > limit { break }
        // The latest change made from an occurrence onwards comes first.
        let fromThisOn = (onwards[uid] ?? []).sorted { $0.from > $1.from }
        func emit(_ instant: Date, seriesId: String? = uid) {
            if let change = replaced[uid]?[instant], let changed = ICalEvent(change, aliases: aliases) {
                add(changed, start: changed.start.date, end: changed.end(from: changed.start.date), isDate: changed.start.isDate, seriesId: seriesId)
            } else if let onward = fromThisOn.first(where: { $0.from < instant }), let changed = ICalEvent(onward.component, aliases: aliases) {
                // Moved by as much as the occurrence it was made on, and as it is now in every other way.
                let start = instant.addingTimeInterval(changed.start.date.timeIntervalSince(onward.from))
                add(changed, start: start, end: changed.end(from: start), isDate: changed.start.isDate, seriesId: seriesId)
            } else {
                add(event, start: instant, end: event.end(from: instant), isDate: event.start.isDate, seriesId: seriesId)
            }
        }
        let rdates = extraDates(event.component, "RDATE", aliases: aliases)
        let rule = event.component.first("RRULE").flatMap { RecurrenceRule($0.value, aliases: aliases) }
        if rule == nil, rdates.isEmpty {
            // An event that doesn't recur can still come with a changed copy of itself.
            emit(event.start.date, seriesId: nil)
            continue
        }
        var excluded = Set(extraDates(event.component, "EXDATE", aliases: aliases))
        // An EXDATE given as a day, on an event that has a time, takes out that day's occurrence: the
        // day in the event's own zone, not whichever moment midnight is on this Mac. So does one given
        // as midnight on the day, which is how some calendars write a day taken out.
        var excludedDays = Set<String>()
        if !event.start.isDate {
            let values = event.component.all("EXDATE").flatMap { $0.value.split(separator: ",") }.map { $0.trimmingCharacters(in: .whitespaces) }
            let days = values.filter { $0.count == 8 && $0.allSatisfy(\.isNumber) }
            excluded.subtract(days.compactMap { parseICalTime($0, tzid: nil, valueType: "DATE", aliases: aliases)?.date })
            let midnights = values.filter { $0.count == 15 && $0.hasSuffix("T000000") && $0.prefix(8).allSatisfy(\.isNumber) }.map { String($0.prefix(8)) }
            excludedDays = Set(days + midnights)
        }
        var eventCalendar = Calendar(identifier: .gregorian)
        eventCalendar.timeZone = event.start.zone
        let day = { (instant: Date) -> String in
            let c = eventCalendar.dateComponents([.year, .month, .day], from: instant)
            return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        let kept = { (instant: Date) in !excluded.contains(instant) && (excludedDays.isEmpty || !excludedDays.contains(day(instant))) }
        guard let rule else {
            // RDATE without RRULE: DTSTART plus the listed dates.
            for instant in Set([event.start.date] + rdates).sorted() where kept(instant) { emit(instant) }
            continue
        }
        // From early enough that one still going at the window's start is included, and so is one that
        // a change made from an occurrence onwards moved into the window. Not from further back than
        // an hourly or finer rule can be walked and still reach the window (occurrences' cap, counted
        // from where the walk starts): a change that moves them further than that is left out.
        var earliest = from.addingTimeInterval(-max(0, event.duration))
        let furthest = rule.step.map { from.addingTimeInterval(-$0 * Double(rule.interval) * 10_000) } ?? .distantPast
        for onward in fromThisOn {
            guard let changed = ICalEvent(onward.component, aliases: aliases) else { continue }
            earliest = max(furthest, min(earliest, from.addingTimeInterval(-changed.start.date.timeIntervalSince(onward.from) - max(0, changed.duration))))
        }
        let walked = rule.occurrences(start: event.start, from: fromFirstDate ? .distantPast : earliest, until: to)
        let instants = Set(walked + rdates.filter { $0 < to })
        for instant in instants.sorted() where kept(instant) {
            emit(instant)
        }
        // An occurrence from before where the walk started that was moved into the window: its own
        // time wasn't reached above. Added by itself, however long ago it was, rather than walked from.
        for (instant, change) in replaced[uid] ?? [:] where instant < earliest && !instants.contains(instant) && kept(instant) {
            if let changed = ICalEvent(change, aliases: aliases) {
                add(changed, start: changed.start.date, end: changed.end(from: changed.start.date), isDate: changed.start.isDate, seriesId: uid)
            }
        }
        // An occurrence from beyond the window that was moved into it: its own time wasn't reached above.
        for (instant, change) in replaced[uid] ?? [:] where instant >= to && kept(instant) {
            if let changed = ICalEvent(change, aliases: aliases) {
                add(changed, start: changed.start.date, end: changed.end(from: changed.start.date), isDate: changed.start.isDate, seriesId: uid)
            }
        }
    }
    // Moved occurrences whose series isn't in the feed stand alone.
    for (uid, byInstant) in replaced where masters[uid] == nil {
        for component in byInstant.values {
            if let event = ICalEvent(component, aliases: aliases) {
                add(event, start: event.start.date, end: event.end(from: event.start.date), isDate: event.start.isDate, seriesId: nil)
            }
        }
    }
    return events.sorted { $0.start < $1.start }
}

private func extraDates(_ component: ICalComponent, _ name: String, aliases: [String: TimeZone]) -> [Date] {
    component.all(name).flatMap { p in
        p.value.split(separator: ",").compactMap { parseICalTime(String($0), tzid: p.params["TZID"], valueType: p.params["VALUE"], aliases: aliases)?.date }
    }
}

/// A day as a count from 1 January 1970, and back. A rule by the year goes through every day of each
/// of its years, which takes many times longer asking Calendar about each.
private func dayNumber(_ year: Int, _ month: Int, _ day: Int) -> Int {
    // Years are counted from 1 March, so a leap day is the last of its year.
    let y = month > 2 ? year : year - 1
    let era = (y >= 0 ? y : y - 399) / 400
    let inYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
    let ofEra = y - era * 400
    return era * 146_097 + ofEra * 365 + ofEra / 4 - ofEra / 100 + inYear - 719_468
}

private func civil(_ dayNumber: Int) -> (year: Int, month: Int, day: Int) {
    let z = dayNumber + 719_468
    let era = (z >= 0 ? z : z - 146_096) / 146_097
    let inEra = z - era * 146_097
    let ofEra = (inEra - inEra / 1460 + inEra / 36_524 - inEra / 146_096) / 365
    let inYear = inEra - (365 * ofEra + ofEra / 4 - ofEra / 100)
    let march = (5 * inYear + 2) / 153
    let month = march < 10 ? march + 3 : march - 9
    return (ofEra + era * 400 + (month <= 2 ? 1 : 0), month, inYear - (153 * march + 2) / 5 + 1)
}

/// 1 = Sunday … 7 = Saturday, as Calendar has it. 1 January 1970 was a Thursday.
private func weekday(_ dayNumber: Int) -> Int { ((dayNumber + 4) % 7 + 7) % 7 + 1 }

/// An RRULE, expanded period by period in the event's time zone, so a 10:00 meeting stays at 10:00 across a clock change.
/// What each BY part does to each frequency (adds to a period's occurrences, or limits them) is the
/// table in RFC 5545, section 3.3.10. A part the table doesn't allow for a frequency is left out.
struct RecurrenceRule {
    enum Frequency: String { case SECONDLY, MINUTELY, HOURLY, DAILY, WEEKLY, MONTHLY, YEARLY }
    var frequency: Frequency
    var interval = 1
    var count: Int?
    var until: Date?
    /// UNTIL given as a day rather than a time: that whole day counts, in the event's own zone.
    var untilDay: DateComponents?
    /// (ordinal or 0, weekday 1 = Sunday … 7 = Saturday)
    var byDay: [(Int, Int)] = []
    var byMonthDay: [Int] = []
    var byMonth: [Int] = []
    var byYearDay: [Int] = []
    var byWeekNo: [Int] = []
    var byHour: [Int] = []
    var byMinute: [Int] = []
    var bySecond: [Int] = []
    var bySetPos: [Int] = []
    var weekStart = 2

    private static let weekdays = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]

    init?(_ value: String, aliases: [String: TimeZone]) {
        var parts: [String: String] = [:]
        for piece in value.split(separator: ";") {
            let kv = piece.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { parts[kv[0].uppercased()] = String(kv[1]) }
        }
        guard let freq = parts["FREQ"].flatMap({ Frequency(rawValue: $0.uppercased()) }) else { return nil }
        frequency = freq
        // Kept to what a calendar would write: a feed can say anything, and the sums below mustn't overflow.
        interval = min(1000, max(1, Int(parts["INTERVAL"] ?? "") ?? 1))
        count = parts["COUNT"].flatMap { Int($0) }
        if let value = parts["UNTIL"]?.trimmed, value.count == 8, value.allSatisfy(\.isNumber) {
            untilDay = DateComponents(year: Int(value.prefix(4)), month: Int(value.dropFirst(4).prefix(2)), day: Int(value.suffix(2)), hour: 23, minute: 59, second: 59)
        } else {
            until = parts["UNTIL"].flatMap { parseICalTime($0, tzid: nil, valueType: nil, aliases: aliases)?.date }
        }
        // Each period goes through every value of these lists, so past what any rule needs (BYDAY has
        // 749 different values) they're cut short.
        let longest = 1000
        byDay = Array((parts["BYDAY"] ?? "").split(separator: ",").compactMap { item -> (Int, Int)? in
            let s = String(item).uppercased()
            guard let day = Self.weekdays[String(s.suffix(2))], let ordinal = Optional(Int(s.dropLast(2)) ?? 0), (-53...53).contains(ordinal) else { return nil }
            return (ordinal, day)
        }.prefix(longest))
        byMonthDay = Array((parts["BYMONTHDAY"] ?? "").split(separator: ",").compactMap { Int($0) }.prefix(longest))
        byMonth = Array((parts["BYMONTH"] ?? "").split(separator: ",").compactMap { Int($0) }.prefix(longest))
        bySetPos = Array((parts["BYSETPOS"] ?? "").split(separator: ",").compactMap { Int($0) }.prefix(longest))
        // These have few enough values to keep each once, in order.
        let numbers = { (part: String, valid: ClosedRange<Int>) in
            Set((parts[part] ?? "").split(separator: ",").compactMap { Int($0) }.filter(valid.contains)).sorted()
        }
        byYearDay = numbers("BYYEARDAY", -366...366)
        byWeekNo = numbers("BYWEEKNO", -53...53)
        byHour = numbers("BYHOUR", 0...23)
        byMinute = numbers("BYMINUTE", 0...59)
        // A leap second is read as the second before it, as the RFC says to (section 3.3.12).
        bySecond = Set(numbers("BYSECOND", 0...60).map { min($0, 59) }).sorted()
        weekStart = parts["WKST"].flatMap { Self.weekdays[$0.uppercased()] } ?? 2
    }

    /// How long an hourly or finer rule's step is, in seconds; nil for a daily or longer one, whose
    /// periods aren't all the same length.
    var step: Double? {
        switch frequency {
        case .HOURLY: 3600
        case .MINUTELY: 60
        case .SECONDLY: 1
        default: nil
        }
    }

    /**
     * Occurrence start instants up to (not including) `limit`; those before `from` may be left out.
     * Walked from DTSTART a period at a time, a daily meeting that began ten years ago is 3,650
     * periods at every fetch, and one that ended years ago is walked to its end. So one that has ended
     * by `from` gives none, and one with no COUNT starts near `from`, at a period found by a division.
     * Periods are still counted from DTSTART, so INTERVAL keeps its phase. An hourly or finer rule
     * starts at the last of its steps at or before `from`; a daily or longer one two periods before
     * the one `from` falls in, so a day or week counted differently across a clock change or a
     * month's end can't start it late. COUNT counts from DTSTART, so a rule with one is walked from
     * there. The caps, counted from where the walk starts, guard against odd rules: so many periods,
     * and so many times, of which a rule that gives every second of a day has 86,400 in one period.
     */
    func occurrences(start: ICalTime, from: Date = .distantPast, until limit: Date) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = start.zone
        let until = until ?? untilDay.flatMap { calendar.date(from: $0) }
        if let until, until < from { return [] }
        // Whole days have no times: parts that give one are ignored, as the RFC says.
        let (byHour, byMinute, bySecond) = start.isDate ? ([], [], []) : (byHour, byMinute, bySecond)
        let first = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: start.date)
        let startDay = dayNumber(first.year!, first.month!, first.day!)
        let monthDays = Set(byMonthDay), weekdays = Set(byDay.map(\.1))
        let yearDays: Set<Int> = [.DAILY, .WEEKLY, .MONTHLY].contains(frequency) ? [] : Set(byYearDay)
        // Each BYDAY value once: a year goes through its weeks for each.
        let namedDays = Set(byDay.map { [$0.0, $0.1] })
        var out: [Date] = []
        var emitted = 0
        var made = 0

        func inMonths(_ n: Int) -> Bool { byMonth.isEmpty || byMonth.contains(civil(n).month) }
        func inMonthDays(_ n: Int) -> Bool {
            if monthDays.isEmpty { return true }
            let (y, m, d) = civil(n)
            return monthDays.contains(d) || monthDays.contains(d - 1 - month(y, m).count)
        }
        func inYearDays(_ n: Int) -> Bool {
            if yearDays.isEmpty { return true }
            let y = civil(n).year
            return yearDays.contains(n - dayNumber(y, 1, 1) + 1) || yearDays.contains(n - dayNumber(y + 1, 1, 1))
        }
        func inWeekdays(_ n: Int) -> Bool { weekdays.isEmpty || weekdays.contains(weekday(n)) }
        func month(_ y: Int, _ m: Int) -> Range<Int> { dayNumber(y, m, 1)..<(m == 12 ? dayNumber(y + 1, 1, 1) : dayNumber(y, m + 1, 1)) }
        /// The days of a month or a year that BYDAY names, its ordinals counted within it (2: the
        /// second; -1: the last; 0: all of them).
        func named(in span: Range<Int>) -> Set<Int> {
            var days = Set<Int>()
            for value in namedDays {
                let (ordinal, day) = (value[0], value[1])
                let firstOne = span.lowerBound + (day - weekday(span.lowerBound) + 7) % 7
                let count = (span.upperBound - firstOne + 6) / 7
                if ordinal == 0 { days.formUnion((0..<count).map { firstOne + $0 * 7 }) }
                let index = ordinal > 0 ? ordinal - 1 : count + ordinal
                if ordinal != 0, index >= 0, index < count { days.insert(firstOne + index * 7) }
            }
            return days
        }
        /// Of a month's or a year's days, those BYYEARDAY, BYMONTHDAY and BYDAY all allow.
        func allowed(in span: Range<Int>) -> [Int] {
            let named = byDay.isEmpty ? nil : named(in: span)
            return span.filter { inYearDays($0) && inMonthDays($0) && named?.contains($0) != false }
        }
        /// The first day of the first week with four or more days in the year.
        func firstWeek(_ y: Int) -> Int {
            let new = dayNumber(y, 1, 1), into = (weekday(new) - weekStart + 7) % 7
            return new - into + (into > 3 ? 7 : 0)
        }

        // The times each day of a daily or longer rule has.
        let hours = byHour.isEmpty ? [first.hour!] : byHour
        let minutes = byMinute.isEmpty ? [first.minute!] : byMinute
        let seconds = bySecond.isEmpty ? [first.second!] : bySecond
        func at(_ n: Int, _ hour: Int, _ minute: Int) -> Date? {
            let (y, m, d) = civil(n)
            var c = DateComponents(year: y, month: m, day: d, hour: hour, minute: minute)
            c.timeZone = start.zone
            guard let date = calendar.date(from: c), calendar.component(.day, from: date) == d else { return nil }
            return date
        }
        func times(on n: Int) -> [Date] {
            hours.flatMap { hour in
                minutes.flatMap { minute in at(n, hour, minute).map { date in seconds.map { date.addingTimeInterval(Double($0)) } } ?? [] }
            }
        }
        /// Where BYSETPOS points among `count` occurrences.
        func positions(of count: Int) -> [Int] {
            Set(bySetPos.map { $0 > 0 ? $0 - 1 : count + $0 }.filter { $0 >= 0 && $0 < count }).sorted()
        }
        /// Adds occurrences, in order; true once there are no more to come.
        func add(_ candidates: [Date]) -> Bool {
            made += candidates.count
            for candidate in candidates where candidate >= start.date {
                if let until, candidate > until { return true }
                if let count, emitted >= count { return true }
                if candidate >= limit { return true }
                emitted += 1
                out.append(candidate)
            }
            return made >= 100_000
        }

        let end = calendar.dateComponents([.year, .month, .day], from: limit)
        let lastDay = dayNumber(end.year!, end.month!, end.day!)
        var period = 0
        // With no COUNT, the days before this one needn't be gone through.
        var earliest = startDay
        if count == nil, from > start.date {
            let c = calendar.dateComponents([.year, .month, .day], from: from)
            earliest = max(startDay, dayNumber(c.year!, c.month!, c.day!) - 1)
            if let step {
                // Each step is a whole number of hours, minutes or seconds from DTSTART, so the one to
                // start at is a division; the BY filters are applied to each step as before.
                period = Int(from.timeIntervalSince(start.date) / (step * Double(interval)))
            } else {
                let unit: Calendar.Component = switch frequency {
                case .DAILY: .day
                case .WEEKLY: .weekOfYear
                case .MONTHLY: .month
                default: .year
                }
                let whole = calendar.dateComponents([unit], from: start.date, to: from).value(for: unit) ?? 0
                period = max(0, whole / interval - 2)
            }
        }
        // Weeks are counted in the year they're numbered in, which 30 December may not be in.
        var firstYear = first.year!
        if !byWeekNo.isEmpty { firstYear += startDay < firstWeek(firstYear) ? -1 : startDay >= firstWeek(firstYear + 1) ? 1 : 0 }

        for _ in 0..<20_000 {
            // The period's days, and the first day it could have had.
            let days: [Int], opens: Int
            switch frequency {
            case .HOURLY, .MINUTELY, .SECONDLY:
                let time = start.date.addingTimeInterval(step! * Double(period * interval))
                let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: time)
                let n = dayNumber(c.year!, c.month!, c.day!), h = c.hour!, m = c.minute!, s = c.second!
                let hour = time.addingTimeInterval(-Double(m * 60 + s))
                if hour >= limit { return out }
                // A step the rule rules out is followed by the first that a later day, hour, minute or
                // second could allow: a rule by the minute for one hour a day has 1,380 others to pass.
                let addsMinutes = frequency == .HOURLY && !byMinute.isEmpty, addsSeconds = frequency != .SECONDLY && !bySecond.isEmpty
                var next: Date?
                if !(inMonths(n) && inYearDays(n) && inMonthDays(n) && inWeekdays(n)) {
                    next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: time))
                } else if !byHour.isEmpty, !byHour.contains(h) {
                    next = hour.addingTimeInterval(3600)
                } else if !addsMinutes, !byMinute.isEmpty, !byMinute.contains(m) {
                    next = hour.addingTimeInterval(Double((byMinute.first { $0 > m } ?? 60) * 60))
                } else if !addsSeconds, !bySecond.isEmpty, !bySecond.contains(s) {
                    next = time.addingTimeInterval(Double((bySecond.first { $0 > s } ?? 60) - s))
                }
                if let next {
                    period = max(period + 1, Int((next.timeIntervalSince(start.date) / (step! * Double(interval))).rounded(.up)))
                    continue
                }
                let times = (addsMinutes ? byMinute : [m]).flatMap { m in (addsSeconds ? bySecond : [s]).map { hour.addingTimeInterval(Double(m * 60 + $0)) } }
                if add(bySetPos.isEmpty ? times : positions(of: times.count).map { times[$0] }) { return out }
                period += 1
                continue
            case .DAILY:
                opens = startDay + period * interval
                days = inMonths(opens) && inMonthDays(opens) && inWeekdays(opens) ? [opens] : []
            case .WEEKLY:
                opens = startDay - (weekday(startDay) - weekStart + 7) % 7 + period * interval * 7
                days = (opens..<opens + 7).filter { inMonths($0) && (byDay.isEmpty ? weekday($0) == weekday(startDay) : inWeekdays($0)) }
            case .MONTHLY:
                let total = (first.year! * 12 + first.month! - 1) + period * interval
                let span = month(total / 12, total % 12 + 1)
                opens = span.lowerBound
                if !inMonths(opens) {
                    days = []
                } else if byMonthDay.isEmpty && byDay.isEmpty {
                    days = first.day! <= span.count ? [opens + first.day! - 1] : []
                } else {
                    days = allowed(in: span)
                }
            case .YEARLY:
                let y = firstYear + period * interval
                let months = Set(byMonth).sorted().filter { (1...12).contains($0) }
                let daySaid = !(byYearDay.isEmpty && byMonthDay.isEmpty && byDay.isEmpty)
                if !byWeekNo.isEmpty {
                    let week = firstWeek(y), weeks = (firstWeek(y + 1) - week) / 7
                    opens = week
                    days = Set(byWeekNo.map { $0 > 0 ? $0 : weeks + 1 + $0 }).filter { $0 >= 1 && $0 <= weeks }.sorted()
                        .flatMap { number in (0..<7).map { week + (number - 1) * 7 + $0 } }
                        .filter { inMonths($0) && (daySaid ? inYearDays($0) && inMonthDays($0) && inWeekdays($0) : weekday($0) == weekday(startDay)) }
                } else {
                    opens = dayNumber(y, 1, 1)
                    if daySaid {
                        days = byMonth.isEmpty ? allowed(in: opens..<dayNumber(y + 1, 1, 1)) : months.flatMap { allowed(in: month(y, $0)) }
                    } else {
                        days = (byMonth.isEmpty ? [first.month!] : months).map { month(y, $0) }.filter { $0.count >= first.day! }.map { $0.lowerBound + first.day! - 1 }
                    }
                }
            }
            // Past the window: nothing in this period or after it can be in it, even for a rule that
            // matches no day (BYDAY=6MO).
            if opens > lastDay { return out }
            if bySetPos.isEmpty {
                for day in days where day >= earliest {
                    // In order: across a clock change, two of a day's times can be the same moment.
                    if add(Set(times(on: day)).sorted()) { return out }
                }
            } else {
                // Found by where they are in the period, rather than by working out all of it.
                let aMinute = seconds.count, anHour = aMinute * minutes.count, aDay = anHour * hours.count
                let picked = positions(of: days.count * aDay).compactMap { i in
                    at(days[i / aDay], hours[i % aDay / anHour], minutes[i % anHour / aMinute])?.addingTimeInterval(Double(seconds[i % aMinute]))
                }
                if add(Set(picked).sorted()) { return out }
            }
            period += 1
        }
        return out
    }
}
