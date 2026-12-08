import Foundation
@testable import OatcakeCore
import Testing

@Suite struct TagsTests {
    /// A tag is kept without a "#" in front, space at its ends or double quotes, with one space for each
    /// run of them inside; and once a meeting, in the capitals it was first typed in.
    @Test func tagsAreKeptOneWay() {
        #expect(normalisedTag("#renewal") == "renewal")
        #expect(normalisedTag("  ## Q3   review\t") == "Q3 review")
        #expect(normalisedTag("# renewal") == "renewal")
        #expect(normalisedTag("say \"hi\" “now”") == "say hi now")
        // Only in front: a "#" inside is the tag's own.
        #expect(normalisedTag("C#") == "C#")
        #expect(normalisedTag("re:launch") == "re:launch")
        #expect(normalisedTag("") == nil && normalisedTag(" # ") == nil && normalisedTag("\"\"") == nil)

        // A tag the meeting has already, in any capitals, isn't added again, and keeps its first capitals.
        #expect(addingTag("Renewal", to: []) == ["Renewal"])
        #expect(addingTag("#renewal", to: ["Renewal"]) == ["Renewal"])
        #expect(addingTag("  ", to: ["Renewal"]) == ["Renewal"])
        #expect(addingTag("q3   review", to: ["Renewal"]) == ["Renewal", "q3 review"])
        // One that other meetings have takes their capitals, so it isn't two spellings of one tag.
        #expect(addingTag("ACME", to: ["Renewal"], spelledAs: ["Acme", "Launch"]) == ["Renewal", "Acme"])
        #expect(sameTag("Q3 Review", "q3 review") && !sameTag("plan", "planning"))
        // Nor do its accents, as they don't to `tag:` in search: "Café" and "cafe" are one tag.
        #expect(sameTag("Café", "cafe"))
        #expect(addingTag("cafe", to: ["Café"]) == ["Café"])
        #expect(addingTag("CAFE", to: [], spelledAs: ["Café"]) == ["Café"])
        #expect(keptTags(["Café", "cafe"]) == ["Café"])

        // As meeting.json has them after a hand edit: each kept as it would be, once, in order.
        #expect(keptTags(["#Renewal", " launch ", "renewal", "", "Q3  review"]) == ["Renewal", "launch", "Q3 review"])
        #expect(keptTags(nil).isEmpty)
    }

    /// The tags in use, for completing one, are each meeting's, once whatever their capitals, A to Z;
    /// those that start with what's typed come first, and none the meeting has already.
    @Test func tagsInUseAndCompletion() {
        func meeting(_ path: String, _ tags: [String]) -> TreeNode { TreeNode(name: path, path: path, kind: .meeting, tags: tags) }
        let tree = TreeNode(name: "Meetings", path: "", kind: .folder, children: [
            TreeNode(name: "Clients", path: "Clients", kind: .folder, children: [
                meeting("Clients/a", ["renewal", "Acme"]), meeting("Clients/b", ["Renewal"]), meeting("Clients/c", ["Renewal", "launch"]),
            ]),
            meeting("d", ["q3 review"]), meeting("e", []),
        ])
        // Spelt as most meetings spell it.
        #expect(tagsInUse(tree) == ["Acme", "launch", "q3 review", "Renewal"])
        #expect(tagsInUse(TreeNode(name: "Meetings", path: "", kind: .folder)).isEmpty)
        // A tie goes to the spelling that sorts first.
        #expect(tagsInUse(TreeNode(name: "Meetings", path: "", kind: .folder, children: [meeting("a", ["acme"]), meeting("b", ["Acme"])])) == ["Acme"])

        let known = ["Acme", "Hiring", "launch", "Pre-launch", "q3 review", "Renewal"]
        #expect(tagSuggestions("LA", from: known, leaving: []) == ["launch", "Pre-launch"])
        #expect(tagSuggestions("#re", from: known, leaving: ["renewal"]) == ["Pre-launch", "q3 review"])
        #expect(tagSuggestions("re", from: known, leaving: []) == ["Renewal", "Pre-launch", "q3 review"])
        // Accents don't matter to completion either.
        #expect(tagSuggestions("cafe", from: ["Café"], leaving: []) == ["Café"])
        #expect(tagSuggestions("café", from: ["Cafe"], leaving: ["CAFE"]).isEmpty)
        #expect(tagsInUse(TreeNode(name: "Meetings", path: "", kind: .folder, children: [meeting("a", ["Café"]), meeting("b", ["Café"]), meeting("c", ["cafe"])])) == ["Café"])
        #expect(tagSuggestions("  ", from: known, leaving: []).isEmpty)
    }

