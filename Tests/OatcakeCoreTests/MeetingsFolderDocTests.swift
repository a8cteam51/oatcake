import Foundation
@testable import OatcakeCore
import Testing

/// docs/meetings-folder.md describes the Meetings folder for scripts, agents and other apps, which go
/// by it rather than by the code. These hold the page to the code: its table of meeting.json's keys
/// against MeetingMeta, and its examples against what reads them. A change to either is made with
/// the other, in the same pull request.
@Suite struct MeetingsFolderDocTests {
    /// The page, read from the repository beside this file rather than copied into the test bundle.
    static let page: [String] = {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return readText(repository.appendingPathComponent("docs/meetings-folder.md")).components(separatedBy: "\n")
    }()

    /// The page's lines under `heading` (a whole line, "## …"), to the next heading at its level or
    /// above. A "#" inside a fenced block (the summary's example has headings) isn't a heading.
    func section(_ heading: String) throws -> [String] {
        let level = heading.prefix { $0 == "#" }.count
        var lines: [String]?
        var fenced = false
        for line in Self.page {
            if line.hasPrefix("```") { fenced.toggle() }
            if !fenced, line.hasPrefix("#") {
                if line == heading {
                    lines = []
                    continue
                }
                if lines != nil, line.prefix(while: { $0 == "#" }).count <= level { break }
            }
            lines?.append(line)
        }
        return try #require(lines, "The page has no heading \(heading)")
    }

    /// Each fenced block under `heading`, as a file would hold it: its lines, each with a newline.
    func examples(_ heading: String) throws -> [String] {
        var blocks: [String] = []
        var block: [String]?
        for line in try section(heading) {
            if line.hasPrefix("```") {
                if let done = block { blocks.append(done.map { $0 + "\n" }.joined()) }
                block = block == nil ? [] : nil
            } else {
                block?.append(line)
            }
        }
        return blocks
    }

    func example(_ heading: String) throws -> String {
        try #require(try examples(heading).first, "No example under \(heading)")
    }

