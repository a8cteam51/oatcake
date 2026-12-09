import Foundation
@testable import OatcakeCore
import Testing

/// Links in the Markdown Oatcake shows: transcript times, links to meetings, and the web links in
/// what a model wrote for Ask.
@Suite struct MeetingLinksTests {
    /// When the answers are shown, and where: a link to a meeting writes its date for the region.
    let november = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
    let british = Locale(identifier: "en_GB")
    let american = Locale(identifier: "en_US")

    private func answer(_ markdown: String, locale: Locale? = nil) -> String {
        answerMarkdown(markdown, now: november, locale: locale ?? british)
    }

    private func url(_ href: String) throws -> URL { try #require(URL(string: href)) }

    /// A time in brackets becomes a link to that moment, in each form a transcript writes one
    /// (clock's "03:09" and "1:02:09", up to 99 hours) and the "3:09" a model may write.
    @Test func timesBecomeLinks() {
        #expect(linkStamps("At [12:34] we agreed.") == "At [12:34](oatcake-stamp:12:34) we agreed.")
        #expect(linkStamps("[03:09], [3:09], [1:02:03], [10:00:00] and [99:59:59]")
                == "[03:09](oatcake-stamp:03:09), [3:09](oatcake-stamp:3:09), [1:02:03](oatcake-stamp:1:02:03), "
                + "[10:00:00](oatcake-stamp:10:00:00) and [99:59:59](oatcake-stamp:99:59:59)")
        // In bold (a transcript line), a list, and at the end of one line and the start of the next.
        #expect(linkStamps("**[12:34] Jane Doe:** Agreed.") == "**[12:34](oatcake-stamp:12:34) Jane Doe:** Agreed.")
        #expect(linkStamps("- [12:34] Budget\n- [12:35] Venue\n1. [00:01] Start")
                == "- [12:34](oatcake-stamp:12:34) Budget\n- [12:35](oatcake-stamp:12:35) Venue\n1. [00:01](oatcake-stamp:00:01) Start")
        #expect(linkStamps("Agreed [12:34]\n[12:35] Next") == "Agreed [12:34](oatcake-stamp:12:34)\n[12:35](oatcake-stamp:12:35) Next")
        // Two side by side keep a space between them; ones with space between already are left so.
        #expect(linkStamps("[01:02][01:22]") == "[01:02](oatcake-stamp:01:02) [01:22](oatcake-stamp:01:22)")
        #expect(linkStamps("[01:02] [01:22]\t[01:40]") == "[01:02](oatcake-stamp:01:02) [01:22](oatcake-stamp:01:22)\t[01:40](oatcake-stamp:01:40)")
        #expect(linkStamps("[12:34](oatcake-stamp:12:34)[12:35]") == "[12:34](oatcake-stamp:12:34) [12:35](oatcake-stamp:12:35)")
        // So does one followed by other brackets.
        #expect(linkStamps("[12:34][notes]") == "[12:34](oatcake-stamp:12:34) [notes]")
    }

    /// What isn't a time in brackets, or is one already linked or escaped, is left as it was.
    @Test func notTimesStayAsTheyAre() {
        for text in ["No times here.", "[notes]", "[1:2]", "[123:45]", "[12:345]", "[12:34:56:78]", "[ 12:34 ]", "12:34",
                     "[12:34](a/2026-10-29%201630%20X#12:34)", "\\[12:34\\]", "[12:34", "12:34]"] {
            #expect(linkStamps(text) == text)
        }
    }

    /// Today's behaviour, which isn't right: a time in code is linked like any other, so the code
    /// shows the link's Markdown; one inside a longer link's text makes a link inside a link (which
    /// Markdown reads as the inner link, with the outer one's brackets as text); and a reference
    /// definition named like a time stops being one.
    @Test func timesInCodeAndInLinks() {
        #expect(linkStamps("`[12:34]`") == "`[12:34](oatcake-stamp:12:34)`")
        #expect(linkStamps("```\n[12:34] Jane Doe: Hello.\n```") == "```\n[12:34](oatcake-stamp:12:34) Jane Doe: Hello.\n```")
        #expect(linkStamps("[see [12:34]](x)") == "[see [12:34](oatcake-stamp:12:34)](x)")
        #expect(linkStamps("[12:34]: https://example.com") == "[12:34](oatcake-stamp:12:34): https://example.com")
    }

    /// A link to a meeting as an answer writes it (meetingHref, with or without a time) gives back
    /// the meeting's folder and the time, whatever the folder's name has in it.
    @Test func meetingLinksGiveTheirFolderAndTime() throws {
        let paths = ["Team 51/2026-10-29 1630 Leads sync", "Board (Q4)/2026-10-29 1630 Budget & plan #2",
                     "Équipe/2026-10-29 1630 Café für Jürgen", "東京/2026-10-29 1630 定例会議", "2026-10-29 1630 100% done",
                     ".call/2026-12-03T14-00-00-000Z"]
        for path in paths {
            #expect(meetingPath(from: try url(meetingHref(path))) == path)
            #expect(meetingStamp(from: try url(meetingHref(path))) == nil)
            for stamp in ["03:09", "3:09", "1:02:03", "99:59:59"] {
                let link = try url("\(meetingHref(path))#\(stamp)")
                #expect(meetingPath(from: link) == path)
                #expect(meetingStamp(from: link) == stamp)
            }
        }
        // Written another way: "./" in front, a slash after, or one of the meeting's files.
        #expect(meetingPath(from: try url("./Team/2026-10-29%201630%20X/")) == "Team/2026-10-29 1630 X")
        #expect(meetingPath(from: try url("Team/2026-10-29%201630%20X//")) == "Team/2026-10-29 1630 X")
        #expect(meetingPath(from: try url("Team/X/summary.md")) == "Team/X")
        #expect(meetingPath(from: try url("Team/X/meeting.JSON")) == "Team/X")
        #expect(meetingPath(from: try url("Team/X/transcript.txt")) == "Team/X/transcript.txt")
        // A letter not escaped is escaped by URL, so it reads the same.
        #expect(meetingPath(from: try url("Team/Café")) == "Team/Café")
    }

    /// Anything else is no meeting: a web, mail or file link, or nothing left once a file's name is taken off.
    @Test func otherLinksAreNoMeeting() throws {
        for href in ["https://example.com/a", "HTTPS://EXAMPLE.COM", "mailto:jane@example.com", "file:///tmp/a", "oatcake-stamp:12:34",
                     "summary.md", "./", "#12:34"] {
            #expect(meetingPath(from: try url(href)) == nil)
        }
        // A time with no meeting: the time, which a click with no meeting does nothing with.
        #expect(meetingStamp(from: try url("#12:34")) == "12:34")
        // A fragment that isn't a time is none.
        for href in ["a/b#notes", "a/b#123:45", "a/b#12:34:5", "a/b#12%3A34", "a/b#", "a/b"] {
            #expect(meetingStamp(from: try url(href)) == nil)
            #expect(meetingPath(from: try url(href)) == "a/b")
        }
        // A path outside the Meetings folder is given back as it is: a click opens a meeting only
        // when the library has one at that path (AppModel.openMeeting).
        #expect(meetingPath(from: try url("../up")) == "../up")
        #expect(meetingPath(from: try url("/Users/Shared/x")) == "/Users/Shared/x")
        #expect(meetingPath(from: try url("//host/x")) == "//host/x")
        #expect(meetingPath(from: try url("a/b?x=1")) == "a/b?x=1")
    }

    /// In an answer, a web link is shown as its text and address, not as a link: the model has read
    /// whatever was said on the calls.
    @Test func webLinksInAnswersAreText() {
        #expect(answer("See [the notes](https://example.com/notes).") == "See the notes (https://example.com/notes).")
        #expect(answer("See [https://example.com](https://example.com).") == "See https://example.com.")
        #expect(answer("[Mail](mailto:jane@example.com), [run](javascript:alert(1)) or [shout](HTTPS://EXAMPLE.COM)")
                == "Mail (mailto:jane@example.com), run (javascript:alert(1)) or shout (HTTPS://EXAMPLE.COM)")
        // One of Oatcake's own, written by the model, is no different.
        #expect(answer("[Jump](oatcake-stamp:12:34)") == "Jump (oatcake-stamp:12:34)")
        // Several, in a list, in bold and at the ends of lines.
        #expect(answer("- [One](https://a.example)\n- **[Two](https://b.example)**\nEnd [three](https://c.example)\n[Four](https://d.example) start")
                == "- One (https://a.example)\n- **Two (https://b.example)**\nEnd three (https://c.example)\nFour (https://d.example) start")
        // In code, as anywhere else.
        #expect(answer("`[code](https://example.com)`") == "`code (https://example.com)`")
        // An escaped bracket in the text, brackets in the address, and letters beyond ASCII around them.
        #expect(answer("[a\\]b](https://example.com)") == "a\\]b (https://example.com)")
        #expect(answer("[Foo](https://en.wikipedia.org/wiki/Foo_(bar))") == "Foo (https://en.wikipedia.org/wiki/Foo_(bar))")
        #expect(answer("Café [x](https://e.example) 🎉 [y](https://f.example)") == "Café x (https://e.example) 🎉 y (https://f.example)")
        // No text: the address alone, after a space.
        #expect(answer("[](https://example.com)") == " (https://example.com)")
        // None at all, and ones that aren't finished: as they were.
        for text in ["No links.", "[x]()", "[unfinished](https://example.com", "[a](b", "[x] (https://example.com)"] {
            #expect(answer(text) == text)
        }
    }

    /// Today's behaviour, which isn't what the comment on answerMarkdown promises: these web links
    /// are left as Markdown links, so they're drawn as links (with their address hidden), though a
    /// click on one does nothing in Ask or a brief. And an image keeps its "!" in front of its text.
    @Test func webLinksAnswersMiss() {
        for text in ["[Jane's [draft]](https://example.com)", "[t](https://example.com \"Title\")", "[t](<https://example.com>)",
                     "<https://example.com>", "[the notes][1]\n\n[1]: https://example.com"] {
            #expect(answer(text) == text)
        }
        #expect(answer("![chart](https://example.com/p.png)") == "!chart (https://example.com/p.png)")
    }

    /// A link to a meeting that the model wrote itself reads as the meeting's title and date; one
    /// Oatcake made from a citation with a time keeps its text. Its target is kept either way.
    @Test func meetingLinksInAnswers() {
        #expect(answer("See [Sync](Team/2026-10-29%201630%20Leads%20sync).") == "See [Leads sync · 29 Oct](Team/2026-10-29%201630%20Leads%20sync).")
        #expect(answer("[Sync](Team/2026-10-29%201630%20Leads%20sync)", locale: american) == "[Leads sync · Oct 29](Team/2026-10-29%201630%20Leads%20sync)")
        // Another year's has its year; the text it had doesn't matter.
        #expect(answer("[Y · 30 Oct](b/2025-10-30%201630%20Y)") == "[Y · 30 Oct 2025](b/2025-10-30%201630%20Y)")
        // Written as one of its files, with "./" and a slash, at the top level, or with a fragment that isn't a time.
        #expect(answer("[s](a/2026-10-29%201630%20X/summary.md) [d](./a/2026-10-29%201630%20X/) [t](2026-10-29%201630%20X) [n](a/2026-10-29%201630%20X#notes)")
                == "[X · 29 Oct](a/2026-10-29%201630%20X/summary.md) [X · 29 Oct](./a/2026-10-29%201630%20X/) [X · 29 Oct](2026-10-29%201630%20X) [X · 29 Oct](a/2026-10-29%201630%20X#notes)")
        // A title with letters beyond ASCII, escaped as meetingHref escapes them; a "]" in one is escaped in the text.
        #expect(answer("[x](\(meetingHref("Équipe/2026-10-29 1630 Café für Jürgen")))") == "[Café für Jürgen · 29 Oct](%C3%89quipe/2026-10-29%201630%20Caf%C3%A9%20f%C3%BCr%20J%C3%BCrgen)")
        #expect(answer("[x](\(meetingHref("東京/2026-10-29 1630 定例会議")))").hasPrefix("[定例会議 · 29 Oct]("))
        #expect(answer("[x](a/2026-10-29%201630%20A%5DB)") == "[A\\]B · 29 Oct](a/2026-10-29%201630%20A%5DB)")
        // With a time: a citation's, whose text is the time (or the meeting and the time).
        #expect(answer("At [12:34](a/2026-10-29%201630%20X#12:34) and [X · 29 Oct · 1:02:03](a/2026-10-29%201630%20X#1:02:03).")
                == "At [12:34](a/2026-10-29%201630%20X#12:34) and [X · 29 Oct · 1:02:03](a/2026-10-29%201630%20X#1:02:03).")
        // A call's own (during the call) has no date to write; nor has a folder that isn't a meeting's, a
        // file, or a day there hasn't been.
        for text in ["[Now](.call/2026-12-03T14-00-00-000Z)", "[Notes](a/Notes)", "[n](notes.md)", "[Plan](Team/2026-02-30%201630%20X)"] {
            #expect(answer(text) == text)
        }
        // Spaces not escaped: no link to Markdown either, so left as text.
        #expect(answer("[x](a/2026-10-29 1630 X)") == "[x](a/2026-10-29 1630 X)")
        // A letter not escaped beside ones that are: URL escapes the "%" too, so it's no meeting's folder.
        #expect(answer("[Caf](a/2026-10-29%201630%20Café)") == "[Caf](a/2026-10-29%201630%20Café)")
    }

    /// What Ask shows: the model's citations made into links (citationLinks), then its own links
    /// seen to. A citation's link to a whole meeting is written the same way again.
    @Test func citationsThenAnswer() {
        let sources = ["Team/2026-10-29 1630 Leads sync", "Board (Q4)/2025-10-30 1630 Budget & plan #2"]
        let cited = citationLinks("Agreed [M1 12:34], see [M2] and [the site](https://example.com).", sources: sources, hasOpenMeeting: false,
                                  now: november, locale: british)
        #expect(answer(cited) == "Agreed [Leads sync · 29 Oct · 12:34](Team/2026-10-29%201630%20Leads%20sync#12:34), see "
                + "[Budget & plan #2 · 30 Oct 2025](Board%20%28Q4%29/2025-10-30%201630%20Budget%20%26%20plan%20%232) and the site (https://example.com).")
    }
}