    /// `tag:` reads as `folder:` and `with:` do, and finds the meetings with that whole tag, whatever
    /// its capitals or accents. A chip's search finds its own tag, with a space in it or not.
    @Test func tagFilter() {
        let filtered = SearchQuery(#"TAG:Renewal budget tag:"q3   review" tag:“Café” Tag:#launch"#)
        #expect(filtered.terms == ["budget"] && filtered.tags == ["Renewal", "q3 review", "Café", "launch"])
        #expect(filtered.folders.isEmpty && filtered.people.isEmpty)
        // Alone, it's something to narrow by, with nothing to look for in the text.
        let alone = SearchQuery("tag:renewal")
        #expect(alone.terms.isEmpty && !alone.isEmpty)
        // With nothing after it, or nothing but a "#", it's left out.
        #expect(SearchQuery("tag:").isEmpty && SearchQuery("tag:\"\"").isEmpty && SearchQuery("tag:#").isEmpty)
        // Find has no meetings to narrow: it's a word there.
        #expect(SearchQuery("tag:renewal", filters: false).terms == ["tag:renewal"])

        let renewal = TreeNode(name: "2026-11-09 1000 Acme renewal", path: "Clients/Acme/2026-11-09 1000 Acme renewal", kind: .meeting,
                               participants: ["John Doe", "Jane Doe"], tags: ["Renewal", "Q3 review", "Café"])
        let planning = TreeNode(name: "2026-11-06 1400 Planning", path: "2026-11-06 1400 Planning", kind: .meeting, tags: ["planning"])
        #expect(SearchQuery("tag:renewal").admits(renewal) && SearchQuery("tag:RENEWAL").admits(renewal) && SearchQuery("tag:#renewal").admits(renewal))
        #expect(SearchQuery(#"tag:"q3 review""#).admits(renewal) && SearchQuery("tag:cafe").admits(renewal))
        // The whole tag: not part of one, nor a word of one.
        #expect(!SearchQuery("tag:plan").admits(planning) && !SearchQuery("tag:q3").admits(renewal) && !SearchQuery("tag:renew").admits(renewal))
        #expect(!SearchQuery("tag:renewal").admits(planning))
        // With the other filters, every one has to hold.
        #expect(SearchQuery("tag:renewal with:jane folder:acme").admits(renewal))
        #expect(!SearchQuery("tag:renewal tag:planning").admits(renewal) && !SearchQuery("tag:renewal with:joe").admits(renewal))

        for tag in ["renewal", "Q3 review", "re:launch", "C#"] {
            #expect(tagSearch(tag) == (tag.contains(" ") ? "tag:\"\(tag)\"" : "tag:\(tag)"))
            #expect(SearchQuery(tagSearch(tag)).tags == [tag] && SearchQuery(tagSearch(tag)).terms.isEmpty)
        }
    }

    /// `tags` is written as the other lists in meeting.json are, and left out when there are none.
    @Test func meetingMetaRoundTrips() throws {
        let text = """
            {
              "startedAt" : "2026-11-09T10:00:00.000Z",
              "tags" : [
                "Renewal",
                "Q3 review"
              ],
              "title" : "Acme renewal"
            }
            """
        let meta = try JSONDecoder().decode(MeetingMeta.self, from: Data(text.utf8))
        #expect(meta.tags == ["Renewal", "Q3 review"])
        #expect(try encodeJSON(meta) == text)
        #expect(try JSONDecoder().decode(MeetingMeta.self, from: Data(encodeJSON(meta).utf8)) == meta)
        #expect(try !encodeJSON(MeetingMeta()).contains("tags"))
    }

    /// The tree reads each meeting's tags as they're kept, and again when meeting.json changes.
    @Test func treeReadsTags() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "Clients/2026-11-09 1000 Acme renewal"
        try folder.write(rel, .summary, "Agreed.", meta: ##"{"title":"Acme renewal","tags":["#Renewal"," Q3  review ","renewal"]}"##)
        try folder.write("2026-11-10 1000 Untagged", .summary, "Nothing.", meta: #"{"title":"Untagged","tags":null}"#)
        let meetings = Meetings(root: folder.root)
        #expect(meetings.tree().find(rel)?.tags == ["Renewal", "Q3 review"])
        #expect(meetings.tree().find("2026-11-10 1000 Untagged")?.tags == [])

        let file = folder.root.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        try #"{"title":"Acme renewal","tags":["Launch"]}"#.write(to: file, atomically: true, encoding: .utf8)
        // Written in the same second: its date has to have changed for it to be read again.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file.path)
        #expect(meetings.tree().find(rel)?.tags == ["Launch"])
        // Tags of the wrong type make meeting.json unreadable, as any key of the wrong type does.
        try #"{"title":"Acme renewal","tags":"Launch"}"#.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: file.path)
        let unreadable = try #require(meetings.tree().find(rel))
        #expect(unreadable.kind == .meeting && unreadable.tags.isEmpty && unreadable.title == nil)
    }

    /// Adding and removing a tag rewrites meeting.json with its other keys kept, those Oatcake doesn't
    /// know included; and with none left, there's no key.
    @Test func addingAndRemovingKeepTheOtherKeys() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "2026-11-09 1000 Acme renewal"
        try folder.write(rel, .summary, "Agreed.", meta: #"{"title":"Acme renewal","recording":"r1","myOwnKey":{"kept":true}}"#)
        let meetings = Meetings(root: folder.root)
        let file = folder.root.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        func stored() throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]) }

