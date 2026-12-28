import Foundation
@testable import OatcakeCore
import Testing

/// Recurrence rules against RFC 5545: its own examples (section 3.8.5.3), and what each part of a
/// rule does to each frequency (the table in section 3.3.10). Feeds are written here, to the RFC's shape.
@Suite struct RecurrenceTests {
    private func feed(_ lines: [String]) -> String {
        (["BEGIN:VCALENDAR", "BEGIN:VEVENT", "UID:e", "SUMMARY:Sync"] + lines + ["END:VEVENT", "END:VCALENDAR"]).joined(separator: "\n")
    }

    /// The occurrences of a rule from `start` ("19970902T090000") up to `to` ("1998-01-01"), in New York
    /// time as the RFC lists them: "1997-09-02 09:00".
    private func newYork(_ start: String, _ lines: String..., to: String, from: String = "1996-01-01") -> [String] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "America/New_York")
        format.dateFormat = "yyyy-MM-dd HH:mm"
        return parseCalendar(feed(["DTSTART;TZID=America/New_York:\(start)"] + lines),
                             from: format.date(from: from + " 00:00")!, to: format.date(from: to + " 00:00")!).map { format.string(from: $0.startDate) }
    }

    /// "1997-09 2,16-18; 1997-10 1" as days, each at 9:00.
    private func days(_ months: String) -> [String] {
        months.split(separator: ";").flatMap { month -> [String] in
            let parts = month.split(separator: " ")
            return parts[1].split(separator: ",").flatMap { item -> [String] in
                let ends = item.split(separator: "-").map { Int($0)! }
                return (ends.first!...ends.last!).map { parts[0] + String(format: "-%02d 09:00", $0) }
            }
        }
    }

    /// Every example of the RFC's section 3.8.5.3, in its order, but the two whose rules only differ in
    /// how the same occurrences end. One is not as the RFC prints it (below).
    @Test func theStandardsOwnExamples() {
        #expect(newYork("19970902T090000", "RRULE:FREQ=DAILY;COUNT=10", to: "1998-01-01") == days("1997-09 2-11"))
        #expect(newYork("19970902T090000", "RRULE:FREQ=DAILY;UNTIL=19971224T000000Z", to: "1998-01-01")
            == days("1997-09 2-30; 1997-10 1-31; 1997-11 1-30; 1997-12 1-23"))
        #expect(newYork("19970902T090000", "RRULE:FREQ=DAILY;INTERVAL=2", to: "1997-10-11") == days("1997-09 2,4,6,8,10,12,14,16,18,20,22,24,26,28,30; 1997-10 2,4,6,8,10"))
        #expect(newYork("19970902T090000", "RRULE:FREQ=DAILY;INTERVAL=10;COUNT=5", to: "1998-01-01") == days("1997-09 2,12,22; 1997-10 2,12"))
        let januaries = days("1998-01 1-31; 1999-01 1-31; 2000-01 1-31")
        #expect(newYork("19980101T090000", "RRULE:FREQ=YEARLY;UNTIL=20000131T140000Z;BYMONTH=1;BYDAY=SU,MO,TU,WE,TH,FR,SA", to: "2002-01-01") == januaries)
        #expect(newYork("19980101T090000", "RRULE:FREQ=DAILY;UNTIL=20000131T140000Z;BYMONTH=1", to: "2002-01-01") == januaries)
        #expect(newYork("19970902T090000", "RRULE:FREQ=WEEKLY;COUNT=10", to: "1999-01-01") == days("1997-09 2,9,16,23,30; 1997-10 7,14,21,28; 1997-11 4"))
        #expect(newYork("19970902T090000", "RRULE:FREQ=WEEKLY;INTERVAL=2;WKST=SU", to: "1998-02-18")
            == days("1997-09 2,16,30; 1997-10 14,28; 1997-11 11,25; 1997-12 9,23; 1998-01 6,20; 1998-02 3,17"))
        let fiveWeeks = days("1997-09 2,4,9,11,16,18,23,25,30; 1997-10 2")
        #expect(newYork("19970902T090000", "RRULE:FREQ=WEEKLY;UNTIL=19971007T000000Z;WKST=SU;BYDAY=TU,TH", to: "1998-01-01") == fiveWeeks)
        #expect(newYork("19970902T090000", "RRULE:FREQ=WEEKLY;COUNT=10;WKST=SU;BYDAY=TU,TH", to: "1998-01-01") == fiveWeeks)
        #expect(newYork("19970901T090000", "RRULE:FREQ=WEEKLY;INTERVAL=2;UNTIL=19971224T000000Z;WKST=SU;BYDAY=MO,WE,FR", to: "1998-02-01")
            == days("1997-09 1,3,5,15,17,19,29; 1997-10 1,3,13,15,17,27,29,31; 1997-11 10,12,14,24,26,28; 1997-12 8,10,12,22"))
        #expect(newYork("19970902T090000", "RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=8;WKST=SU;BYDAY=TU,TH", to: "1998-02-01") == days("1997-09 2,4,16,18,30; 1997-10 2,14,16"))
        #expect(newYork("19970905T090000", "RRULE:FREQ=MONTHLY;COUNT=10;BYDAY=1FR", to: "1999-01-01")
            == days("1997-09 5; 1997-10 3; 1997-11 7; 1997-12 5; 1998-01 2; 1998-02 6; 1998-03 6; 1998-04 3; 1998-05 1; 1998-06 5"))
        #expect(newYork("19970905T090000", "RRULE:FREQ=MONTHLY;UNTIL=19971224T000000Z;BYDAY=1FR", to: "1999-01-01") == days("1997-09 5; 1997-10 3; 1997-11 7; 1997-12 5"))
        #expect(newYork("19970907T090000", "RRULE:FREQ=MONTHLY;INTERVAL=2;COUNT=10;BYDAY=1SU,-1SU", to: "1999-01-01")
            == days("1997-09 7,28; 1997-11 2,30; 1998-01 4,25; 1998-03 1,29; 1998-05 3,31"))
        #expect(newYork("19970922T090000", "RRULE:FREQ=MONTHLY;COUNT=6;BYDAY=-2MO", to: "1999-01-01") == days("1997-09 22; 1997-10 20; 1997-11 17; 1997-12 22; 1998-01 19; 1998-02 16"))
        #expect(newYork("19970928T090000", "RRULE:FREQ=MONTHLY;BYMONTHDAY=-3", to: "1998-03-01") == days("1997-09 28; 1997-10 29; 1997-11 28; 1997-12 29; 1998-01 29; 1998-02 26"))
        #expect(newYork("19970902T090000", "RRULE:FREQ=MONTHLY;COUNT=10;BYMONTHDAY=2,15", to: "1999-01-01")
            == days("1997-09 2,15; 1997-10 2,15; 1997-11 2,15; 1997-12 2,15; 1998-01 2,15"))
        #expect(newYork("19970930T090000", "RRULE:FREQ=MONTHLY;COUNT=10;BYMONTHDAY=1,-1", to: "1999-01-01")
            == days("1997-09 30; 1997-10 1,31; 1997-11 1,30; 1997-12 1,31; 1998-01 1,31; 1998-02 1"))
        #expect(newYork("19970910T090000", "RRULE:FREQ=MONTHLY;INTERVAL=18;COUNT=10;BYMONTHDAY=10,11,12,13,14,15", to: "2001-01-01") == days("1997-09 10-15; 1999-03 10-13"))
        #expect(newYork("19970902T090000", "RRULE:FREQ=MONTHLY;INTERVAL=2;BYDAY=TU", to: "1998-04-01")
            == days("1997-09 2,9,16,23,30; 1997-11 4,11,18,25; 1998-01 6,13,20,27; 1998-03 3,10,17,24,31"))
        #expect(newYork("19970610T090000", "RRULE:FREQ=YEARLY;COUNT=10;BYMONTH=6,7", to: "2005-01-01")
            == (1997...2001).flatMap { days("\($0)-06 10; \($0)-07 10") })
        #expect(newYork("19970310T090000", "RRULE:FREQ=YEARLY;INTERVAL=2;COUNT=10;BYMONTH=1,2,3", to: "2005-01-01")
            == days("1997-03 10") + [1999, 2001, 2003].flatMap { days("\($0)-01 10; \($0)-02 10; \($0)-03 10") })
        #expect(newYork("19970101T090000", "RRULE:FREQ=YEARLY;INTERVAL=3;COUNT=10;BYYEARDAY=1,100,200", to: "2010-01-01")
            == days("1997-01 1; 1997-04 10; 1997-07 19; 2000-01 1; 2000-04 9; 2000-07 18; 2003-01 1; 2003-04 10; 2003-07 19; 2006-01 1"))
        #expect(newYork("19970519T090000", "RRULE:FREQ=YEARLY;BYDAY=20MO", to: "2000-01-01") == days("1997-05 19; 1998-05 18; 1999-05 17"))
        #expect(newYork("19970512T090000", "RRULE:FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO", to: "2000-01-01") == days("1997-05 12; 1998-05 11; 1999-05 17"))
        #expect(newYork("19970313T090000", "RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=TH", to: "2000-01-01") == days("1997-03 13,20,27; 1998-03 5,12,19,26; 1999-03 4,11,18,25"))
        #expect(newYork("19970605T090000", "RRULE:FREQ=YEARLY;BYDAY=TH;BYMONTH=6,7,8", to: "1999-01-01")
            == days("1997-06 5,12,19,26; 1997-07 3,10,17,24,31; 1997-08 7,14,21,28; 1998-06 4,11,18,25; 1998-07 2,9,16,23,30; 1998-08 6,13,20,27"))
        // Every Friday the 13th, and the first Saturday after the first Sunday of the month.
        #expect(newYork("19970902T090000", "EXDATE;TZID=America/New_York:19970902T090000", "RRULE:FREQ=MONTHLY;BYDAY=FR;BYMONTHDAY=13", to: "2001-01-01")
            == days("1998-02 13; 1998-03 13; 1998-11 13; 1999-08 13; 2000-10 13"))
        #expect(newYork("19970913T090000", "RRULE:FREQ=MONTHLY;BYDAY=SA;BYMONTHDAY=7,8,9,10,11,12,13", to: "1998-07-01")
            == days("1997-09 13; 1997-10 11; 1997-11 8; 1997-12 13; 1998-01 10; 1998-02 7; 1998-03 7; 1998-04 11; 1998-05 9; 1998-06 13"))
        // US presidential election day.
        #expect(newYork("19961105T090000", "RRULE:FREQ=YEARLY;INTERVAL=4;BYMONTH=11;BYDAY=TU;BYMONTHDAY=2,3,4,5,6,7,8", to: "2005-01-01")
            == days("1996-11 5; 2000-11 7; 2004-11 2"))
        #expect(newYork("19970904T090000", "RRULE:FREQ=MONTHLY;COUNT=3;BYDAY=TU,WE,TH;BYSETPOS=3", to: "1999-01-01") == days("1997-09 4; 1997-10 7; 1997-11 6"))
        #expect(newYork("19970929T090000", "RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-2", to: "1998-04-01")
            == days("1997-09 29; 1997-10 30; 1997-11 27; 1997-12 30; 1998-01 29; 1998-02 26; 1998-03 30"))
        // The RFC lists 15:00 too, but its UNTIL, 17:00 UTC, is 13:00 in New York: a slip in the example
        // (it means "to 5:00 PM"), not a rule to follow.
        #expect(newYork("19970902T090000", "RRULE:FREQ=HOURLY;INTERVAL=3;UNTIL=19970902T170000Z", to: "1998-01-01") == ["1997-09-02 09:00", "1997-09-02 12:00"])
        #expect(newYork("19970902T090000", "RRULE:FREQ=MINUTELY;INTERVAL=15;COUNT=6", to: "1998-01-01")
            == ["09:00", "09:15", "09:30", "09:45", "10:00", "10:15"].map { "1997-09-02 " + $0 })
        #expect(newYork("19970902T090000", "RRULE:FREQ=MINUTELY;INTERVAL=90;COUNT=4", to: "1998-01-01") == ["09:00", "10:30", "12:00", "13:30"].map { "1997-09-02 " + $0 })
        let everyTwentyMinutes = [2, 3].flatMap { day in (9...16).flatMap { hour in [0, 20, 40].map { String(format: "1997-09-%02d %02d:%02d", day, hour, $0) } } }
        #expect(newYork("19970902T090000", "RRULE:FREQ=DAILY;BYHOUR=9,10,11,12,13,14,15,16;BYMINUTE=0,20,40", to: "1997-09-04") == everyTwentyMinutes)
        #expect(newYork("19970902T090000", "RRULE:FREQ=MINUTELY;INTERVAL=20;BYHOUR=9,10,11,12,13,14,15,16", to: "1997-09-04") == everyTwentyMinutes)
        #expect(newYork("19970805T090000", "RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=MO", to: "1998-01-01") == days("1997-08 5,10,19,24"))
        #expect(newYork("19970805T090000", "RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=SU", to: "1998-01-01") == days("1997-08 5,17,19,31"))
        #expect(newYork("20070115T090000", "RRULE:FREQ=MONTHLY;BYMONTHDAY=15,30;COUNT=5", to: "2008-01-01") == days("2007-01 15,30; 2007-02 15; 2007-03 15,30"))
        // Section 3.3.10's worked example.
        #expect(newYork("19970105T083000", "RRULE:FREQ=YEARLY;INTERVAL=2;BYMONTH=1;BYDAY=SU;BYHOUR=8,9;BYMINUTE=30", to: "2000-01-01")
            == ["1997-01-05", "1997-01-12", "1997-01-19", "1997-01-26", "1999-01-03", "1999-01-10", "1999-01-17", "1999-01-24", "1999-01-31"].flatMap { [$0 + " 08:30", $0 + " 09:30"] })
    }

    /// What the RFC's table says and its examples don't show.
    @Test func eachPartOfARule() {
        // The 1st of every month, not only DTSTART's.
        #expect(newYork("19970101T090000", "RRULE:FREQ=YEARLY;BYMONTHDAY=1", to: "1998-01-01") == (1...12).map { String(format: "1997-%02d-01 09:00", $0) })
        // Days counted back from the end of the year, and of the month (as a limit on a daily rule).
        // The 366th day is only there in a leap year.
        #expect(newYork("19971231T090000", "RRULE:FREQ=YEARLY;BYYEARDAY=-1,-306", to: "1999-01-01") == days("1997-12 31; 1998-03 1; 1998-12 31"))
        #expect(newYork("19961231T090000", "RRULE:FREQ=YEARLY;BYYEARDAY=366", to: "2001-01-01") == days("1996-12 31; 2000-12 31"))
        #expect(newYork("19970930T090000", "RRULE:FREQ=DAILY;BYMONTHDAY=-1", to: "1998-01-01") == days("1997-09 30; 1997-10 31; 1997-11 30; 1997-12 31"))
        // A day of the year, or a day of the month, that also has to be a Friday.
        #expect(newYork("19970101T090000", "RRULE:FREQ=YEARLY;BYDAY=FR;BYYEARDAY=1,2,3", to: "2000-01-01") == days("1997-01 3; 1998-01 2; 1999-01 1"))
        #expect(newYork("19980213T090000", "RRULE:FREQ=YEARLY;BYDAY=FR;BYMONTHDAY=13", to: "2000-01-01") == days("1998-02 13; 1998-03 13; 1998-11 13; 1999-08 13"))
        // A week's day is DTSTART's when the rule doesn't say. Week 1 of 1998 starts on 29 December 1997,
        // and 1998 is the year with a week 53, which its last week is.
        #expect(newYork("19970514T090000", "RRULE:FREQ=YEARLY;BYWEEKNO=20", to: "2000-01-01") == days("1997-05 14; 1998-05 13; 1999-05 19"))
        #expect(newYork("19971229T090000", "RRULE:FREQ=YEARLY;BYWEEKNO=1;BYDAY=MO", to: "2001-01-01") == days("1997-12 29; 1999-01 4; 2000-01 3"))
        #expect(newYork("19971229T090000", "RRULE:FREQ=YEARLY;INTERVAL=2;BYWEEKNO=1;BYDAY=MO", to: "2001-01-01") == days("1997-12 29; 2000-01 3"))
        #expect(newYork("19981228T090000", "RRULE:FREQ=YEARLY;BYWEEKNO=53;BYDAY=MO,FR", to: "2004-12-31") == days("1998-12 28; 1999-01 1; 2004-12 27"))
        #expect(newYork("19971222T090000", "RRULE:FREQ=YEARLY;BYWEEKNO=-1;BYDAY=MO", to: "2000-01-01") == days("1997-12 22; 1998-12 28; 1999-12 27"))
        // Which week is the 20th depends on the day weeks start on (1998 starts on a Thursday).
        #expect(newYork("19980517T090000", "RRULE:FREQ=YEARLY;BYWEEKNO=20;BYDAY=SU;WKST=SU", to: "1999-01-01") == days("1998-05 17"))
        // Times of day: put to each day of a rule by the day or longer, and to each hour of an hourly one.
        #expect(newYork("19970902T090000", "RRULE:FREQ=WEEKLY;BYDAY=TU,TH;BYHOUR=15,9;BYMINUTE=30", to: "1997-09-09")
            == ["1997-09-02 09:30", "1997-09-02 15:30", "1997-09-04 09:30", "1997-09-04 15:30"])
        #expect(newYork("19970902T093000", "RRULE:FREQ=HOURLY;BYHOUR=9,11;BYMINUTE=0,45", to: "1997-09-04")
            == ["1997-09-02 09:45", "1997-09-02 11:00", "1997-09-02 11:45", "1997-09-03 09:00", "1997-09-03 09:45", "1997-09-03 11:00", "1997-09-03 11:45"])
        // Seconds: put to each minute, the 60th read as the 59th (section 3.3.12), and a limit on a rule by the second.
        let seconds = { (rule: String) in
            parseCalendar(feed(["DTSTART:19970902T090000Z", "RRULE:" + rule]), from: parseISO("1997-09-01T00:00:00Z")!, to: parseISO("1997-09-03T00:00:00Z")!)
                .map { String($0.start.dropFirst(11).prefix(8)) }
        }
        #expect(seconds("FREQ=MINUTELY;COUNT=5;BYSECOND=60,0,30") == ["09:00:00", "09:00:30", "09:00:59", "09:01:00", "09:01:30"])
        #expect(seconds("FREQ=DAILY;BYSECOND=15,45") == ["09:00:15", "09:00:45"])
        #expect(seconds("FREQ=SECONDLY;COUNT=3;BYSECOND=0,10;BYMINUTE=5") == ["09:05:00", "09:05:10", "10:05:00"])
        // BYSETPOS comes after the times: the last of each day's four, and the last of each hour's two.
        #expect(newYork("19970902T090000", "RRULE:FREQ=DAILY;BYHOUR=9,17;BYMINUTE=0,30;BYSETPOS=-1,1", to: "1997-09-04")
            == ["1997-09-02 09:00", "1997-09-02 17:30", "1997-09-03 09:00", "1997-09-03 17:30"])
        #expect(newYork("19970902T090000", "RRULE:FREQ=HOURLY;COUNT=2;BYMINUTE=10,50;BYSETPOS=-1", to: "1997-09-04") == ["1997-09-02 09:50", "1997-09-02 10:50"])
        // The last working hour of the year.
        #expect(newYork("19971231T170000", "RRULE:FREQ=YEARLY;BYDAY=MO,TU,WE,TH,FR;BYHOUR=9,17;BYSETPOS=-1", to: "2000-01-01")
            == ["1997-12-31 17:00", "1998-12-31 17:00", "1999-12-31 17:00"])
        // Whole days have no times: the RFC says such parts are ignored.
        let whole = parseCalendar(feed(["DTSTART;VALUE=DATE:20261102", "RRULE:FREQ=DAILY;COUNT=2;BYHOUR=9,10;BYMINUTE=30"]),
                                  from: parseISO("2026-10-30T00:00:00Z")!, to: parseISO("2026-12-01T00:00:00Z")!)
        #expect(whole.map(\.start) == [2, 3].map { isoString(gregorian.date(from: DateComponents(year: 2026, month: 11, day: $0))!) })
    }

    /// 10:00 stays 10:00 whichever part of the rule gives it. New York's clocks go back on 26 October 1997.
    @Test func timesAcrossAClockChange() {
        #expect(newYork("19971025T100000", "RRULE:FREQ=DAILY;COUNT=3;BYHOUR=10,16", to: "1998-01-01") == ["1997-10-25 10:00", "1997-10-25 16:00", "1997-10-26 10:00"])
        #expect(newYork("19971025T100000", "RRULE:FREQ=HOURLY;BYHOUR=10", to: "1997-10-28") == ["1997-10-25 10:00", "1997-10-26 10:00", "1997-10-27 10:00"])
        #expect(newYork("19971025T100000", "RRULE:FREQ=MINUTELY;BYHOUR=10;BYMINUTE=0", to: "1997-10-28") == ["1997-10-25 10:00", "1997-10-26 10:00", "1997-10-27 10:00"])
        // On 5 April 1998 they go forward at 2:00, so there is no 2:30: it's read as 3:30, as a start
        // written at that time is, and once.
        #expect(newYork("19980404T023000", "RRULE:FREQ=DAILY;BYHOUR=2,3", to: "1998-04-06") == ["1998-04-04 02:30", "1998-04-04 03:30", "1998-04-05 03:30"])
    }

    /// Dates taken out of an event with extra dates and no rule are taken out, the first one included.
    @Test func datesTakenOutOfAListOfDates() {
        let extra = "RDATE;TZID=America/New_York:19970903T090000,19970904T090000,19970905T090000"
        #expect(newYork("19970902T090000", extra, "EXDATE;TZID=America/New_York:19970904T090000", to: "1998-01-01") == days("1997-09 2,3,5"))
        #expect(newYork("19970902T090000", extra, "EXDATE;TZID=America/New_York:19970902T090000", to: "1998-01-01") == days("1997-09 3,4,5"))
        #expect(newYork("19970902T090000", extra, "EXDATE;VALUE=DATE:19970903", to: "1998-01-01") == days("1997-09 2,4,5"))
        // The start listed among the extra dates is one occurrence.
        #expect(newYork("19970902T090000", "RDATE;TZID=America/New_York:19970902T090000,19970903T090000", to: "1998-01-01") == days("1997-09 2,3"))
    }

    /// A changed occurrence whose date was then taken out doesn't show, wherever its own date falls:
    /// before the window, in it or after it. One not taken out still does.
    @Test func changedOccurrencesOfDatesTakenOut() {
        // Mondays at 10:00; the window is 3 to 17 November 2026.
        func moved(from slot: String, _ takenOut: String...) -> [String] {
            let ics = (["BEGIN:VCALENDAR", "BEGIN:VEVENT", "UID:w", "SUMMARY:Weekly", "DTSTART:20261005T100000Z", "RRULE:FREQ=WEEKLY"] + takenOut + ["END:VEVENT",
                        "BEGIN:VEVENT", "UID:w", "RECURRENCE-ID:\(slot)T100000Z", "SUMMARY:Weekly, moved", "DTSTART:20261106T150000Z", "END:VEVENT", "END:VCALENDAR"]).joined(separator: "\n")
            return parseCalendar(ics, from: parseISO("2026-11-03T00:00:00Z")!, to: parseISO("2026-11-17T00:00:00Z")!).filter { $0.title == "Weekly, moved" }.map(\.start)
        }
        for slot in ["20261012", "20261109", "20261130"] {
            #expect(moved(from: slot) == ["2026-11-06T15:00:00.000Z"], "\(slot)")
            #expect(moved(from: slot, "EXDATE:\(slot)T100000Z").isEmpty, "\(slot)")
            #expect(moved(from: slot, "EXDATE;VALUE=DATE:\(slot)").isEmpty, "\(slot)")
        }
    }

    /// A rule of a hundred bytes can ask for every second of every day. It's gone through only so far:
    /// near the window for one with no end, and from its first date for one with a COUNT, which has to
    /// be counted from there. (No calendar sends these.)
    @Test func rulesThatAskForEverySecond() throws {
        let every = { (n: Int) in (0..<n).map(String.init).joined(separator: ",") }
        let times = "BYDAY=MO,TU,WE,TH,FR,SA,SU;BYHOUR=\(every(24));BYMINUTE=\(every(60));BYSECOND=\(every(60))"
        let from = try #require(parseISO("2026-12-01T00:00:00Z")), to = try #require(parseISO("2026-12-15T00:00:00Z"))
        for frequency in ["DAILY", "WEEKLY", "MONTHLY", "YEARLY"] {
            for (start, count) in [("20200101T000000Z", ""), ("00010101T000000Z", ";COUNT=999999999")] {
                let rule = try #require(RecurrenceRule("FREQ=\(frequency);\(times)\(count)", aliases: [:]))
                let found = rule.occurrences(start: try #require(parseICalTime(start, tzid: nil, valueType: nil, aliases: [:])), from: from, until: to)
                // The cap is looked at after each day, so up to a day's 86,400 more.
                #expect(found.count < 200_000, "\(frequency)\(count)")
            }
        }
        // Too many for a calendar, so the feed is refused as one is that repeats every minute.
        let ics = feed(["DTSTART:20200101T000000Z", "RRULE:FREQ=YEARLY;" + times])
        #expect(parseCalendar(parseICal(ics), from: from, to: to, limit: calendarEventLimit).count == calendarEventLimit + 1)
        // Picked by position from a year's 31,536,000 seconds, without working out the rest.
        let last = try #require(RecurrenceRule("FREQ=YEARLY;BYSETPOS=-1;" + times, aliases: [:]))
        let start = try #require(parseICalTime("20201231T235959Z", tzid: nil, valueType: nil, aliases: [:]))
        #expect(last.occurrences(start: start, until: to).map { isoString($0) } == (2020...2025).map { "\($0)-12-31T23:59:59.000Z" })
    }
}
