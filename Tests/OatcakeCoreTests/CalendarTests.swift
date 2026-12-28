import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct CalendarTests {
    /// A byte-order mark in front, or an alarm left without its END, still reads as a whole feed.
    @Test func byteOrderMarkAndUnclosedAlarm() throws {
        let ics = "\u{FEFF}BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:a\r\nDTSTART:20261110T100000Z\r\nDTEND:20261110T110000Z\r\n"
            + "SUMMARY:Weekly sync\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        let calendar = parseICal(ics)
        #expect(calendar.name == "VCALENDAR" && calendar.closed)
        let events = parseCalendar(ics, from: parseISO("2026-11-10T00:00:00Z")!, to: parseISO("2026-11-11T00:00:00Z")!)
        #expect(events.map(\.title) == ["Weekly sync"])
        // Cut off part-way: not a whole feed.
        #expect(!parseICal("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:a\r\n").closed)
    }

    @Test func upcomingCallsThroughTomorrow() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // 11pm Saturday local time, just before the spring clock change.
        let now = parseISO("2026-03-08T04:00:00Z")!
        func event(_ id: String, _ start: String, _ end: String, allDay: Bool = false) -> CalendarEvent {
            CalendarEvent(id: id, title: "Planning", start: start, end: end, allDay: allDay, attendees: [])
        }
        let events = [
            event("ended", "2026-03-08T03:00:00Z", "2026-03-08T04:00:00Z"),
            event("in progress", "2026-03-08T03:30:00Z", "2026-03-08T04:30:00Z"),
            event("next", "2026-03-08T04:15:00Z", "2026-03-08T04:45:00Z"),
            event("all day", "2026-03-08T05:00:00Z", "2026-03-09T04:00:00Z", allDay: true),
            event("tomorrow", "2026-03-09T03:45:00Z", "2026-03-09T04:15:00Z"),
            event("too late", "2026-03-09T04:00:00Z", "2026-03-09T04:30:00Z"),
        ]
        #expect(upcomingCalls(events, at: now, calendar: calendar).map(\.id) == ["in progress", "next", "tomorrow"])
    }

    /// The same feed and window through ical.js (the Electron version) gave calendar-expected.json.
    @Test func matchesIcalJs() throws {
        let text = try String(contentsOf: fixture("calendar.ics"), encoding: .utf8)
        let expected = try JSONDecoder().decode([CalendarEvent].self, from: Data(contentsOf: fixture("calendar-expected.json")))
        let events = parseCalendar(text, from: parseISO("2026-10-20T00:00:00Z")!, to: parseISO("2026-11-20T00:00:00Z")!)
        #expect(events.count == expected.count)
        // Whole-day events are days in the local time zone, so only their shape is compared.
        for (got, want) in zip(events.filter { !$0.allDay }, expected.filter { !$0.allDay }) {
            #expect(got == want, "\(got)\n vs \(want)")
        }
        let allDay = try #require(events.first { $0.allDay })
        #expect(allDay.title == "Offsite")
        #expect(allDay.endDate.timeIntervalSince(allDay.startDate) == 86_400)
    }

    /// Who's on an invite keeps how they answered and whether they're a room, so neither is offered as a name.
    @Test func attendees() throws {
        let ics = """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:1
        SUMMARY:Planning
        DTSTART:20261110T100000Z
        DTEND:20261110T103000Z
        ATTENDEE;CN=Jane Doe;PARTSTAT=ACCEPTED:mailto:jane@example.com
        ATTENDEE;CN=Jane Smith;PARTSTAT=DECLINED:mailto:jane.smith@example.com
        ATTENDEE;CUTYPE=RESOURCE;CN=London-6-Boardroom (10):mailto:room@resource.calendar.example.com
        END:VEVENT
        END:VCALENDAR
        """
        let event = try #require(parseCalendar(ics, from: parseISO("2026-11-10T00:00:00Z")!, to: parseISO("2026-11-11T00:00:00Z")!).first)
        #expect(event.attendees.map(\.email) == ["jane@example.com", "jane.smith@example.com", "room@resource.calendar.example.com"])
        #expect(event.attendees.map(\.declined) == [nil, true, nil])
        #expect(event.attendees.map(\.resource) == [nil, nil, true])
        // A cache written before these were kept still reads.
        let old = try JSONDecoder().decode(CalendarEvent.Attendee.self, from: Data(#"{"name":"Jane Doe","email":"jane@example.com"}"#.utf8))
        #expect(old == event.attendees[0] && old.declined == nil)
    }

    /// Events that aren't calls are left out by title, from the list in Settings › Calendar: at the
    /// start of the title as whole words, or "Oatcake ignore" anywhere. The feed itself keeps them all,
    /// so a change to the list counts straight away.
    @Test func eventsThatArentCalls() throws {
        let ignored = Config.defaultIgnoredEvents
        for title in ["Focus time", "Out of office", "Task", "Working location", "  FOCUS TIME  ", "out OF office", " task ",
                      "Focus time: read emails", "Out of office — holiday", "Task planning", "Working location: home",
                      "Oatcake ignore", "Lunch — Oatcake ignore", "Before OATCAKE IGNORE after"] {
            #expect(ignoredEvent(title, ignored), "\(title) should be left out")
        }
        for title in ["Sync", "Review focus time", "Discuss out of office coverage", "Weekly task review", "Taskforce sync",
                      "Tasks review", "Focus timeline", "Oatcake planning", "Ignore this reminder"] {
            #expect(!ignoredEvent(title, ignored), "\(title) should be kept")
        }
        #expect(!ignoredEvent("Focus time", []) && ignoredEvent("1:1 prep", ["1:1 prep", " "]) && !ignoredEvent("Sync", [" ", ""]))
        let from = parseISO("2026-11-01T00:00:00Z")!, to = parseISO("2026-12-01T00:00:00Z")!
        let ics = feed("DTSTART:20261110T100000Z", "DTEND:20261110T103000Z").replacingOccurrences(of: "SUMMARY:Sync", with: "SUMMARY:Focus time")
        #expect(parseCalendar(ics, from: from, to: to).map(\.title) == ["Focus time"])
        // Older settings without the list get Google's names; an emptied list stays empty.
        #expect(try JSONDecoder().decode(Config.self, from: Data("{}".utf8)).ignoredEvents == ignored)
        var config = Config.defaults()
        config.ignoredEvents = []
        #expect(try JSONDecoder().decode(Config.self, from: Data(try encodeJSON(config).utf8)).ignoredEvents == [])
    }

    /// Events ignored from Upcoming: one occurrence, or every occurrence of a recurring event. Another
    /// meeting with the same title isn't touched, and an ignored occurrence is forgotten once it has ended.
    @Test func eventsIgnoredFromUpcoming() throws {
        let from = parseISO("2026-11-01T00:00:00Z")!, to = parseISO("2026-12-01T00:00:00Z")!
        // Two weekly meetings with the same title, and a one-off.
        let weekly = feed("DTSTART:20261110T100000Z", "DTEND:20261110T103000Z", "RRULE:FREQ=WEEKLY;COUNT=3")
        let events = parseCalendar(weekly, from: from, to: to)
            + parseCalendar(weekly.replacingOccurrences(of: "UID:e", with: "UID:other"), from: from, to: to)
            + parseCalendar(feed("DTSTART:20261125T150000Z", "DTEND:20261125T160000Z").replacingOccurrences(of: "UID:e", with: "UID:once"), from: from, to: to)
        #expect(events.count == 7)
        let ours = events.filter { $0.seriesId == "e" }, oneOff = try #require(events.first { $0.seriesId == nil })
        func kept(_ ignored: [IgnoredEvent]) -> [String] { events.filter { !isIgnored($0, ignored) }.map(\.id) }

        // One occurrence: only that one.
        let one = [IgnoredEvent.occurrence(ours[1])]
        #expect(kept(one) == events.map(\.id).filter { $0 != ours[1].id })
        // The series, from any occurrence: all of ours, none of the other meeting with the same title.
        let series = [try #require(IgnoredEvent.series(of: ours[2]))]
        #expect(kept(series) == events.filter { $0.seriesId != "e" }.map(\.id))
        // A one-off has no series, and can be ignored on its own.
        #expect(IgnoredEvent.series(of: oneOff) == nil)
        #expect(kept([.occurrence(oneOff)]) == events.map(\.id).filter { $0 != oneOff.id })
        // An occurrence's ID is never taken for a series ID, or the other way round.
        #expect(!isIgnored(ours[0], [IgnoredEvent(id: "e", series: false, title: "Sync")]))
        #expect(!isIgnored(ours[0], [IgnoredEvent(id: ours[0].id, series: true, title: "Sync")]))

        // An occurrence is forgotten once it has ended; a series is kept.
        let all = one + series + [.occurrence(oneOff)]
        #expect(withoutEnded(all, now: parseISO("2026-11-17T10:29:00Z")!) == all)
        #expect(withoutEnded(all, now: parseISO("2026-11-17T10:30:00Z")!) == series + [.occurrence(oneOff)])
        #expect(withoutEnded(all, now: parseISO("2027-01-01T00:00:00Z")!) == series)
        #expect(series[0].covers(IgnoredEvent.series(of: ours[0])!) && !series[0].covers(one[0]))

        // Kept in the settings; older settings have none.
        var config = Config.defaults()
        config.ignoredCalendarEvents = all
        #expect(try JSONDecoder().decode(Config.self, from: Data(try encodeJSON(config).utf8)).ignoredCalendarEvents == all)
        #expect(try JSONDecoder().decode(Config.self, from: Data("{}".utf8)).ignoredCalendarEvents == [])
    }

    @Test func possibleReplacementForAnIgnoredSeries() throws {
        let old = seriesEvent("series-demo-a", "01"), replacement = seriesEvent("series-demo-b", "08")
        let following = seriesEvent("series-demo-b", "15"), another = seriesEvent("series-demo-c", "15")
        let originalIgnore = try #require(IgnoredEvent.series(of: old))
        var config = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        #expect(!config.suggestsIgnoringSeries(of: replacement))
        config.ignoredCalendarEvents = [.occurrence(old)]
        #expect(!config.suggestsIgnoringSeries(of: replacement))
        config.ignoredCalendarEvents = [originalIgnore]
        #expect(config.suggestsIgnoringSeries(of: replacement))
        #expect(!isIgnored(replacement, config.ignoredCalendarEvents))
        #expect(!config.suggestsIgnoringSeries(of: old))
        #expect(!config.suggestsIgnoringSeries(of: seriesEvent(nil, "08")))
        #expect(!config.suggestsIgnoringSeries(of: seriesEvent("series-demo-c", "15", title: "Moonbase Supply Check Prep")))
        #expect(config.suggestsIgnoringSeries(of: seriesEvent("series-demo-c", "15", title: " moonbase supply check ")))
        // A title Settings already leaves out by name isn't suggested.
        #expect(!with(config) { $0.ignoredEvents = ["Moonbase"] }.suggestsIgnoringSeries(of: replacement))

        var ignored = config
        ignored.ignoredCalendarEvents.append(try #require(IgnoredEvent.series(of: replacement)))
        #expect(isIgnored(following, ignored.ignoredCalendarEvents))
        #expect(!ignored.suggestsIgnoringSeries(of: following))

        config.dismissIgnoreSuggestion(for: replacement)
        config.dismissIgnoreSuggestion(for: replacement)
        let json = try encodeJSON(config)
        let reopened = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        #expect(reopened.dismissedIgnoreSuggestions == [DismissedIgnoreSuggestion(series: "series-demo-b", title: "Moonbase Supply Check")])
        #expect(!reopened.suggestsIgnoringSeries(of: replacement))
        #expect(!reopened.suggestsIgnoringSeries(of: following))
        #expect(reopened.suggestsIgnoringSeries(of: another))
        #expect(reopened.ignoredCalendarEvents == [originalIgnore])
        #expect(!isIgnored(following, reopened.ignoredCalendarEvents))
        // Older settings have none, and series IDs kept on their own (as test builds of this did) are dropped, not the settings.
        let dismissals = { (json: String) in try JSONDecoder().decode(Config.self, from: Data(json.utf8)).dismissedIgnoreSuggestions }
        #expect(try dismissals("{}") == [] && dismissals(#"{"dismissedIgnoreSuggestions":["series-demo-b"]}"#) == [])
    }

    /// Dismiss puts aside only a suggestion that's there, and is forgotten once it no longer stands:
    /// the dismissed series is ignored after all, or no ignored series has its title any more.
    @Test func dismissedSuggestionsAreForgotten() throws {
        let old = seriesEvent("series-demo-a", "01"), replacement = seriesEvent("series-demo-b", "08")
        let originalIgnore = try #require(IgnoredEvent.series(of: old))
        let weekly = try #require(IgnoredEvent.series(of: seriesEvent("series-demo-d", "09", title: "Weekly sync")))
        // Nothing to suggest, so nothing to dismiss.
        var config = Config.defaults()
        config.dismissIgnoreSuggestion(for: replacement)
        config.dismissIgnoreSuggestion(for: seriesEvent(nil, "08"))
        #expect(config.dismissedIgnoreSuggestions == [])

        config.ignoredCalendarEvents = [originalIgnore]
        config.dismissIgnoreSuggestion(for: replacement)
        let dismissed = config
        #expect(dismissed.dismissedIgnoreSuggestions.count == 1 && !dismissed.suggestsIgnoringSeries(of: replacement))

        // Ignoring one of its occurrences, or a series with another title, leaves it as it is. It's for
        // the title it matched, though: under the other ignored series' title, the series is suggested.
        var unrelated = dismissed
        unrelated.ignoredCalendarEvents += [.occurrence(replacement), weekly]
        unrelated.pruneDismissedIgnoreSuggestions()
        #expect(unrelated.dismissedIgnoreSuggestions == dismissed.dismissedIgnoreSuggestions)
        #expect(unrelated.suggestsIgnoringSeries(of: seriesEvent("series-demo-b", "15", title: "Weekly sync")))

        // Stop ignoring the old series and it's forgotten, so ignoring that title again asks again.
        var stopped = dismissed
        stopped.ignoredCalendarEvents = []
        stopped.pruneDismissedIgnoreSuggestions()
        #expect(stopped.dismissedIgnoreSuggestions == [])
        stopped.ignoredCalendarEvents = [originalIgnore]
        stopped.pruneDismissedIgnoreSuggestions()
        #expect(stopped.suggestsIgnoringSeries(of: replacement))

        // The dismissed series ignored after all: forgotten, so bringing it back asks again.
        var ignoredToo = dismissed
        ignoredToo.ignoredCalendarEvents.append(try #require(IgnoredEvent.series(of: replacement)))
        ignoredToo.pruneDismissedIgnoreSuggestions()
        #expect(ignoredToo.dismissedIgnoreSuggestions == [])
        ignoredToo.ignoredCalendarEvents = [originalIgnore]
        ignoredToo.pruneDismissedIgnoreSuggestions()
        #expect(ignoredToo.suggestsIgnoringSeries(of: replacement))
    }

    /// Every event without a title gets the same one, so ignoring one untitled series doesn't flag the others.
    @Test func untitledSeriesAreNotSuggested() throws {
        let from = parseISO("2026-11-01T00:00:00Z")!, to = parseISO("2026-12-01T00:00:00Z")!
        let untitled = feed("DTSTART:20261110T100000Z", "DTEND:20261110T103000Z", "RRULE:FREQ=WEEKLY;COUNT=2")
            .replacingOccurrences(of: "SUMMARY:Sync\n", with: "")
        let events = parseCalendar(untitled, from: from, to: to)
            + parseCalendar(untitled.replacingOccurrences(of: "UID:e", with: "UID:other"), from: from, to: to)
        #expect(events.count == 4 && events.allSatisfy { $0.title == CalendarEvent.untitled })
        let ours = try #require(events.first { $0.seriesId == "e" }), other = try #require(events.first { $0.seriesId == "other" })
        var config = Config.defaults()
        config.ignoredCalendarEvents = [try #require(IgnoredEvent.series(of: ours))]
        #expect(!config.suggestsIgnoringSeries(of: other))
    }

    /// A call that finishes early and another in its slot: the second isn't named after the first.
    @Test func callAfterAnEarlyFinish() {
        func event(_ id: String, _ start: String, _ end: String, allDay: Bool = false) -> CalendarEvent {
            CalendarEvent(id: id, seriesId: nil, title: id, start: start, end: end, allDay: allDay, attendees: [], meetUrl: nil)
        }
        let renewal = event("Renewal sync", "2026-11-18T09:00:00Z", "2026-11-18T10:00:00Z")
        let next = event("Next call", "2026-11-18T10:00:00Z", "2026-11-18T11:00:00Z")
        let offsite = event("Offsite", "2026-11-18T00:00:00Z", "2026-11-19T00:00:00Z", allDay: true)
        func at(_ time: String) -> Date { parseISO("2026-11-18T\(time)Z")! }
        // As before when nothing has been recorded.
        #expect(eventHappening([offsite, renewal], at: at("09:01:00"))?.id == "Renewal sync")
        #expect(eventHappening([renewal], at: at("08:51:00"))?.id == "Renewal sync")
        #expect(eventHappening([renewal], at: at("08:49:00")) == nil)
        #expect(eventHappening([renewal, next], at: at("09:51:00"))?.id == "Renewal sync")
        #expect(eventHappening([renewal], at: at("10:00:00")) == nil)
        // Recorded already: no event, rather than its name or the next call's.
        #expect(eventHappening([renewal, next], at: at("09:47:00"), unless: ["Renewal sync"]) == nil)
        #expect(eventHappening([renewal, next], at: at("09:51:00"), unless: ["Renewal sync"]) == nil)
        #expect(eventHappening([renewal, next], at: at("09:51:00"), unless: ["Other call"])?.id == "Renewal sync")
        // A call inside a longer block is the call, once it has started; before, the block is still what's on.
        let conference = event("Conference", "2026-11-18T09:00:00Z", "2026-11-18T17:00:00Z")
        let call = event("Partner call", "2026-11-18T14:00:00Z", "2026-11-18T14:30:00Z")
        #expect(eventHappening([conference, call], at: at("14:01:00"))?.id == "Partner call")
        #expect(eventHappening([call, conference], at: at("14:01:00"))?.id == "Partner call")
        #expect(eventHappening([conference, call], at: at("13:55:00"))?.id == "Conference")
        #expect(eventHappening([conference, call], at: at("14:31:00"))?.id == "Conference")
    }

    @Test func callLinks() {
        #expect(callApp("https://meet.google.com/abc") == "Google Meet")
        #expect(callApp("https://acme.zoom.us/j/1") == "Zoom")
        #expect(callApp("https://evilzoom.us/j/1") == nil)
        #expect(callApp("https://meet.google.com.example.net/x") == nil)
        #expect(callApp("http://meet.google.com/abc") == nil)
        #expect(findCallLink("see (https://meet.google.com/abc-defg-hij).") == "https://meet.google.com/abc-defg-hij")
    }

    /// A feed can say anything: a rule no calendar would write is read without stopping the app.
    /// (Both feeds are written here, to RFC 5545's shape, with numbers at the edge of what an Int holds.)
    @Test func rulesNoCalendarWouldWrite() {
        func feed(_ rule: String) -> String {
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:x\nSUMMARY:Odd\nDTSTART:20261101T100000Z\nDTEND:20261101T103000Z\nRRULE:\(rule)\nEND:VEVENT\nEND:VCALENDAR\n"
        }
        let from = parseISO("2026-10-31T00:00:00Z")!, to = parseISO("2026-11-14T00:00:00Z")!
        #expect(parseCalendar(feed("FREQ=YEARLY;INTERVAL=9223372036854775807"), from: from, to: to).map(\.start) == ["2026-11-01T10:00:00.000Z"])
        #expect(parseCalendar(feed("FREQ=MONTHLY;BYDAY=-9223372036854775808MO"), from: from, to: to).count == 1)
        #expect(parseCalendar(feed("FREQ=MONTHLY;INTERVAL=9223372036854775807;BYMONTHDAY=-9223372036854775808"), from: from, to: to).isEmpty)
    }

    /// One occurrence of a weekly meeting, four weeks out, moved to this week: it's in this week's events.
    /// (Written here, to RFC 5545's shape: 2026-11-02 is a Monday.)
    @Test func anOccurrenceMovedIntoTheWindow() {
        let ics = """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:w
        SUMMARY:Weekly
        DTSTART:20261102T100000Z
        DTEND:20261102T103000Z
        RRULE:FREQ=WEEKLY
        END:VEVENT
        BEGIN:VEVENT
        UID:w
        RECURRENCE-ID:20261130T100000Z
        SUMMARY:Weekly, moved
        DTSTART:20261106T150000Z
        DTEND:20261106T153000Z
        END:VEVENT
        END:VCALENDAR
        """
        let events = parseCalendar(ics, from: parseISO("2026-11-03T00:00:00Z")!, to: parseISO("2026-11-17T00:00:00Z")!)
        #expect(events.map(\.start) == ["2026-11-06T15:00:00.000Z", "2026-11-09T10:00:00.000Z", "2026-11-16T10:00:00.000Z"])
        #expect(events.first?.title == "Weekly, moved" && events.first?.seriesId == "w")
    }

    /// Outlook names zones its own way ("GMT Standard Time"), which macOS doesn't know: the zone's own
    /// offsets are used, not this Mac's zone. (Written here, in the shape RFC 5545 gives a VTIMEZONE.)
    @Test func zonesKnownOnlyByTheirOffsets() {
        let ics = """
        BEGIN:VCALENDAR
        BEGIN:VTIMEZONE
        TZID:GMT Standard Time
        BEGIN:STANDARD
        DTSTART:16011028T020000
        TZOFFSETFROM:+0100
        TZOFFSETTO:+0000
        RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=10
        END:STANDARD
        BEGIN:DAYLIGHT
        DTSTART:16010325T010000
        TZOFFSETFROM:+0000
        TZOFFSETTO:+0100
        RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=3
        END:DAYLIGHT
        END:VTIMEZONE
        BEGIN:VTIMEZONE
        TZID:India Standard Time
        BEGIN:STANDARD
        DTSTART:16010101T000000
        TZOFFSETFROM:+0530
        TZOFFSETTO:+0530
        END:STANDARD
        END:VTIMEZONE
        BEGIN:VEVENT
        UID:summer
        SUMMARY:Summer
        DTSTART;TZID=GMT Standard Time:20260710T140000
        DTEND;TZID=GMT Standard Time:20260710T143000
        END:VEVENT
        BEGIN:VEVENT
        UID:winter
        SUMMARY:Winter
        DTSTART;TZID=GMT Standard Time:20261110T140000
        DTEND;TZID=GMT Standard Time:20261110T143000
        END:VEVENT
        BEGIN:VEVENT
        UID:india
        SUMMARY:India
        DTSTART;TZID=India Standard Time:20261111T140000
        DTEND;TZID=India Standard Time:20261111T143000
        END:VEVENT
        END:VCALENDAR
        """
        let events = parseCalendar(ics, from: parseISO("2026-07-01T00:00:00Z")!, to: parseISO("2026-12-01T00:00:00Z")!)
        #expect(events.map(\.start) == ["2026-07-10T13:00:00.000Z", "2026-11-10T14:00:00.000Z", "2026-11-11T08:30:00.000Z"])
    }

    /// The calendar's address is a secret, so it's only ever asked for over https.
    @Test func addresses() throws {
        #expect(try calendarURL("https://calendar.example.com/private.ics").host() == "calendar.example.com")
        // This Mac's own address, for a calendar that's stood in for.
        #expect(try calendarURL("http://127.0.0.1:8000/x.ics").port == 8000)
        #expect(try calendarURL("http://[::1]:8000/x.ics").port == 8000)
        for address in ["http://calendar.example.com/private.ics", "file:///etc/hosts", "ftp://localhost/x.ics"] {
            #expect(throws: OatcakeError("the calendar address has to start with https://")) { try calendarURL(address) }
        }
    }

    /// An occurrence of a recurring event in December, or with no series a one-off, for Record a call's suggestion.
    private func seriesEvent(_ series: String?, _ day: String, title: String = "Moonbase Supply Check") -> CalendarEvent {
        let start = "2026-12-\(day)T10:00:00Z"
        return CalendarEvent(id: "\(series ?? "once")@\(start)", seriesId: series, title: title,
                             start: start, end: "2026-12-\(day)T11:00:00Z", allDay: false, attendees: [])
    }

    /// One event, as a feed: `lines` are its own properties. (Every feed below is written here, to RFC 5545's shape.)
    private func feed(_ lines: String...) -> String {
        (["BEGIN:VCALENDAR", "BEGIN:VEVENT", "UID:e", "SUMMARY:Sync"] + lines + ["END:VEVENT", "END:VCALENDAR"]).joined(separator: "\n")
    }

    private func starts(_ ics: String, from: String, to: String) -> [String] {
        parseCalendar(ics, from: parseISO(from)!, to: parseISO(to)!).map(\.start)
    }

    /// The rest of what a recurrence rule can say. 2026-10-30 is a Friday and the last weekday of its
    /// month; 2026-11-30 is a Monday.
    @Test func rulesByDayOfMonthPositionAndYear() {
        let autumn = (from: "2026-10-01T00:00:00Z", to: "2027-01-01T00:00:00Z")
        // Extra dates with no rule: the start and each of them.
        #expect(starts(feed("DTSTART:20261103T100000Z", "DTEND:20261103T103000Z", "RDATE:20261105T100000Z,20261109T100000Z"), from: autumn.from, to: autumn.to)
            == ["2026-11-03T10:00:00.000Z", "2026-11-05T10:00:00.000Z", "2026-11-09T10:00:00.000Z"])
        // Every year, from two years back.
        #expect(starts(feed("DTSTART:20241110T100000Z", "RRULE:FREQ=YEARLY"), from: autumn.from, to: autumn.to) == ["2026-11-10T10:00:00.000Z"])
        // The 15th and the last day of each month.
        #expect(starts(feed("DTSTART:20261015T100000Z", "RRULE:FREQ=MONTHLY;BYMONTHDAY=15,-1"), from: autumn.from, to: autumn.to)
            == ["2026-10-15T10:00:00.000Z", "2026-10-31T10:00:00.000Z", "2026-11-15T10:00:00.000Z", "2026-11-30T10:00:00.000Z", "2026-12-15T10:00:00.000Z", "2026-12-31T10:00:00.000Z"])
        // The last weekday of each month.
        #expect(starts(feed("DTSTART:20261030T160000Z", "RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1"), from: autumn.from, to: autumn.to)
            == ["2026-10-30T16:00:00.000Z", "2026-11-30T16:00:00.000Z", "2026-12-31T16:00:00.000Z"])
        // The last Friday, and the second Tuesday.
        #expect(starts(feed("DTSTART:20261030T160000Z", "RRULE:FREQ=MONTHLY;BYDAY=-1FR"), from: autumn.from, to: autumn.to)
            == ["2026-10-30T16:00:00.000Z", "2026-11-27T16:00:00.000Z", "2026-12-25T16:00:00.000Z"])
        #expect(starts(feed("DTSTART:20261013T160000Z", "RRULE:FREQ=MONTHLY;BYDAY=2TU"), from: autumn.from, to: autumn.to)
            == ["2026-10-13T16:00:00.000Z", "2026-11-10T16:00:00.000Z", "2026-12-08T16:00:00.000Z"])
    }

    /// The day a week starts on changes which weeks "every other week" means. RFC 5545's own example
    /// (section 3.8.5.3): with Monday, 5, 10, 19 and 24 August 1997; with Sunday, 5, 17, 19 and 31.
    @Test func theDayAWeekStartsOn() {
        let rule = "RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST="
        let august = { (ics: String) in parseCalendar(ics, from: parseISO("1997-08-01T00:00:00Z")!, to: parseISO("1997-10-01T00:00:00Z")!).map { String($0.start.prefix(10)) } }
        #expect(august(feed("DTSTART;TZID=America/New_York:19970805T090000", rule + "MO")) == ["1997-08-05", "1997-08-10", "1997-08-19", "1997-08-24"])
        #expect(august(feed("DTSTART;TZID=America/New_York:19970805T090000", rule + "SU")) == ["1997-08-05", "1997-08-17", "1997-08-19", "1997-08-31"])
    }

    /// Whole days, and a time with no zone, are in whichever zone this Mac is in.
    @Test func wholeDaysAndTimesWithNoZone() {
        let local = { (day: Int, hour: Int) in isoString(gregorian.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!) }
        let days = parseCalendar(feed("DTSTART;VALUE=DATE:20261102", "RRULE:FREQ=WEEKLY;COUNT=3"), from: parseISO("2026-10-30T00:00:00Z")!, to: parseISO("2026-12-01T00:00:00Z")!)
        #expect(days.map(\.start) == [local(2, 0), local(9, 0), local(16, 0)])
        #expect(days.allSatisfy { $0.allDay && $0.endDate.timeIntervalSince($0.startDate) == 86_400 && $0.seriesId == "e" })
        let floating = parseCalendar(feed("DTSTART:20261110T090000", "DTEND:20261110T093000"), from: parseISO("2026-11-01T00:00:00Z")!, to: parseISO("2026-12-01T00:00:00Z")!)
        #expect(floating.map(\.start) == [local(10, 9)] && floating.first?.allDay == false && floating.first?.seriesId == nil)
    }

    /// A rule that ends on a day includes that day, and a day taken out of a series takes its meeting with it.
    @Test func endingOnADayAndSkippingADay() {
        let window = (from: "2026-11-01T00:00:00Z", to: "2026-11-30T00:00:00Z")
        #expect(starts(feed("DTSTART:20261102T100000Z", "RRULE:FREQ=DAILY;UNTIL=20261104"), from: window.from, to: window.to)
            == ["2026-11-02T10:00:00.000Z", "2026-11-03T10:00:00.000Z", "2026-11-04T10:00:00.000Z"])
        // An end given as a time is that moment, as before.
        #expect(starts(feed("DTSTART:20261102T100000Z", "RRULE:FREQ=DAILY;UNTIL=20261104T090000Z"), from: window.from, to: window.to)
            == ["2026-11-02T10:00:00.000Z", "2026-11-03T10:00:00.000Z"])
        // New York is five hours behind UTC in November.
        #expect(starts(feed("DTSTART;TZID=America/New_York:20261102T100000", "RRULE:FREQ=DAILY;COUNT=4", "EXDATE;VALUE=DATE:20261103"), from: window.from, to: window.to)
            == ["2026-11-02T15:00:00.000Z", "2026-11-04T15:00:00.000Z", "2026-11-05T15:00:00.000Z"])
        #expect(starts(feed("DTSTART;TZID=America/New_York:20261102T100000", "RRULE:FREQ=DAILY;COUNT=4", "EXDATE;TZID=America/New_York:20261103T100000"), from: window.from, to: window.to)
            == ["2026-11-02T15:00:00.000Z", "2026-11-04T15:00:00.000Z", "2026-11-05T15:00:00.000Z"])
    }

    /// An end before the start, from a DURATION below nothing or a DTEND before DTSTART, can't be used:
    /// the event lasts as long as one given no end at all does (none for a time, a day for a date),
    /// rather than ending before it starts and leaving Upcoming early.
    @Test func anEndBeforeTheStart() {
        let from = parseISO("2026-11-01T00:00:00Z")!, to = parseISO("2026-12-01T00:00:00Z")!
        let ends = { (ics: String) in parseCalendar(ics, from: from, to: to).map { $0.endDate.timeIntervalSince($0.startDate) } }
        #expect(ends(feed("DTSTART:20261110T100000Z")) == [0])
        #expect(ends(feed("DTSTART:20261110T100000Z", "DURATION:-PT1H")) == [0])
        #expect(ends(feed("DTSTART:20261110T100000Z", "DTEND:20261110T090000Z")) == [0])
        #expect(ends(feed("DTSTART:20261110T100000Z", "DURATION:-PT30M", "RRULE:FREQ=DAILY;COUNT=2")) == [0, 0])
        #expect(ends(feed("DTSTART;VALUE=DATE:20261110")) == [86_400])
        #expect(ends(feed("DTSTART;VALUE=DATE:20261110", "DTEND;VALUE=DATE:20261109")) == [86_400])
        #expect(ends(feed("DTSTART;VALUE=DATE:20261110", "DURATION:-P1D")) == [86_400])
        // An end at the start, or after it, is kept.
        #expect(ends(feed("DTSTART:20261110T100000Z", "DTEND:20261110T100000Z")) == [0])
        #expect(ends(feed("DTSTART:20261110T100000Z", "DURATION:PT45M")) == [2700])
        // Not over before it has begun: still upcoming in the hour before it.
        let call = parseCalendar(feed("DTSTART:20261110T100000Z", "DURATION:-PT1H"), from: from, to: to)
        #expect(upcomingCalls(call, at: parseISO("2026-11-10T09:30:00Z")!).count == 1)
    }

    /// TEXT values escape commas, semicolons and backslashes, and a title reads with them as written.
    @Test func escapedCharactersInATitle() {
        let ics = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:e\nDTSTART:20261110T100000Z\nDURATION:PT30M\n"
            + #"SUMMARY:Jane Doe\, John Smith\; budget \\ forecast \\n notes"# + "\nEND:VEVENT\nEND:VCALENDAR\n"
        let events = parseCalendar(ics, from: parseISO("2026-11-01T00:00:00Z")!, to: parseISO("2026-12-01T00:00:00Z")!)
        #expect(events.map(\.title) == [#"Jane Doe, John Smith; budget \ forecast \n notes"#])
    }

    /// The calendar is fetched again after an hour, and a fetch that only changes how somebody answered is a change.
    @Test func staleAndChanged() {
        let now = parseISO("2026-11-10T12:00:00Z")!
        #expect(CalendarCache().isStale(now: now))
        #expect(!CalendarCache(checkedAt: "2026-11-10T11:30:00Z", updatedAt: "2026-11-10T11:30:00Z").isStale(now: now))
        #expect(CalendarCache(checkedAt: "2026-11-10T10:59:59Z", updatedAt: "2026-11-10T10:59:59Z").isStale(now: now))
        // One that failed is tried again a minute later, then after a wait that doubles, up to the hour.
        let failed = { (at: String, failures: Int?) in CalendarCache(checkedAt: at, updatedAt: "2026-11-10T08:00:00Z", error: "x", failures: failures) }
        #expect(!failed("2026-11-10T11:59:30Z", 1).isStale(now: now) && failed("2026-11-10T11:59:00Z", 1).isStale(now: now))
        #expect(failed("2026-11-10T11:59:00Z", nil).isStale(now: now))
        #expect(!failed("2026-11-10T11:57:00Z", 3).isStale(now: now) && failed("2026-11-10T11:56:00Z", 3).isStale(now: now))
        #expect(!failed("2026-11-10T11:01:00Z", 12).isStale(now: now) && failed("2026-11-10T11:00:00Z", 12).isStale(now: now))

        let event = { (reply: String) in
            parseCalendar(self.feed("DTSTART:20261110T100000Z", "DTEND:20261110T103000Z", "ATTENDEE;CN=Jane Doe;PARTSTAT=\(reply):mailto:jane@example.com"),
                          from: parseISO("2026-11-01T00:00:00Z")!, to: parseISO("2026-11-30T00:00:00Z")!)[0]
        }
        let accepted = event("ACCEPTED"), declined = event("DECLINED")
        // The same person either way, and the same event until they answer differently.
        #expect(accepted.attendees == declined.attendees && accepted == event("ACCEPTED"))
        #expect(accepted != declined)
        #expect(CalendarCache(events: [accepted]) != CalendarCache(events: [declined]))
    }

    /// Why a fetch failed is kept as the reason alone, and said as a sentence where it's shown. A
    /// cache written by an earlier version kept the whole sentence: its reason is taken back out.
    @Test func failedFetches() throws {
        let failed = CalendarCache(checkedAt: "2026-11-10T11:30:00Z", error: "the calendar took too long to answer")
        #expect(failed.failure == "Couldn't update the calendar: the calendar took too long to answer")
        #expect(CalendarCache().failure == nil)
        let older = #"{"checkedAt":"2026-11-10T11:30:00.000Z","error":"Couldn't update the calendar: the calendar address returned 404 not found","events":[]}"#
        let read = try JSONDecoder().decode(CalendarCache.self, from: Data(older.utf8))
        #expect(read.error == "the calendar address returned 404 not found" && read.failure == "Couldn't update the calendar: the calendar address returned 404 not found")
        // As it's written now, it reads back as it was.
        #expect(try JSONDecoder().decode(CalendarCache.self, from: Data(try encodeJSON(failed).utf8)) == failed)
    }

    /// An event's times are read from the cache file's text once, when it's read or made, and follow
    /// the text when it changes; the cache file keeps only the text.
    @Test func datesReadOnce() throws {
        let json = #"{"id":"e@2026-11-10T10:00:00.000Z","title":"Sync","start":"2026-11-10T10:00:00.000Z","end":"2026-11-10T10:30:00.000Z","allDay":false,"attendees":[]}"#
        var event = try JSONDecoder().decode(CalendarEvent.self, from: Data(json.utf8))
        #expect(event.startDate == parseISO("2026-11-10T10:00:00Z") && event.endDate == parseISO("2026-11-10T10:30:00Z"))
        event.start = "2026-11-10T09:00:00.000Z"
        #expect(event.startDate == parseISO("2026-11-10T09:00:00Z"))
        let saved = try encodeJSON(event)
        #expect(!saved.contains("startDate") && !saved.contains("endDate") && saved.contains("2026-11-10T09:00:00.000Z"))
        #expect(try JSONDecoder().decode(CalendarEvent.self, from: Data(saved.utf8)) == event)
    }

    /// Why a fetch failed, said plainly from what the connection reported; each failure in a row
    /// counts towards the wait before the next try, and one that works starts the count again.
    @Test func whyAFetchFailed() async throws {
        #expect(fetchFailure(.notConnectedToInternet) == "this Mac isn’t connected to the internet")
        #expect(fetchFailure(.cannotFindHost) == "the calendar’s server couldn’t be found")
        #expect(fetchFailure(.serverCertificateUntrusted) == "a secure connection to the calendar’s server couldn’t be made")
        #expect(fetchFailure(.timedOut) == "the calendar took too long to answer")
        #expect(fetchFailure(.badServerResponse) == "Oatcake couldn’t reach the calendar" && fetchFailure(nil) == "Oatcake couldn’t reach the calendar")
        // Nothing listens on port 1 of this Mac.
        let first = await fetchCalendar("http://127.0.0.1:1/calendar.ics", previous: CalendarCache(updatedAt: "2026-11-10T08:00:00Z"))
        #expect(first.error == "the calendar’s server didn’t answer" && first.failures == 1 && first.updatedAt == "2026-11-10T08:00:00Z")
        let second = await fetchCalendar("http://127.0.0.1:1/calendar.ics", previous: first)
        #expect(second.failures == 2)
    }

    /// A server that sends a byte now and then holds a fetch only up to its time limit; then the fetch
    /// fails as one that waited too long for a byte does, and counts towards the wait before the next.
    @Test func fetchTimeLimit() async throws {
        let feed = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:slow\nDTSTART:20261110T100000Z\nSUMMARY:Slow call\nEND:VEVENT\nEND:VCALENDAR\n"
        // About three seconds for the whole feed, and never more than a few hundredths of one between bytes.
        let server = try await StandIn { _ in .init(body: Data(feed.utf8), trickle: 0.03) }
        let slow = await fetchCalendar(server.address + "/calendar.ics", previous: CalendarCache(updatedAt: "2026-11-10T08:00:00Z"), timeLimit: 1)
        #expect(slow.error == "the calendar took too long to answer" && slow.failures == 1 && slow.updatedAt == "2026-11-10T08:00:00Z")
        // Given long enough, the same feed is read.
        let patient = await fetchCalendar(server.address + "/calendar.ics", previous: slow, timeLimit: 60)
        #expect(patient.error == nil && patient.failures == nil && patient.updatedAt != slow.updatedAt)
    }

    /// A feed is read up to a limit, so a server that sends without end doesn't fill the memory.
    @Test func feedSizeLimit() async throws {
        func bytes(_ count: Int) -> AsyncStream<UInt8> {
            AsyncStream { continuation in
                for _ in 0..<count { continuation.yield(65) }
                continuation.finish()
            }
        }
        #expect(try await readCalendar(bytes(100), limit: 100).count == 100)
        await #expect(throws: OatcakeError("the calendar is too large to read")) { try await readCalendar(bytes(101), limit: 100) }
        await #expect(throws: OatcakeError.self) { try await readCalendar(bytes(0), limit: 100, expected: 101) }
    }

    /// Components are read only so deep inside one another (componentDepthLimit), so a small feed of
    /// BEGIN lines can't build a tree too deep to free (which ended the app), and an END that closes
    /// nothing has only that many to be looked for in. (The feeds are written here: no calendar
    /// sends them.)
    @Test func componentsNestedTooDeep() async throws {
        func nested(_ levels: Int) -> String {
            "BEGIN:VCALENDAR\n" + String(repeating: "BEGIN:X-INNER\n", count: levels - 1) + String(repeating: "END:X-INNER\n", count: levels - 1) + "END:VCALENDAR\n"
        }
        #expect(parseICal(nested(componentDepthLimit)).closed)
        // One deeper, and the reading stops with the calendar still open: not a whole feed.
        #expect(!parseICal(nested(componentDepthLimit + 1)).closed)

        // Through a fetch, as the app reads a feed, and far deeper than ended it: 50,000 components
        // in 450 KB, each inside the one before.
        let deep = "BEGIN:VCALENDAR\n" + String(repeating: "BEGIN:A\n", count: 50_000) + "END:VCALENDAR\n"
        let server = try await StandIn { _ in .init(body: Data(deep.utf8)) }
        let refused = await fetchCalendar(server.address + "/calendar.ics", previous: CalendarCache(updatedAt: "2026-11-10T08:00:00Z"))
        #expect(refused.error == "the address didn’t return a complete iCal feed" && refused.updatedAt == "2026-11-10T08:00:00Z")

        // Each END here closes nothing, and was looked for among every component opened before it,
        // so twice the feed took four times as long. Now either size is read just as far, and no further.
        for pairs in [16_000, 32_000] {
            let calendar = parseICal("BEGIN:VCALENDAR\n" + String(repeating: "BEGIN:A\nEND:Z\n", count: pairs) + "END:VCALENDAR\n")
            var depth = 1, innermost = calendar
            while let inner = innermost.children.last { (depth, innermost) = (depth + 1, inner) }
            #expect(!calendar.closed && depth == componentDepthLimit)
        }
    }

    /// A long line is folded where its bytes reach 75 (RFC 5545), which can fall inside a character:
    /// between the two bytes of "é", or after the first of the three of "–". The lines are joined
    /// before they're read as text, so neither half reads as "�".
    @Test func foldInsideACharacter() async throws {
        let start = isoString(Date().addingTimeInterval(3600)).prefix(19).replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: "") + "Z"
        var feed = Data("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:cafe\r\nDTSTART:\(start)\r\nDURATION:PT30M\r\nSUMMARY:Caf".utf8)
        feed.append(contentsOf: [0xC3, 0x0D, 0x0A, 0x20, 0xA9])
        feed.append(contentsOf: Data(" with Jane Doe ".utf8))
        feed.append(contentsOf: [0xE2, 0x0D, 0x0A, 0x09, 0x80, 0x93])
        feed.append(contentsOf: Data(" John Smith\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n".utf8))
        let body = feed
        let server = try await StandIn { _ in .init(body: body) }
        let fetched = await fetchCalendar(server.address + "/calendar.ics", previous: CalendarCache())
        #expect(fetched.error == nil)
        #expect(fetched.events.map(\.title) == ["Café with Jane Doe – John Smith"])
    }

    /// A feed gives a limited number of events, however few bytes make them. One that gives more is
    /// refused as a fetch that failed is, keeping the events it gave before, where it used to fill
    /// the cache file with them. (The feeds are written here: no calendar sends them.)
    @Test func feedEventLimit() async throws {
        // Ten meetings that each repeat every minute: 200,000 events in the window, from a kilobyte.
        let everyMinute = "BEGIN:VCALENDAR\n"
            + (0..<10).map { "BEGIN:VEVENT\nUID:\($0)\nDTSTART:20260101T000000Z\nRRULE:FREQ=MINUTELY\nSUMMARY:Standup\nEND:VEVENT\n" }.joined() + "END:VCALENDAR\n"
        let window = calendarWindow(around: Date())
        // Reading stops at one event more than the limit, which is how a feed over it is told from one at it.
        #expect(parseCalendar(parseICal(everyMinute), from: window.start, to: window.end, limit: 100).count == 101)

        // One meeting that started an hour ago and repeats every minute, `times` times in all.
        let start = isoString(Date().addingTimeInterval(-3600)).prefix(19).replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: "") + "Z"
        func repeated(_ times: Int) -> String {
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:repeated\nDTSTART:\(start)\nRRULE:FREQ=MINUTELY;COUNT=\(times)\nSUMMARY:Standup\nEND:VEVENT\nEND:VCALENDAR\n"
        }
        let feeds = ["/at-the-limit.ics": repeated(calendarEventLimit), "/one-over.ics": repeated(calendarEventLimit + 1)]
        let server = try await StandIn { request in .init(body: Data((feeds[request.path] ?? "").utf8)) }
        let whole = await fetchCalendar(server.address + "/at-the-limit.ics", previous: CalendarCache())
        #expect(whole.error == nil && whole.events.count == calendarEventLimit)
        let refused = await fetchCalendar(server.address + "/one-over.ics", previous: whole)
        #expect(refused.error == "the calendar has too many events to read" && refused.failures == 1)
        #expect(refused.events == whole.events && refused.updatedAt == whole.updatedAt)
    }

    /// Feeds that RFC 5545 allows, or that break its rules, and that the reader got wrong. Whether
    /// Google's or Outlook's feeds send them isn't known; each is written here to RFC 5545's shape.
    @Test func casesFeedsMaySend() {
        let november = (from: "2026-11-01T00:00:00Z", to: "2026-12-01T00:00:00Z")
        func ics(_ events: [String]...) -> String {
            (["BEGIN:VCALENDAR"] + events.flatMap { ["BEGIN:VEVENT"] + $0 + ["END:VEVENT"] } + ["END:VCALENDAR"]).joined(separator: "\n")
        }
        func events(_ text: String, from: String = november.from, to: String = november.to) -> [CalendarEvent] {
            parseCalendar(text, from: parseISO(from)!, to: parseISO(to)!)
        }
        let weekly = ["UID:w", "SUMMARY:Weekly", "DTSTART:20261102T100000Z", "DTEND:20261102T103000Z", "RRULE:FREQ=WEEKLY;COUNT=3"]

        // Events with no UID are each kept, under the same ID at every fetch.
        let noUID = ics(["SUMMARY:First", "DTSTART:20261110T100000Z", "DTEND:20261110T103000Z"],
                        ["SUMMARY:Second", "DTSTART:20261110T110000Z", "DTEND:20261110T113000Z"])
        #expect(events(noUID).map(\.title) == ["First", "Second"])
        #expect(events(noUID).map(\.id) == events(noUID).map(\.id) && Set(events(noUID).map(\.id)).count == 2)

        // A changed occurrence whose RECURRENCE-ID can't be read is left out, not taken for the series.
        let unreadable = ics(weekly, ["UID:w", "RECURRENCE-ID:soon", "SUMMARY:Changed", "DTSTART:20261109T150000Z", "DTEND:20261109T153000Z"])
        #expect(events(unreadable).map(\.start) == ["2026-11-02T10:00:00.000Z", "2026-11-09T10:00:00.000Z", "2026-11-16T10:00:00.000Z"])

        // A change to one occurrence and every one after it moves those after it too.
        let onwards = ics(weekly, ["UID:w", "RECURRENCE-ID;RANGE=THISANDFUTURE:20261109T100000Z", "SUMMARY:Weekly, later",
                                   "DTSTART:20261109T110000Z", "DTEND:20261109T113000Z"])
        #expect(events(onwards).map(\.start) == ["2026-11-02T10:00:00.000Z", "2026-11-09T11:00:00.000Z", "2026-11-16T11:00:00.000Z"])
        #expect(events(onwards).map(\.title) == ["Weekly", "Weekly, later", "Weekly, later"])

        // A changed copy of an event that doesn't recur takes its place.
        let moved = ics(["UID:once", "SUMMARY:Once", "DTSTART:20261110T100000Z", "DTEND:20261110T103000Z"],
                        ["UID:once", "RECURRENCE-ID:20261110T100000Z", "SUMMARY:Once, later", "DTSTART:20261110T150000Z", "DTEND:20261110T153000Z"])
        #expect(events(moved).map(\.start) == ["2026-11-10T15:00:00.000Z"] && events(moved).first?.seriesId == nil)

        // Hourly and finer.
        #expect(starts(feed("DTSTART:20261110T090000Z", "DTEND:20261110T091500Z", "RRULE:FREQ=HOURLY;INTERVAL=2;COUNT=3"), from: november.from, to: november.to)
            == ["2026-11-10T09:00:00.000Z", "2026-11-10T11:00:00.000Z", "2026-11-10T13:00:00.000Z"])
        #expect(starts(feed("DTSTART:20261110T090000Z", "RRULE:FREQ=MINUTELY;INTERVAL=30;COUNT=3"), from: november.from, to: november.to)
            == ["2026-11-10T09:00:00.000Z", "2026-11-10T09:30:00.000Z", "2026-11-10T10:00:00.000Z"])
        // Ones with no end that began long before the window (more steps ago than the expansion takes
        // from DTSTART): every seventh hour since 2000 (the one at 22:00 is still going at 01:00), every
        // sixth on Tuesdays only, and every seventh minute since January.
        #expect(starts(feed("DTSTART:20000101T000000Z", "DTEND:20000101T040000Z", "RRULE:FREQ=HOURLY;INTERVAL=7"), from: "2026-11-10T01:00:00Z", to: "2026-11-10T13:00:00Z")
            == ["2026-11-09T22:00:00.000Z", "2026-11-10T05:00:00.000Z", "2026-11-10T12:00:00.000Z"])
        #expect(starts(feed("DTSTART:20000101T000000Z", "RRULE:FREQ=HOURLY;INTERVAL=6;BYDAY=TU"), from: "2026-11-09T00:00:00Z", to: "2026-11-12T00:00:00Z")
            == ["2026-11-10T00:00:00.000Z", "2026-11-10T06:00:00.000Z", "2026-11-10T12:00:00.000Z", "2026-11-10T18:00:00.000Z"])
        #expect(starts(feed("DTSTART:20260101T000000Z", "RRULE:FREQ=MINUTELY;INTERVAL=7"), from: "2026-11-10T10:00:00Z", to: "2026-11-10T10:30:00Z")
            == ["2026-11-10T10:05:00.000Z", "2026-11-10T10:12:00.000Z", "2026-11-10T10:19:00.000Z", "2026-11-10T10:26:00.000Z"])

        // RFC 5545's own example (section 3.8.5.3): every 20th Monday of the year.
        #expect(starts(feed("DTSTART;TZID=America/New_York:19970519T090000", "RRULE:FREQ=YEARLY;BYDAY=20MO"), from: "1997-01-01T00:00:00Z", to: "2000-01-01T00:00:00Z")
            == ["1997-05-19T13:00:00.000Z", "1998-05-18T13:00:00.000Z", "1999-05-17T13:00:00.000Z"])

        // A day taken out as midnight in the series' zone takes out that day's 10:00.
        #expect(starts(feed("DTSTART;TZID=America/New_York:20261102T100000", "RRULE:FREQ=DAILY;COUNT=4", "EXDATE;TZID=America/New_York:20261103T000000"),
                       from: november.from, to: november.to)
            == ["2026-11-02T15:00:00.000Z", "2026-11-04T15:00:00.000Z", "2026-11-05T15:00:00.000Z"])

        // Every day of an all-day series ends at midnight, the days the clocks change on included
        // (25 October in Europe, 1 November in America; a Mac in a zone without them sees 24 hours each day).
        let days = events(feed("DTSTART;VALUE=DATE:20261020", "DTEND;VALUE=DATE:20261021", "RRULE:FREQ=DAILY;COUNT=20"), from: "2026-10-19T00:00:00Z")
        #expect(days.count == 20)
        #expect(days.allSatisfy { gregorian.date(byAdding: .day, value: 1, to: $0.startDate) == $0.endDate })
    }

    /// A daily, weekly, monthly or yearly rule with no COUNT starts near the window rather than at its
    /// first date, and gives the same occurrences as walking it from there: each frequency, with and
    /// without INTERVAL, COUNT, UNTIL and BY parts, started years back, at times and in zones whose
    /// clocks change in one of the windows, with days taken out, dates added and occurrences changed.
    /// (Hourly and finer rules started near the window already: walked from a first date years back,
    /// they run out of periods before it. The two here began weeks before.)
    @Test func startingNearTheWindowGivesTheSameOccurrences() throws {
        let rules = [
            "FREQ=DAILY", "FREQ=DAILY;INTERVAL=3", "FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR", "FREQ=DAILY;INTERVAL=2;BYMONTH=3,10",
            "FREQ=DAILY;COUNT=3000", "FREQ=DAILY;UNTIL=20200101T000000Z", "FREQ=DAILY;UNTIL=20261030",
            "FREQ=WEEKLY", "FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,TH", "FREQ=WEEKLY;INTERVAL=3;BYDAY=MO,WE,SU;WKST=SU", "FREQ=WEEKLY;INTERVAL=2;WKST=SU",
            "FREQ=WEEKLY;COUNT=500", "FREQ=WEEKLY;BYDAY=SA,SU;UNTIL=20261028T000000Z", "FREQ=WEEKLY;UNTIL=20230601T000000Z", "FREQ=WEEKLY;BYMONTH=10",
            "FREQ=MONTHLY", "FREQ=MONTHLY;INTERVAL=5", "FREQ=MONTHLY;BYMONTHDAY=15,-1", "FREQ=MONTHLY;BYMONTHDAY=31", "FREQ=MONTHLY;BYDAY=2TU",
            "FREQ=MONTHLY;INTERVAL=7;BYDAY=-1FR", "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1", "FREQ=MONTHLY;BYDAY=SA,SU;BYSETPOS=1,-1;COUNT=150",
            "FREQ=MONTHLY;UNTIL=20190101T000000Z",
            "FREQ=YEARLY", "FREQ=YEARLY;INTERVAL=3;BYMONTH=3,10", "FREQ=YEARLY;BYMONTH=3,10;BYDAY=-1SU", "FREQ=YEARLY;BYDAY=43TH",
            "FREQ=YEARLY;BYMONTH=10;BYMONTHDAY=25,26,27", "FREQ=YEARLY;BYMONTH=3;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1", "FREQ=YEARLY;COUNT=20",
            "FREQ=YEARLY;UNTIL=20201231",
            "FREQ=YEARLY;INTERVAL=2;BYWEEKNO=1,13,43,53;BYDAY=MO,TH", "FREQ=YEARLY;BYWEEKNO=44", "FREQ=YEARLY;BYYEARDAY=65,-70", "FREQ=DAILY;BYHOUR=1,2,16;BYMINUTE=0,30",
            "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU;BYHOUR=2,3", "FREQ=MONTHLY;BYDAY=FR,SA,SU;BYMONTHDAY=25,26,27,28;BYHOUR=9,17;BYSETPOS=-1", "FREQ=YEARLY;BYMONTHDAY=28;BYDAY=SA,WE",
        ]
        // (zone parameter, suffix): New York, London and Sydney change their clocks in these windows; then UTC, and no zone.
        let zones = [(";TZID=America/New_York", ""), (";TZID=Europe/London", ""), (";TZID=Australia/Sydney", ""), ("", "Z"), ("", "")]
        var series = rules.enumerated().map { i, rule -> [String] in
            let day = String(format: "%04d%02d%02d", 2014 + i * 5 % 12, 1 + i * 7 % 12, 1 + i * 11 % 28)
            // Some at 01:30 and 02:30, the hours a clock change skips or repeats; every sixth all day.
            let (zone, suffix) = zones[i % zones.count]
            let start = i % 6 == 5 ? ["DTSTART;VALUE=DATE:\(day)", "DURATION:P1D"]
                : ["DTSTART\(zone):\(day)T\(["09", "01", "02", "23"][i % 4])3000\(suffix)", "DURATION:PT45M"]
            return ["UID:rule-\(i)", "SUMMARY:Planning \(i)"] + start + ["RRULE:\(rule)"]
        }
        series += [
            // Thursdays at 10:00 in London since 2018: one taken out, a date added, one moved into the window
            // from four weeks before it, one moved out of it, one moved in from after it, and one cancelled.
            ["UID:changed", "SUMMARY:Weekly sync", "DTSTART;TZID=Europe/London:20180104T100000", "DURATION:PT1H", "RRULE:FREQ=WEEKLY",
             "EXDATE;TZID=Europe/London:20261029T100000", "RDATE;TZID=Europe/London:20261103T150000"],
            ["UID:changed", "RECURRENCE-ID;TZID=Europe/London:20260924T100000", "SUMMARY:Weekly sync, moved in", "DTSTART;TZID=Europe/London:20261027T140000", "DURATION:PT1H"],
            ["UID:changed", "RECURRENCE-ID;TZID=Europe/London:20261022T100000", "SUMMARY:Weekly sync, moved out", "DTSTART;TZID=Europe/London:20261211T100000", "DURATION:PT1H"],
            ["UID:changed", "RECURRENCE-ID;TZID=Europe/London:20261210T100000", "SUMMARY:Weekly sync, brought forward", "DTSTART;TZID=Europe/London:20261030T090000", "DURATION:PT1H"],
            ["UID:changed", "RECURRENCE-ID;TZID=Europe/London:20261105T100000", "SUMMARY:Weekly sync", "STATUS:CANCELLED", "DTSTART;TZID=Europe/London:20261105T100000", "DURATION:PT1H"],
            // Every day at 9:00 in New York since 2019, ten days and two hours later from 2023 on.
            ["UID:onwards", "SUMMARY:Standup", "DTSTART;TZID=America/New_York:20190501T090000", "DURATION:PT30M", "RRULE:FREQ=DAILY"],
            ["UID:onwards", "RECURRENCE-ID;RANGE=THISANDFUTURE;TZID=America/New_York:20230101T090000", "SUMMARY:Standup, later",
             "DTSTART;TZID=America/New_York:20230111T110000", "DURATION:PT1H"],
            // Weekdays in Sydney since 2016, with a day taken out as a day and another as midnight.
            ["UID:days-out", "SUMMARY:Check-in", "DTSTART;TZID=Australia/Sydney:20160104T083000", "DURATION:PT15M", "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR",
             "EXDATE;VALUE=DATE:20261023", "EXDATE;TZID=Australia/Sydney:20261027T000000"],
            // Counted from the first date: Thursdays from 2016 whose 525th is 22 October, and days from 2014 that ended in 2016.
            ["UID:count-ends", "SUMMARY:Review", "DTSTART;TZID=Europe/London:20161006T160000", "DURATION:PT1H", "RRULE:FREQ=WEEKLY;COUNT=525"],
            ["UID:count-ended", "SUMMARY:Review", "DTSTART;TZID=America/New_York:20140102T160000", "DURATION:PT1H", "RRULE:FREQ=DAILY;COUNT=1000"],
            ["UID:hourly", "SUMMARY:Rota", "DTSTART:20260901T000000Z", "DURATION:PT20M", "RRULE:FREQ=HOURLY;INTERVAL=5"],
            ["UID:hourly-until", "SUMMARY:Rota", "DTSTART;TZID=Europe/London:20260915T013000", "DURATION:PT20M", "RRULE:FREQ=HOURLY;INTERVAL=7;UNTIL=20261025T000000Z"],
        ]
        let feed = parseICal((["BEGIN:VCALENDAR"] + series.flatMap { ["BEGIN:VEVENT"] + $0 + ["END:VEVENT"] } + ["END:VCALENDAR"]).joined(separator: "\n"))
        // In the order they're listed in, which for events starting together depends on the order they were read in.
        func sorted(_ events: [CalendarEvent]) -> [CalendarEvent] { events.sorted { ($0.start, $0.id, $0.end) < ($1.start, $1.id, $1.end) } }
        var compared = 0
        // The clocks change on 8 March and 1 November in New York, 29 March and 25 October in London,
        // and 5 April and 4 October in Sydney.
        for now in ["2026-03-06T12:00:00Z", "2026-03-27T12:00:00Z", "2026-10-02T12:00:00Z", "2026-10-22T12:00:00Z"] {
            let window = calendarWindow(around: try #require(parseISO(now)))
            let walked = sorted(parseCalendar(feed, from: window.start, to: window.end, fromFirstDate: true))
            #expect(sorted(parseCalendar(feed, from: window.start, to: window.end)) == walked, "around \(now)")
            compared += walked.count
        }
        #expect(compared > 400)

        // Started near the window: a daily rule from ten years back gives the window's days and a couple
        // more, rather than 3,650; one that ended years ago gives none.
        let start = try #require(parseICalTime("20161208T093000", tzid: "Europe/London", valueType: nil, aliases: [:]))
        let window = calendarWindow(around: try #require(parseISO("2026-12-08T12:00:00Z")))
        let daily = try #require(RecurrenceRule("FREQ=DAILY", aliases: [:]))
        #expect(daily.occurrences(start: start, from: window.start, until: window.end).count < 20)
        #expect(daily.occurrences(start: start, until: window.end).count > 3600)
        #expect(try #require(RecurrenceRule("FREQ=DAILY;UNTIL=20200101T000000Z", aliases: [:])).occurrences(start: start, from: window.start, until: window.end).isEmpty)
        // A list longer than any rule needs is cut short: a Tuesday after a thousand Mondays isn't reached.
        let long = try #require(RecurrenceRule("FREQ=WEEKLY;BYDAY=" + Array(repeating: "MO", count: 1000).joined(separator: ",") + ",TU", aliases: [:]))
        #expect(long.byDay.count == 1000 && long.byDay.allSatisfy { $0 == (0, 2) })
        // An hourly rota since 2022, with an hour of 2023 moved into the window: that one is added by
        // itself. Walked from, its 34,000 hours would run out before the window, and the rota with them.
        let rota = parseICal((["BEGIN:VCALENDAR", "BEGIN:VEVENT", "UID:rota", "SUMMARY:Rota", "DTSTART:20220101T000000Z", "DURATION:PT20M", "RRULE:FREQ=HOURLY", "END:VEVENT",
                               "BEGIN:VEVENT", "UID:rota", "RECURRENCE-ID:20230101T000000Z", "SUMMARY:Rota, moved in", "DTSTART:20261208T121500Z", "DURATION:PT20M", "END:VEVENT",
                               "END:VCALENDAR"]).joined(separator: "\n"))
        let found = parseCalendar(rota, from: window.start, to: window.end)
        #expect(found.filter { $0.title == "Rota" }.count > 24 && found.filter { $0.title == "Rota, moved in" }.count == 1)
    }

    /// Reminders: each call once for each of its times, one reminder when several have come at once,
    /// none for the call being recorded, and none again after Oatcake is opened again.
    @Test func callReminders() throws {
        func event(_ id: String, _ start: String, allDay: Bool = false) -> CalendarEvent {
            CalendarEvent(id: id, title: id, start: start, end: "2026-11-18T11:00:00.000Z", allDay: allDay, attendees: [])
        }
        let call = event("Weekly sync", "2026-11-18T10:00:00.000Z"), offsite = event("Offsite", "2026-11-18T00:00:00.000Z", allDay: true)
        let recorded = event("Being recorded", "2026-11-18T10:00:00.000Z")
        let events = [offsite, call, recorded]
        func at(_ time: String) -> Date { parseISO("2026-11-18T\(time)Z")! }
        var sent = SentReminders()
        let due = { (sent: inout SentReminders, time: String) in sent.due(events, minutes: [5, 1], at: at(time), recording: recorded.id).map(\.id) }
        #expect(due(&sent, "09:54:00").isEmpty)
        #expect(due(&sent, "09:55:00") == ["Weekly sync"] && due(&sent, "09:56:00").isEmpty)
        #expect(due(&sent, "09:59:00") == ["Weekly sync"] && due(&sent, "09:59:30").isEmpty && due(&sent, "10:00:30").isEmpty)

        // Opened a minute before: one reminder for both times, and none after it.
        var late = SentReminders()
        #expect(due(&late, "09:59:10") == ["Weekly sync"] && due(&late, "09:59:40").isEmpty)
        // Too late to remind: more than a minute after it started.
        var later = SentReminders()
        #expect(due(&later, "10:01:10").isEmpty)

        // Kept in a file, so opening Oatcake again doesn't remind again.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-reminders-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var first = SentReminders()
        #expect(due(&first, "09:56:00") == ["Weekly sync"])
        try first.save(to: file)
        var reopened = SentReminders.load(file)
        #expect(reopened == first && due(&reopened, "09:57:00").isEmpty && due(&reopened, "09:59:00") == ["Weekly sync"])

        // Older settings without the times have the one reminder they had, 5 minutes before.
        #expect(try JSONDecoder().decode(Config.self, from: Data("{}".utf8)).reminderMinutes == [5])
    }
}