        #expect(try meetings.addTag(rel, "#Renewal") == ["Renewal"])
        #expect(try meetings.addTag(rel, " q3   review ", spelledAs: ["Q3 Review"]) == ["Renewal", "Q3 Review"])
        #expect(try meetings.addTag(rel, "RENEWAL") == ["Renewal", "Q3 Review"])
        var meta = try stored()
        #expect(meta["tags"] as? [String] == ["Renewal", "Q3 Review"] && meta["title"] as? String == "Acme renewal" && meta["recording"] as? String == "r1")
        #expect((meta["myOwnKey"] as? [String: Bool])?["kept"] == true)
        #expect(readText(file).hasSuffix("}\n"))

        #expect(try meetings.removeTag(rel, "renewal") == ["Q3 Review"])
        #expect(try meetings.removeTag(rel, "Q3 review").isEmpty)
        meta = try stored()
        #expect(meta["tags"] == nil && meta["recording"] as? String == "r1" && meta["myOwnKey"] != nil)

        // Tags of another type, from a hand edit, aren't written over; nor is a file that isn't JSON.
        try #"{"title":"Acme renewal","tags":"Renewal"}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: OatcakeError.self) { try meetings.addTag(rel, "Launch") }
        #expect(readText(file) == #"{"title":"Acme renewal","tags":"Renewal"}"#)
        try "{".write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: OatcakeError.self) { try meetings.addTag(rel, "Launch") }
        #expect(throws: OatcakeError.self) { try meetings.addTag("", "Launch") }
    }

    /// A tag added from the window waits for the MCP server, another process, to finish its change to
    /// the meeting (holdingFolderLock), and is added to meeting.json as that change left it.
    @Test func addingATagTakesTheFolderLock() async throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "2026-11-09 1000 Acme renewal"
        try folder.write(rel, .summary, "Agreed.", meta: #"{"title":"Acme renewal","tags":["Renewal"]}"#)
        let meetings = Meetings(root: folder.root)
        let file = folder.root.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        let root = folder.root
        // On GCD's threads: the writers block, and Swift's own threads mustn't.
        let after = await withCheckedContinuation { (done: CheckedContinuation<[String]?, Never>) in
            DispatchQueue.global().async {
                let holding = DispatchSemaphore(value: 0)
                let other = DispatchGroup()
                DispatchQueue.global().async(group: other) {
                    holdingFolderLock(root) {
                        let read = readText(file)
                        holding.signal()
                        usleep(150_000)
                        try? writeAtomic(file, read.replacingOccurrences(of: #""Acme renewal""#, with: #""Acme renewal, retitled elsewhere""#))
                    }
                }
                holding.wait()
                try? meetings.addTag(rel, "Launch")
                other.wait()
                done.resume(returning: tryJSON(MeetingMeta.self, file).map { [$0.title ?? ""] + ($0.tags ?? []) })
            }
        }
        #expect(after == ["Acme renewal, retitled elsewhere", "Renewal", "Launch"])
    }

    /**
     * A meeting keeps its tags whenever Oatcake writes its meeting.json again: Rename…, a summary
     * template from Regenerate, Rename People…, a part carried on, and Check who's who… › Update
     * meeting, which writes the whole file again from what Oatcake knows.
     */
    @Test func tagsSurviveEveryRewrite() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-tags-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings")
        let voiceprints = tmp.appendingPathComponent("voiceprints.json")
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let meetings = Meetings(root: config.meetingsRoot)

        func recording(_ id: String, _ call: CallInfo, endedAt: String) throws -> Recording {
            let dir = recordings.appendingPathComponent(id)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try writeAtomic(dir.appendingPathComponent("call.json"), try encodeJSON(call))
            let analysis = Analysis(title: call.title, startedAt: call.startedAt, endedAt: endedAt,
                                    lines: [Line(speaker: me, start: 1, end: 2, text: "Shall we start?"), Line(speaker: "A", start: 5, end: 7, text: "The renewal is due.")],
                                    speakers: [SpeakerInfo(id: "A", seconds: 60, embedding: nil, suggestion: nil, quotes: [])],
                                    echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try writeAtomic(dir.appendingPathComponent("analysis.json"), try encodeJSON(analysis))
            return try #require(Recordings.get(id, recordings: recordings))
        }
        func save(_ rec: Recording, _ decisions: [String: Decision], unchecked: Bool = false, into existing: String? = nil) throws -> String {
            try saveMeeting(config, rec, decisions: decisions, folder: "", unchecked: unchecked, into: existing, voiceprints: voiceprints,
                            todoReminders: tmp.appendingPathComponent("todo-reminders.json"), afterSave: tmp.appendingPathComponent("after-save.json"))
        }
        func tags(_ rel: String) throws -> [String]? { try meetings.read(rel).meta.tags }

        let first = try recording("2026-11-09T10-00-00-000Z", CallInfo(title: "Acme renewal", folder: "", startedAt: "2026-11-09T10:00:00.000Z"),
                                  endedAt: "2026-11-09T10:30:00.000Z")
        var rel = try save(first, ["A": .name("")], unchecked: true)
        try meetings.addTag(rel, "Renewal")
        try meetings.addTag(rel, "Acme")

        rel = try meetings.retitle(rel, to: "Acme renewal call")
        #expect(try tags(rel) == ["Renewal", "Acme"])
        try meetings.setSummaryTemplate(rel, "Stand-up")
        #expect(try tags(rel) == ["Renewal", "Acme"])
        // Naming its voice later writes meeting.json whole.
        _ = try save(try #require(Recordings.get(first.id, recordings: recordings)), ["A": .name("Jane Doe")], into: rel)
        var meta = try meetings.read(rel).meta
        #expect(meta.participants == ["John Doe", "Jane Doe"] && meta.tags == ["Renewal", "Acme"] && meta.template == "Stand-up")
        try meetings.renameSpeakers(rel, ["Jane Doe": "Jane Smith"], me: config.myName, voiceprints: voiceprints)
        meta = try meetings.read(rel).meta
        #expect(meta.participants == ["John Doe", "Jane Smith"] && meta.tags == ["Renewal", "Acme"])

        let second = try recording("2026-11-09T10-40-00-000Z",
                                   CallInfo(title: "Acme renewal", folder: "", startedAt: "2026-11-09T10:40:00.000Z",
                                            carriesOn: CarryOn(meeting: rel, recording: first.id)),
                                   endedAt: "2026-11-09T10:50:00.000Z")
        #expect(try save(second, ["A": .name("Joe Bloggs")]) == rel)
        meta = try meetings.read(rel).meta
        #expect(meta.carriedOn?.count == 1 && meta.tags == ["Renewal", "Acme"])
        #expect(meetings.tree().find(rel)?.tags == ["Renewal", "Acme"])
    }

    /// The MCP server gives each meeting's tags, as the window shows them, in what browse and search
    /// return, and a meeting with none has no key.
    @Test func mcpResultsHaveTags() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        try folder.write("Clients/2026-11-09 1000 Acme renewal", .summary, "The renewal budget was agreed.",
                         meta: ##"{"title":"Acme renewal","startedAt":"2026-11-09T10:00:00.000Z","tags":["#Renewal","renewal","Q3 review"]}"##)
        try folder.write("2026-11-10 1000 Budget", .summary, "Budget only.", meta: #"{"title":"Budget"}"#)
        let mcp = try MeetingMCP(root: folder.root, approved: nil)
        for result in [mcp.call("browse_meetings", [:]), mcp.call("search_meetings", ["query": "budget"])] {
            let listed = try #require(result?["meetings"] as? [[String: Any]])
            #expect(listed.count == 2)
            let tagged = try #require(listed.first { $0["title"] as? String == "Acme renewal" })
            #expect(tagged["tags"] as? [String] == ["Renewal", "Q3 review"] && tagged["startedAt"] as? String == "2026-11-09T10:00:00.000Z")
            #expect(listed.first { $0["title"] as? String == "Budget" }?["tags"] == nil)
        }
    }
}
