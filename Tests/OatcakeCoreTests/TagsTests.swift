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
        try await whileAnotherProcessChanges(file, in: folder.root, { $0.replacingOccurrences(of: #""Acme renewal""#, with: #""Acme renewal, retitled elsewhere""#) }) {
            try meetings.addTag(rel, "Launch")
        }
        #expect(tryJSON(MeetingMeta.self, file).map { [$0.title ?? ""] + ($0.tags ?? []) } == ["Acme renewal, retitled elsewhere", "Renewal", "Launch"])
    }

    /**
     * A meeting keeps its tags, and the tags suggested for it, whenever Oatcake writes its meeting.json
     * again: Rename…, a summary template from Regenerate, Rename People…, a part carried on, and Check
     * who's who… › Update meeting, which writes the whole file again from what Oatcake knows.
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
        try meetings.suggestTags(rel, ["Pricing"])

        rel = try meetings.retitle(rel, to: "Acme renewal call")
        #expect(try tags(rel) == ["Renewal", "Acme"])
        try meetings.setSummaryTemplate(rel, "Stand-up")
        #expect(try tags(rel) == ["Renewal", "Acme"])
        // Naming its voice later writes meeting.json whole.
        _ = try save(try #require(Recordings.get(first.id, recordings: recordings)), ["A": .name("Jane Doe")], into: rel)
        var meta = try meetings.read(rel).meta
        #expect(meta.participants == ["John Doe", "Jane Doe"] && meta.tags == ["Renewal", "Acme"] && meta.template == "Stand-up")
        #expect(meta.suggestedTags == ["Pricing"])
        try meetings.renameSpeakers(rel, ["Jane Doe": "Jane Smith"], me: config.myName, voiceprints: voiceprints)
        meta = try meetings.read(rel).meta
        #expect(meta.participants == ["John Doe", "Jane Smith"] && meta.tags == ["Renewal", "Acme"])

        let second = try recording("2026-11-09T10-40-00-000Z",
                                   CallInfo(title: "Acme renewal", folder: "", startedAt: "2026-11-09T10:40:00.000Z",
                                            carriesOn: CarryOn(meeting: rel, recording: first.id)),
                                   endedAt: "2026-11-09T10:50:00.000Z")
        #expect(try save(second, ["A": .name("Joe Bloggs")]) == rel)
        meta = try meetings.read(rel).meta
        #expect(meta.carriedOn?.count == 1 && meta.tags == ["Renewal", "Acme"] && meta.suggestedTags == ["Pricing"])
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

    // MARK: Suggested tags

    /// A call of twenty minutes, in four paragraphs.
    static let transcript = """
        **[00:05] John Doe:** Morning. The renewal is up for March.

        **[04:10] Jane Doe:** I will send the new price list on Friday.

        **[12:30] John Doe:** Pricing stays as it is for a year.

        **[20:05] Jane Doe:** Agreed.

        """

    /// Answers as a model would: the summary, then the to-dos, the chapters and the tags as JSON.
    static func reply(_ request: StandIn.Request, tags: String) -> String {
        let user = request.messages.user
        if request.json["response_format"] == nil { return "## Renewal\n- Jane Doe will send the new price list on Friday.\n" }
        if user.contains(#"{"tags":"#) { return tags }
        return user.contains(#"{"chapters":"#) ? #"{"chapters":[]}"# : #"{"todos":[{"task":"send the new price list","owner":"Jane Doe","due":"Friday","at":"[04:10]"}]}"#
    }

    /// What the model suggests is text from a stranger: each tag is kept as a typed one is, spelt as the
    /// library spells it and once whatever its capitals and accents, and dropped when it isn't one.
    /// Three at most, and none the meeting has.
    @Test func suggestionsAreCheckedAsTypedTagsAre() throws {
        let known = ["Renewal", "Q3 review", "Café"]
        #expect(suggestedTags(##"{"tags":["#renewal"," q3   REVIEW ","Onboarding"]}"##, known: known, leaving: []) == ["Renewal", "Q3 review", "Onboarding"])
        #expect(suggestedTags(#"{"tags":["cafe","Café","CAFE","say \"hi\"","Acme\nrenewal"]}"#, known: known, leaving: []) == ["Café", "say hi", "Acme renewal"])
        // Three at most, counted once what isn't kept has gone.
        #expect(suggestedTags(#"{"tags":["renewal","Budget","budget","Hiring","Launch"]}"#, known: known, leaving: ["RENEWAL"]) == ["Budget", "Hiring", "Launch"])
        // Not tags: nothing left of one, a word for nothing, a sentence, or a character that hides some of
        // it or turns it round on screen.
        let long = String(repeating: "a", count: longestSuggestedTag + 1), longest = String(repeating: "a", count: longestSuggestedTag)
        let odd = ##"{"tags":["", "#", " ", "None", "n/a", "\##(long)", "re\u202Enewal", "zero\u200Bwidth", "bell\u0007", "\##(longest)"]}"##
        #expect(suggestedTags(odd, known: known, leaving: []) == [longest])
        // A reply that isn't the JSON asked for is told from one that suggests nothing.
        for unread in ["Renewal, budget", #"{"tags":"renewal"}"#, #"{"tags":[1,2]}"#, #"{"todos":[]}"#, ""] {
            #expect(suggestedTags(unread, known: known, leaving: []) == nil)
        }
        #expect(suggestedTags(#"{"tags":[]}"#, known: known, leaving: []) == [])
        #expect((try JSONSerialization.jsonObject(with: Data(tagsSchema.utf8))) is [String: Any])
    }

    /// The model is given the library's tags to reuse, those most meetings have first (A to Z on a tie),
    /// but the meeting's own and any it couldn't suggest back, and only so many.
    @Test func tagsGivenToReuseMostUsedFirst() {
        func meeting(_ path: String, _ tags: [String]) -> TreeNode { TreeNode(name: path, path: path, kind: .meeting, tags: tags) }
        let tree = TreeNode(name: "Meetings", path: "", kind: .folder, children: [
            meeting("a", ["renewal", "Acme"]), meeting("b", ["Renewal"]), meeting("c", ["Renewal", "launch"]),
            meeting("d", ["launch", "budget"]), meeting("e", [String(repeating: "a", count: longestSuggestedTag + 1)]),
        ])
        #expect(tagsToReuse(tree, leaving: []) == ["Renewal", "launch", "Acme", "budget"])
        #expect(tagsToReuse(tree, leaving: ["RENEWAL", "Budget"]) == ["launch", "Acme"])
        #expect(tagsToReuse(TreeNode(name: "Meetings", path: "", kind: .folder), leaving: []).isEmpty)
        let many = TreeNode(name: "Meetings", path: "", kind: .folder, children: (0..<40).map { meeting("m\($0)", ["Tag \($0)"] + ($0 < 3 ? ["Common"] : [])) })
        let given = tagsToReuse(many, leaving: [])
        #expect(given.count == tagsGivenToReuse && given.first == "Common" && Set(given).count == given.count)
        // Given as a list a tag with a comma in it can't break, nor one that ends with a backslash.
        #expect(tagsTask(reusing: ["Acme, Inc", "renewal"]).contains(#"["Acme, Inc", "renewal"]"#))
        #expect(tagsTask(reusing: [#"R&D\"#, "Q3/Q4"]).contains(#"["R&D\\", "Q3/Q4"]"#))
        #expect(!tagsTask(reusing: []).contains("already in use") && tagsTask(reusing: []).contains("at most 3"))
    }

    /// Suggestions are kept in meeting.json, with its other keys, until each is added or dismissed: adding
    /// one tags the meeting with it (spelt as the library spells it) and takes it out of the suggestions,
    /// in one change. A later summary's take their place. None the meeting has is kept, and a dismissed
    /// one can be suggested again.
    @Test func suggestionsKeptUntilAddedOrDismissed() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "2026-11-09 1000 Acme renewal"
        try folder.write(rel, .summary, "Agreed.", meta: #"{"title":"Acme renewal","tags":["Renewal"],"myOwnKey":{"kept":true}}"#)
        let meetings = Meetings(root: folder.root)
        let file = folder.root.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        func stored() throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]) }

        try meetings.suggestTags(rel, ["renewal", "Budget", "Hiring"])
        #expect(try meetings.read(rel).meta.suggestedTags == ["Budget", "Hiring"])
        // A later summary's take the place of those still there, so they don't pile up; the meeting's
        // tags are left as they are.
        try meetings.suggestTags(rel, ["Launch", "budget", "Hiring"])
        #expect(try meetings.read(rel).meta.suggestedTags == ["Launch", "budget", "Hiring"] && meetings.read(rel).meta.tags == ["Renewal"])

        let added = try meetings.addSuggestedTag(rel, "Hiring", spelledAs: ["hiring"])
        #expect(added.tags == ["Renewal", "hiring"] && added.suggested == ["Launch", "budget"])
        let dismissed = try meetings.dismissSuggestedTag(rel, "BUDGET")
        #expect(dismissed.tags == ["Renewal", "hiring"] && dismissed.suggested == ["Launch"])
        var meta = try stored()
        #expect(meta["tags"] as? [String] == ["Renewal", "hiring"] && meta["suggestedTags"] as? [String] == ["Launch"])
        #expect((meta["myOwnKey"] as? [String: Bool])?["kept"] == true && meta["title"] as? String == "Acme renewal")
        // Tagged by hand meanwhile: it isn't shown as a suggestion, and goes at the next change.
        try meetings.addTag(rel, "launch")
        try meetings.dismissSuggestedTag(rel, "Something else")
        meta = try stored()
        #expect(meta["suggestedTags"] == nil && meta["tags"] as? [String] == ["Renewal", "hiring", "launch"])
        // Dismissing isn't remembered.
        try meetings.suggestTags(rel, ["Budget"])
        #expect(try meetings.read(rel).meta.suggestedTags == ["Budget"])

        // A list of another type, from a hand edit, isn't written over; nor is a file that isn't JSON.
        try #"{"title":"Acme renewal","suggestedTags":"Budget"}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: OatcakeError.self) { try meetings.suggestTags(rel, ["Launch"]) }
        #expect(throws: OatcakeError.self) { try meetings.addSuggestedTag(rel, "Budget") }
        #expect(readText(file) == #"{"title":"Acme renewal","suggestedTags":"Budget"}"#)
        try "{".write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: OatcakeError.self) { try meetings.dismissSuggestedTag(rel, "Budget") }
    }

    /// The summary's suggestions are stored once the MCP server, another process, has finished its change
    /// to the meeting (holdingFolderLock), and in meeting.json as that change left it.
    @Test func suggestionsTakeTheFolderLock() async throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "2026-11-09 1000 Acme renewal"
        try folder.write(rel, .summary, "Agreed.", meta: #"{"title":"Acme renewal","tags":["Renewal"]}"#)
        let meetings = Meetings(root: folder.root)
        let file = folder.root.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        try await whileAnotherProcessChanges(file, in: folder.root, { $0.replacingOccurrences(of: #"["Renewal"]"#, with: #"["Renewal","Budget"]"#) }) {
            writeSuggestedTags(["Budget", "Pricing"], meetings: meetings, meeting: rel)
        }
        // The tag added over MCP stays, and isn't suggested.
        let after = tryJSON(MeetingMeta.self, file)
        #expect(after?.tags == ["Renewal", "Budget"] && after?.suggestedTags == ["Pricing"])
    }

    /**
     * Writing a summary asks a fourth thing of the same transcript: tags, given the library's to reuse
     * but the meeting's own. They're kept as suggestions, spelt as the library spells them, and the
     * meeting's tags don't change. Regenerate Summary asks again, and its suggestions take the place of
     * those still there; Regenerate To-dos doesn't ask, and a summary that wasn't asked leaves them.
     */
    @Test func summarySuggestsTags() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Clients/2026-11-09 1000 Acme renewal"
        try meetings.write("2026-11-02 1000 Kick-off", .summary, "Agreed.", meta: #"{"title":"Kick-off","tags":["Renewal","Acme"]}"#)
        try meetings.write("2026-11-03 1000 Follow-up", .summary, "Agreed.", meta: #"{"title":"Follow-up","tags":["renewal","Pricing"]}"#)
        try meetings.write(rel, .transcript, Self.transcript, meta: #"{"title":"Acme renewal","participants":["John Doe","Jane Doe"],"tags":["Acme"]}"#)
        let tags = Locked(#"{"tags":["RENEWAL","acme","Contracts"]}"#)
        let server = try await StandIn.model { Self.reply($0, tags: tags.value) }
        var config = server.config
        config.outputDir = meetings.root.path
        config.tagsEnabled = true
        let store = Meetings(root: meetings.root)
        func asked() -> [StandIn.Request] { server.requests.filter { $0.messages.user.contains(#"{"tags":"#) } }

        try await writeSummary(config, meeting: rel)
        var files = try store.read(rel)
        #expect(files.summary == "## Renewal\n- Jane Doe will send the new price list on Friday.\n")
        #expect(files.todo == "- [ ] Send the new price list — Jane Doe — due Friday — [04:10]\n")
        #expect(files.meta.suggestedTags == ["Renewal", "Contracts"] && files.meta.tags == ["Acme"])
        // After the same transcript as the summary, held to the tags' shape, with the summary's reasoning
        // switch; given the tags in use most used first, but the meeting's own.
        #expect(server.requests.count == 4 && asked().count == 1)
        let request = asked()[0], summary = server.requests[0]
        let shared = try #require(summary.messages.user.range(of: "Agreed.\n\n")).upperBound
        #expect(request.messages.user.hasPrefix(summary.messages.user[..<shared]) && request.messages.system == summary.messages.system)
        #expect(request.messages.user.contains(#"["Renewal", "Pricing"]"#))
        #expect(String(decoding: request.body, as: UTF8.self).contains(tagsSchema))

        // Regenerate To-dos asks for none.
        let todos = try await draftSummary(config, meeting: rel, only: .todos)
        #expect(todos.suggestedTags == nil && asked().count == 1)
        // Regenerate Summary asks again: its suggestions take the place of those still there. One the
        // meeting was tagged with while the model wrote isn't suggested, and its tags stay as they are.
        tags.value = #"{"tags":["Pricing","Contracts"]}"#
        let again = try await draftSummary(config, meeting: rel, only: .summary)
        #expect(asked().count == 2 && again.suggestedTags == ["Pricing", "Contracts"])
        try store.addTag(rel, "contracts")
        try writeRegenerated(.summary, again, config: config, meeting: rel, previous: files.summary)
        files = try store.read(rel)
        #expect(files.meta.suggestedTags == ["Pricing"] && files.meta.tags == ["Acme", "contracts"])
        // A summary that wasn't asked for tags (Change Summary…) leaves those still there.
        var changed = SummaryDraft(summary: "## Renewal\n- Changed.\n", todo: "")
        changed.addsYourNotes = false
        try writeRegenerated(.summary, changed, config: config, meeting: rel, previous: files.summary)
        files = try store.read(rel)
        #expect(files.summary == changed.summary && files.meta.suggestedTags == ["Pricing"])
        // A new summary that suggests none leaves none.
        tags.value = #"{"tags":[]}"#
        let none = try await draftSummary(config, meeting: rel, only: .summary)
        try writeRegenerated(.summary, none, config: config, meeting: rel, previous: files.summary)
        files = try store.read(rel)
        #expect(none.suggestedTags == [] && files.meta.suggestedTags == nil && files.meta.tags == ["Acme", "contracts"])
    }

    /// Tags turned off: none are asked for, and the tags and suggestions a meeting has are left as they are.
    @Test func noSuggestionsWhenTagsAreOff() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Acme renewal"
        let meta = #"{"participants":["John Doe","Jane Doe"],"suggestedTags":["Pricing"],"tags":["Acme"],"title":"Acme renewal"}"#
        try meetings.write(rel, .transcript, Self.transcript, meta: meta)
        let server = try await StandIn.model { Self.reply($0, tags: #"{"tags":["Contracts"]}"#) }
        var config = server.config
        config.outputDir = meetings.root.path
        config.tagsEnabled = false
        try await writeSummary(config, meeting: rel)
        #expect(server.requests.count == 3 && !server.requests.contains { $0.messages.user.contains(#"{"tags":"#) })
        #expect(readText(meetings.root.appendingPathComponent(rel).appendingPathComponent("meeting.json")) == meta)
    }

    /// The summary and its to-dos never wait on or fail for the tags: a request for them that fails, or
    /// a reply that isn't the JSON asked for, only means there are no new suggestions, and those still
    /// there stay. A reply with no tags that can be suggested is none.
    @Test func summarySurvivesFailedTags() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Acme renewal"
        try meetings.write(rel, .transcript, Self.transcript, meta: #"{"title":"Acme renewal","participants":["John Doe","Jane Doe"],"suggestedTags":["Pricing"]}"#)
        let store = Meetings(root: meetings.root)
        let failing = try await StandIn { request in
            request.messages.user.contains(#"{"tags":"#) ? StandIn.Response(status: 500, body: Data("out of memory".utf8)) : .chat(Self.reply(request, tags: ""))
        }
        var config = failing.config
        config.outputDir = meetings.root.path
        config.tagsEnabled = true
        try await writeSummary(config, meeting: rel)
        var files = try store.read(rel)
        #expect(failing.requests.count == 4 && files.summary.hasPrefix("## Renewal") && files.todo.hasPrefix("- [ ] Send the new price list"))
        #expect(files.meta.suggestedTags == ["Pricing"])

        // Replies that aren't the tags asked for: prose, other JSON, tags of the wrong type; then one with
        // nothing usable, which leaves no suggestions.
        let replies: [(String, [String]?)] = [("Sure! Renewal and pricing.", ["Pricing"]), (#"{"todos":[]}"#, ["Pricing"]),
                                              (#"{"tags":"renewal"}"#, ["Pricing"]), (#"{"tags":["none",""]}"#, nil)]
        for (unread, left) in replies {
            for file in ["summary.md", "todo.md"] { try FileManager.default.removeItem(at: meetings.root.appendingPathComponent(rel).appendingPathComponent(file)) }
            let server = try await StandIn.model { Self.reply($0, tags: unread) }
            config.llm.own.baseUrl = server.address + "/v1"
            try await writeSummary(config, meeting: rel)
            files = try store.read(rel)
            #expect(files.summary.hasPrefix("## Renewal") && files.todo.hasPrefix("- [ ] Send the new price list") && files.meta.suggestedTags == left)
        }
    }

    /**
     * The tags' task is counted in the room a summary's requests need, as the others are (see
     * SummaryTests.eachRequestCountedAsItIsSent). With a library whose tags make it the longest task, a
     * call that just fits the room the other tasks leave is done in two parts, and no request asks
     * for more than the window: counted without it, the call went in one request, and the tags'
     * request was over the window by what their task is longer. They're asked for once, with the
     * first part.
     */
    @Test func tagsTaskCountedInTheRoom() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        for i in 0..<tagsGivenToReuse {
            try meetings.write("Earlier/2026-10-\(String(format: "%02d", i + 1)) 1000 Call \(i)", .summary, "Agreed.",
                               meta: #"{"title":"Call \#(i)","tags":["A tag kept to reuse, as number \#(i + 10)"]}"#)
        }
        let server = try await StandIn.model { Self.reply($0, tags: #"{"tags":["Planning"]}"#) }
        var config = server.config
        config.outputDir = meetings.root.path
        config.tagsEnabled = true
        let window = 16_384
        config.llm.own.context = window
        let task = tagsTask(reusing: tagsToReuse(Meetings(root: meetings.root).tree(), leaving: []))
        let others = [config.summaryTask + "\n" + summaryTimesFormat, config.todosTask, chaptersTask(atMost: maxChapters)].map { LocalModels.tokens(in: $0) }
        #expect(others.allSatisfy { $0 + 150 < LocalModels.tokens(in: task) })

        // The system message, as a short call's summary is asked with it.
        try meetings.write("2026-11-08 1000 Catch-up", .transcript, "**[00:05] Jane Doe:** Morning.\n", meta: #"{"title":"Catch-up"}"#)
        _ = try await draftSummary(config, meeting: "2026-11-08 1000 Catch-up")
        let system = try #require(server.requests.first).messages.system
        // The room for the transcript with every task but the tags': long turns, then short ones, fill
        // it to within a few tokens.
        let lead = "Meeting: Planning\nParticipants: Jane Doe\n\nTranscript ([mm:ss] is the time into the call)"
        let room = window - LocalModels.tokens(in: lead + ":\n\n\n") - (LocalModels.tokens(in: system) + others.max()! + replyTokens + 200)
        var turns: [String] = []
        func fits(_ more: String) -> Bool { splitTranscript((turns + [more]).joined(separator: "\n\n"), tokens: room).count == 1 }
        func turn(_ said: String) -> String { "**[\(clock(Double(turns.count) * 30))] Jane Doe:** \(said)" }
        while fits(turn(String(repeating: "We went through the plan for the quarter. ", count: 40))) {
            turns.append(turn(String(repeating: "We went through the plan for the quarter. ", count: 40)))
        }
        while fits(turn("Agreed.")) { turns.append(turn("Agreed.")) }
        let rel = "2026-11-09 1000 Planning"
        try meetings.write(rel, .transcript, turns.joined(separator: "\n\n") + "\n", meta: #"{"title":"Planning","participants":["Jane Doe"]}"#)
        let before = server.requests.count

        let draft = try await draftSummary(config, meeting: rel)
        let sent = server.requests[before...]
        #expect(sent.contains { $0.messages.user.contains(", part 2 of 2:") } && draft.suggestedTags == ["Planning"])
        #expect(sent.filter { $0.messages.user.contains(#"{"tags":"#) }.map { $0.messages.user.contains(", part 1 of 2:") } == [true])
        for request in sent {
            let (system, user) = request.messages
            let reply = try #require(request.json["max_tokens"] as? Int)
            #expect(LocalModels.tokens(in: system) + LocalModels.tokens(in: user) + reply + 200 <= window)
        }
    }
}