    /**
     * The page's table of meeting.json's keys lists every stored property of MeetingMeta, and of
     * CarriedOnPart as `carriedOn[].…`, and nothing else: a key added to the type without a row
     * fails, and so does a row left for a key that has gone.
     *
     * The keys are taken with Mirror, which lists every stored property whatever its value. The
     * CodingKeys Swift makes for a Codable type can't be listed, and encoding a MeetingMeta() would
     * leave out every key, as each optional that's nil is left out: a new key most of all, which is
     * what this is here to catch. Neither type has CodingKeys of its own, so each property's name is
     * its key in the file; one that's given them would need this to read those instead.
     */
    @Test func everyKeyHasARow() throws {
        let rows = try section("## `meeting.json`").compactMap { line in
            line.range(of: #"^\| `[^`]+` \|"#, options: .regularExpression).map { String(line[$0].dropFirst(3).dropLast(3)) }
        }
        let meta = Mirror(reflecting: MeetingMeta()).children.compactMap(\.label)
        let part = Mirror(reflecting: CarriedOnPart(recording: "", startedAt: "", at: 0)).children.compactMap(\.label).map { "carriedOn[].\($0)" }
        let keys = Set(meta + part)
        #expect(rows.count == Set(rows).count, "A key has two rows")
        #expect(keys.subtracting(rows).isEmpty, "In MeetingMeta, with no row on the page: \(keys.subtracting(rows).sorted())")
        #expect(Set(rows).subtracting(keys).isEmpty, "On the page, and not in MeetingMeta: \(Set(rows).subtracting(keys).sorted())")
    }

    /// The page's meeting.json examples are what Oatcake writes, byte for byte, with no key it
    /// doesn't know; and the part carried on starts where the page says, on from the transcript's.
    @Test func meetingJSONExamples() throws {
        let blocks = try examples("## `meeting.json`")
        #expect(blocks.count == 2)
        let metas = try blocks.map { try JSONDecoder().decode(MeetingMeta.self, from: Data($0.utf8)) }
        for (meta, text) in zip(metas, blocks) { #expect(try encodeJSON(meta) + "\n" == text) }

        let (first, carried) = (metas[0], metas[1])
        let part = try #require(carried.carriedOn?.first)
        let transcript = transcriptParts(try example("### Transcript"))
        #expect(part.at == carriedOnStart(first, transcript: transcript[0].text) && part.at == 3_898)
        #expect(try #require(parseTranscript(transcript[1].text).first).at >= part.at)
        let recorded = try #require(parseISO(carried.endedAt)).timeIntervalSince(try #require(parseISO(part.startedAt)))
        #expect(carried.length == ((part.at + recorded) * 1000).rounded() / 1000)
    }

    /// The page's People folder is the one notes are kept in, and its example is a file Oatcake makes
    /// with something typed into it, which Ask and a brief would give: not empty, and Jane Smith's.
    @Test func peopleNotesExample() throws {
        let file = try example("## People's notes")
        #expect(file.hasPrefix(newNotes) && !notesAreEmpty(file) && notesAreEmpty(newNotes))
        #expect(try section("## Layout").contains("├── \(peopleFolder)/                                 people's notes, not meetings"))
        let named = try section("## People's notes").joined(separator: "\n")
        #expect(named.contains("`\(peopleFolder)/\(notesFileStem("Jane Smith (Acme)")).md`"))
        #expect(notesKey("jane smith") == notesKey("Jane Smith") && notesKey("Jane Smith 2") != notesKey("Jane Smith"))
        #expect(named.contains("`\(notesFileStem("John")).md` to `\(notesFileStem("John Smith")).md`"))
    }

    /// Each example line reads as the page says it does.
    @Test func lineExamples() throws {
        let transcript = try example("### Transcript")
        let lines = parseTranscript(transcript)
        #expect(lines.map(\.stamp) == ["00:04", "00:09", "12:34", "1:04:50", "1:05:02"])
        #expect(lines.map(\.speaker) == ["John Doe", "Jane Smith", "Voice 2", "Several people", "Jane Smith"])
        // A paragraph for each turn, and one for the line a part carried on starts with, which is nobody's.
        let paragraphs = transcript.components(separatedBy: "\n\n").map(\.trimmed).filter { !$0.isEmpty }
        #expect(paragraphs.count == lines.count + 1 && paragraphs.filter(isCarriedOnLine) == ["*Carried on at 15:10.*"])
        #expect(transcriptParts(transcript).count == 2)

        let todos = parseTodos(try example("### To-dos"))
        #expect(todos.map(\.text) == ["Send Acme the revised deck", "Book the room for the review", "Check the March date with Acme",
                                      "Compare A — B pricing", "Write up the launch plan"])
        #expect(todos.map(\.owner) == ["Jane Smith", "John Doe", "Voice 2", "Jane Smith", ""])
        #expect(todos.map(\.due) == ["Fri, 6 Nov", "", "Friday", "", ""])
        #expect(todos.map(\.stamp) == ["12:34", "00:09", "", "", ""])
        #expect(todos.map(\.done) == [false, true, false, false, false])
        // Counted from the day of the meeting, Thursday 5 November 2026: both are the Friday after.
        let met = parseISO("2026-11-05T14:00:02.682Z")
        let friday = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 6))
        #expect(dueDate("Fri, 6 Nov", meetingDate: met) == friday && dueDate("Fri, Nov 6", meetingDate: met) == friday && dueDate("Friday", meetingDate: met) == friday)

        let notesFile = try example("### Notes")
        let notes = parseNotes(notesFile)
        #expect(notes.map(\.text) == ["Ask about the March date", "Acme want March", "Voice 2 to check with their team", "Jane Smith booked the room"])
        #expect(notes.map(\.stamp) == [nil, "00:12", "12:40", nil])
        #expect(notes.map(\.added) == [false, false, false, true])

        let chapters = parseChapters(try example("### Chapters"))
        #expect(chapters.map(\.title) == ["Launch date", "Acme's review team", "Next steps"])
        // Each starts at a line of the transcript.
        #expect(Set(chapters.map(\.stamp)).isSubset(of: lines.map(\.stamp)))

        let summary = try example("### Summary")
        // Each point's time is a line's: checking them against the transcript takes none out.
        let body = withoutYourNotes(summary)
        #expect(checkedTimes(body, in: transcript) == body)
        // The part carried on has its own section, and Your notes are notes.md to the end of the file.
        #expect(summarySections(body).count == 2)
        #expect(summaryParts(summary).yourNotes == "## Your notes\n\n" + notesFile)
    }
}
