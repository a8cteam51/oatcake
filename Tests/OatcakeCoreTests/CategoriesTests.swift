import Foundation
@testable import OatcakeCore
import Testing

@Suite struct CategoriesTests {
    /// When a brief or an answer is asked for, and where: a link to a meeting writes its date for the region.
    let november = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
    let american = Locale(identifier: "en_US")

    private func meta(_ title: String, _ day: String, category: String? = nil, series: String? = nil) -> String {
        let more = [category.map { #","category":"\#($0)""# }, series.map { #","series":"\#($0)""# }].compactMap { $0 }.joined()
        return #"{"title":"\#(title)","startedAt":"\#(localISO("2026-\(day) 10:00"))"\#(more)}"#
    }

    private func meeting(_ path: String, _ category: String?) -> TreeNode {
        TreeNode(name: (path as NSString).lastPathComponent, path: path, kind: .meeting, category: category)
    }

    /// A category is kept as a tag is, and is one category whatever its capitals and accents, spelt as
    /// the meetings that have it spell it. The categories in use are each meeting's, once, A to Z.
    @Test func categoriesAreKeptAsTagsAre() {
        #expect(keptCategory("  Acme   renewal\t") == "Acme renewal")
        #expect(keptCategory("“Acme” \"renewal\"") == "Acme renewal" && keptCategory("#Acme") == "Acme")
        #expect(keptCategory(nil) == nil && keptCategory("") == nil && keptCategory(" \"\" ") == nil)
        // One that other meetings have takes their spelling, so it isn't two categories.
        #expect(keptCategory("ACME", spelledAs: ["Acme", "Hiring"]) == "Acme" && keptCategory("cafe", spelledAs: ["Café"]) == "Café")
        #expect(keptCategory("Launch", spelledAs: ["Acme"]) == "Launch")

        let tree = TreeNode(name: "Meetings", path: "", kind: .folder, children: [
            TreeNode(name: "Clients", path: "Clients", kind: .folder, children: [
                meeting("Clients/a", "acme"), meeting("Clients/b", "Acme"), meeting("Clients/c", "Acme"),
            ]),
            meeting("d", "Hiring"), meeting("e", nil), meeting("f", "Café"),
        ])
        // Spelt as most meetings spell it.
        #expect(categoriesInUse(tree) == ["Acme", "Café", "Hiring"])
        #expect(categoriesInUse(TreeNode(name: "Meetings", path: "", kind: .folder)).isEmpty)
        // A meeting's own category isn't what its new spelling is held to: one only it has can be respelt.
        #expect(categoriesInUse(tree, besides: "d") == ["Acme", "Café"] && categoriesInUse(tree, besides: "Clients/a") == ["Acme", "Café", "Hiring"])
        #expect(keptCategory("hiring", spelledAs: categoriesInUse(tree, besides: "d")) == "hiring")
        // Completed as a tag is: those that start with what's typed first, and not the one it has.
        #expect(tagSuggestions("c", from: categoriesInUse(tree), leaving: []) == ["Café", "Acme"])
        #expect(tagSuggestions("ac", from: categoriesInUse(tree), leaving: ["ACME"]).isEmpty)
    }

    /// `category:` reads as `tag:` does, and finds the meetings whose category is that, the whole of
    /// it, whatever its capitals or accents. A chip's search finds its own category.
    @Test func categoryFilter() {
        let filtered = SearchQuery(#"CATEGORY:Acme budget category:"acme   renewal" tag:launch"#)
        #expect(filtered.terms == ["budget"] && filtered.categories == ["Acme", "acme renewal"] && filtered.tags == ["launch"])
        let alone = SearchQuery("category:acme")
        #expect(alone.terms.isEmpty && !alone.isEmpty)
        #expect(SearchQuery("category:").isEmpty && SearchQuery("category:\"\"").isEmpty)
        // Find has no meetings to narrow: it's a word there.
        #expect(SearchQuery("category:acme", filters: false).terms == ["category:acme"])

        let renewal = TreeNode(name: "2026-11-09 1000 Renewal", path: "Clients/2026-11-09 1000 Renewal", kind: .meeting,
                               participants: ["John Doe", "Jane Doe"], tags: ["pricing"], category: "Acme Café")
        let planning = TreeNode(name: "2026-11-06 1400 Planning", path: "2026-11-06 1400 Planning", kind: .meeting, tags: ["Acme Café"])
        #expect(SearchQuery(#"category:"acme cafe""#).admits(renewal) && SearchQuery(#"category:“ACME CAFÉ”"#).admits(renewal))
        // The whole category: not part of it. And not a tag of the same name, nor a meeting with none.
        #expect(!SearchQuery("category:acme").admits(renewal) && !SearchQuery(#"category:"acme cafe""#).admits(planning))
        #expect(!SearchQuery(#"tag:"acme cafe""#).admits(renewal))
        // With the other filters, every one has to hold; a meeting has one category, so two never do.
        #expect(SearchQuery(#"category:"acme cafe" tag:pricing with:jane folder:clients"#).admits(renewal))
        #expect(!SearchQuery(#"category:"acme cafe" with:joe"#).admits(renewal) && !SearchQuery(#"category:"acme cafe" category:hiring"#).admits(renewal))

        for category in ["Acme", "Acme renewal", "R&D"] {
            #expect(categorySearch(category) == (category.contains(" ") ? "category:\"\(category)\"" : "category:\(category)"))
            #expect(SearchQuery(categorySearch(category)).categories == [category] && SearchQuery(categorySearch(category)).terms.isEmpty)
        }
    }

    /// Giving a meeting a category rewrites meeting.json with its other keys kept, those Oatcake
    /// doesn't know included, and taking it away leaves no key. The tree reads it as it's kept.
    @Test func settingAndClearingKeepTheOtherKeys() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "2026-11-09 1000 Acme renewal"
        try folder.write(rel, .summary, "Agreed.", meta: #"{"title":"Acme renewal","tags":["Renewal"],"myOwnKey":{"kept":true}}"#)
        try folder.write("2026-11-10 1000 By hand", .summary, "Agreed.", meta: ##"{"title":"By hand","category":" #Acme  Café "}"##)
        let meetings = Meetings(root: folder.root)
        let file = folder.root.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        func stored() throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]) }
        #expect(meetings.tree().find(rel)?.category == nil && meetings.tree().find("2026-11-10 1000 By hand")?.category == "Acme Café")

        #expect(try meetings.setCategory(rel, "  acme   CAFE ", spelledAs: categoriesInUse(meetings.tree())) == "Acme Café")
        var meta = try stored()
        #expect(meta["category"] as? String == "Acme Café" && meta["tags"] as? [String] == ["Renewal"] && meta["title"] as? String == "Acme renewal")
        #expect((meta["myOwnKey"] as? [String: Bool])?["kept"] == true && readText(file).hasSuffix("}\n"))
        #expect(try meetings.read(rel).meta.category == "Acme Café" && meetings.tree().find(rel)?.category == "Acme Café")
        // Another takes its place: a meeting has one.
        #expect(try meetings.setCategory(rel, "Hiring") == "Hiring" && stored()["category"] as? String == "Hiring")
        #expect(try meetings.setCategory(rel, nil) == nil)
        meta = try stored()
        #expect(meta["category"] == nil && meta["tags"] as? [String] == ["Renewal"] && meta["myOwnKey"] != nil)
        // Nothing left of what's typed is none.
        try meetings.setCategory(rel, "Hiring")
        #expect(try meetings.setCategory(rel, " \"\" ") == nil && stored()["category"] == nil)

        // A category of another type, from a hand edit, isn't written over; nor is a file that isn't JSON.
        try #"{"title":"Acme renewal","category":["Acme"]}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: OatcakeError.self) { try meetings.setCategory(rel, "Hiring") }
        #expect(readText(file) == #"{"title":"Acme renewal","category":["Acme"]}"#)
        try "{".write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: OatcakeError.self) { try meetings.setCategory(rel, "Hiring") }
        #expect(throws: OatcakeError.self) { try meetings.setCategory("", "Hiring") }
    }

    /// A category given from the window waits for the MCP server, another process, to finish its change
    /// to the meeting (holdingFolderLock), and is written to meeting.json as that change left it.
    @Test func settingACategoryTakesTheFolderLock() async throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "2026-11-09 1000 Acme renewal"
        try folder.write(rel, .summary, "Agreed.", meta: #"{"title":"Acme renewal","tags":["Renewal"]}"#)
        let meetings = Meetings(root: folder.root)
        let file = folder.root.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        try await whileAnotherProcessChanges(file, in: folder.root, { $0.replacingOccurrences(of: #"["Renewal"]"#, with: #"["Renewal","Budget"]"#) }) {
            try meetings.setCategory(rel, "Acme")
        }
        let after = tryJSON(MeetingMeta.self, file)
        #expect(after?.tags == ["Renewal", "Budget"] && after?.category == "Acme")
    }

    /// A series' next call starts in the category its latest saved meeting has, none included. A call
    /// with no series inherits nothing, whatever its title.
    @Test func aSeriesNextCallStartsInItsCategory() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let weekly = "series-acme-weekly", other = "series-john-smith"
        try meetings.write("Acme/2026-11-02 1000 Weekly", .summary, "- Older.\n", meta: meta("Acme weekly", "11-02", category: "Old name", series: weekly))
        try meetings.write("Acme/2026-11-09 1000 Weekly", .summary, "- Latest.\n", meta: meta("Acme weekly", "11-09", category: "Acme", series: weekly))
        try meetings.write("2026-11-10 1000 1-1", .summary, "- Someone else's.\n", meta: meta("1:1", "11-10", category: "Hiring", series: other))
        // From before series were kept: it has the title, so it's the series' while that has none of its own.
        try meetings.write("2026-11-03 1000 Board", .summary, "- Board.\n", meta: meta("Board", "11-03", category: "Governance"))
        let lib = Meetings(root: meetings.root)
        var tree = lib.tree()

        #expect(suggestedCategory(for: "Acme weekly", series: weekly, in: tree) == "Acme")
        // Whatever the call is called now.
        #expect(suggestedCategory(for: "Renamed", series: weekly, in: tree) == "Acme")
        #expect(suggestedCategory(for: "1:1", series: "series-jane-doe", in: tree) == nil)
        #expect(suggestedCategory(for: "Board", series: "series-board", in: tree) == "Governance")
        // No series: a one-off event, or no event. Nothing is inherited, though meetings have its title.
        #expect(suggestedCategory(for: "Acme weekly", series: nil, in: tree) == nil && suggestedCategory(for: "Board", series: nil, in: tree) == nil)
        #expect(suggestedCategory(for: "Acme weekly", series: weekly, in: nil) == nil)
        // Taken away from the latest: the next call has none, not the one before's.
        try lib.setCategory("Acme/2026-11-09 1000 Weekly", nil)
        tree = lib.tree()
        #expect(suggestedCategory(for: "Acme weekly", series: weekly, in: tree) == nil)
    }

    /**
     * A recording keeps its category in call.json, and its meeting is saved with it. After that the
     * meeting's own is what's kept, none included, whenever Oatcake writes its meeting.json again:
     * Rename…, a move, a summary written again and its template, Rename People…, a part carried on,
     * and Check who's who… › Update meeting, which writes the whole file again from what Oatcake knows.
     */
    @Test func categorySurvivesEveryRewrite() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-category-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings")
        let voiceprints = tmp.appendingPathComponent("voiceprints.json")
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try fm.createDirectory(at: config.meetingsRoot.appendingPathComponent("Clients"), withIntermediateDirectories: true)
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
        func category(_ rel: String) throws -> String? { try meetings.read(rel).meta.category }

        // As Record a call started it: the category is the recording's until it's saved.
        let first = try recording("2026-11-09T10-00-00-000Z",
                                  CallInfo(title: "Acme renewal", folder: "", startedAt: "2026-11-09T10:00:00.000Z", category: "Acme"),
                                  endedAt: "2026-11-09T10:30:00.000Z")
        #expect(first.category == "Acme")
        var rel = try save(first, ["A": .name("")], unchecked: true)
        #expect(try category(rel) == "Acme")
        // A call with none is saved with none.
        let plain = try recording("2026-11-08T10-00-00-000Z", CallInfo(title: "Catch-up", folder: "", startedAt: "2026-11-08T10:00:00.000Z"),
                                  endedAt: "2026-11-08T10:30:00.000Z")
        let plainRel = try save(plain, ["A": .name("Jane Doe")])
        #expect(try plain.category == nil && category(plainRel) == nil && !readText(config.meetingsRoot.appendingPathComponent(plainRel + "/meeting.json")).contains("category"))

        // Changed on the meeting since: that's the one kept from here on, not the recording's.
        try meetings.setCategory(rel, "Renewals")
        rel = try meetings.retitle(rel, to: "Acme renewal call")
        rel = try meetings.move(rel, into: "Clients")
        try meetings.setSummaryTemplate(rel, "Stand-up")
        #expect(try category(rel) == "Renewals")
        // A summary written again, with the tags it suggests.
        var draft = SummaryDraft(summary: "## Renewal\n- Agreed.\n", todo: "")
        draft.suggestedTags = ["Pricing"]
        try writeRegenerated(.summary, draft, config: config, meeting: rel, previous: "")
        #expect(try meetings.read(rel).summary.hasPrefix("## Renewal") && category(rel) == "Renewals")
        // Naming its voice later writes meeting.json whole.
        _ = try save(try #require(Recordings.get(first.id, recordings: recordings)), ["A": .name("Jane Doe")], into: rel)
        var saved = try meetings.read(rel).meta
        #expect(saved.participants == ["John Doe", "Jane Doe"] && saved.category == "Renewals" && saved.suggestedTags == ["Pricing"])
        try meetings.renameSpeakers(rel, ["Jane Doe": "Jane Smith"], me: config.myName, voiceprints: voiceprints)
        #expect(try category(rel) == "Renewals")

        let second = try recording("2026-11-09T10-40-00-000Z",
                                   CallInfo(title: "Acme renewal", folder: "", startedAt: "2026-11-09T10:40:00.000Z", category: "Acme",
                                            carriesOn: CarryOn(meeting: rel, recording: first.id)),
                                   endedAt: "2026-11-09T10:50:00.000Z")
        #expect(try save(second, ["A": .name("Joe Bloggs")]) == rel)
        saved = try meetings.read(rel).meta
        #expect(saved.carriedOn?.count == 1 && saved.category == "Renewals" && meetings.tree().find(rel)?.category == "Renewals")

        // Taken away, it stays away when its voices are named again: the recording's isn't put back.
        try meetings.setCategory(plainRel, "Hiring")
        try meetings.setCategory(plainRel, nil)
        let third = try recording("2026-11-07T10-00-00-000Z",
                                  CallInfo(title: "Planning", folder: "", startedAt: "2026-11-07T10:00:00.000Z", category: "Acme"),
                                  endedAt: "2026-11-07T10:30:00.000Z")
        let thirdRel = try save(third, ["A": .name("")], unchecked: true)
        try meetings.setCategory(thirdRel, nil)
        _ = try save(try #require(Recordings.get(third.id, recordings: recordings)), ["A": .name("Jane Doe")], into: thirdRel)
        #expect(try category(thirdRel) == nil && meetings.read(thirdRel).meta.participants == ["John Doe", "Jane Doe"])
    }

    /// A folder's Apply Category takes in the meetings in the folders inside it, and none outside. The
    /// question is asked with how many would change and how many of those have another category now.
    /// A meeting whose meeting.json can't be read is skipped, left as it was, and the rest change.
    @Test func applyingACategoryToAFolder() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let kickoff = "Clients/2026-11-02 1000 Kickoff", pricing = "Clients/Acme/2026-11-09 1000 Pricing", legal = "Clients/Acme/Legal/2026-11-10 1000 Contract"
        let already = "Clients/2026-11-11 1000 Renewal", broken = "Clients/Acme/2026-11-12 1000 Broken", outside = "Team/2026-11-12 1000 Weekly sync"
        try folder.write(kickoff, .summary, "Agreed.", meta: #"{"title":"Kickoff","myOwnKey":true}"#)
        try folder.write(pricing, .summary, "Agreed.", meta: #"{"title":"Pricing","category":"Sales"}"#)
        try folder.write(legal, .summary, "Agreed.", meta: #"{"title":"Contract","category":"Legal"}"#)
        try folder.write(already, .summary, "Agreed.", meta: #"{"title":"Renewal","category":"acme"}"#)
        try folder.write(broken, .summary, "Agreed.", meta: "{")
        try folder.write(outside, .summary, "Agreed.", meta: #"{"title":"Weekly sync","category":"Team"}"#)
        let meetings = Meetings(root: folder.root)
        func clients() throws -> TreeNode { try #require(meetings.tree().find("Clients")) }
        func category(_ rel: String) throws -> String? { try meetings.read(rel).meta.category }

        // Every meeting below that isn't in it already, whatever its capitals; two of them have another now.
        let change = categoryChange(in: try clients(), to: " ACME ")
        #expect(Set(change.meetings) == [kickoff, pricing, legal, broken] && change.replacing == 2)
        #expect(categoryChange(in: try #require(meetings.tree().find("Clients/Acme")), to: "Acme").meetings.count == 3)
        // Spelt as the meetings that have it spell it; the one that can't be read is skipped, as it was.
        let skipped = meetings.setCategory(of: change.meetings, to: "ACME", spelledAs: categoriesInUse(meetings.tree()))
        #expect(skipped == [broken] && readText(folder.root.appendingPathComponent(broken + "/meeting.json")) == "{")
        for rel in [kickoff, pricing, legal, already] { #expect(try category(rel) == "acme") }
        #expect(try category(outside) == "Team")
        #expect(try #require(JSONSerialization.jsonObject(with: Data(contentsOf: folder.root.appendingPathComponent(kickoff + "/meeting.json"))) as? [String: Any])["myOwnKey"] as? Bool == true)
        // Applied again, only the one that couldn't be read is left to change.
        #expect(categoryChange(in: try clients(), to: "Acme").meetings == [broken])
        #expect(categoryChange(in: try clients(), to: "Acme").replacing == 0)

        // None: taken from those that have one, in the folders inside it too. One with none isn't counted.
        try meetings.setCategory(kickoff, nil)
        let clearing = categoryChange(in: try clients(), to: nil)
        #expect(Set(clearing.meetings) == [pricing, legal, already] && clearing.replacing == 3)
        #expect(meetings.setCategory(of: clearing.meetings, to: nil).isEmpty)
        for rel in [kickoff, pricing, legal, already] { #expect(try category(rel) == nil) }
        #expect(try category(outside) == "Team" && categoryChange(in: try clients(), to: nil).meetings.isEmpty)
        // A meeting put in the folder afterwards isn't changed: nothing is kept of what was applied.
        #expect(categoriesInUse(meetings.tree()) == ["Team"])
        // An empty folder, or one whose meetings have gone: nothing to change, and one gone is skipped.
        try FileManager.default.createDirectory(at: folder.root.appendingPathComponent("Empty"), withIntermediateDirectories: true)
        #expect(categoryChange(in: try #require(meetings.tree().find("Empty")), to: "Acme").meetings.isEmpty)
        #expect(meetings.setCategory(of: ["Clients/2026-11-20 1000 Gone", kickoff], to: "Acme") == ["Clients/2026-11-20 1000 Gone"])
        #expect(try category(kickoff) == "Acme")
    }

    // MARK: A brief

    private func weekly(_ day: String) -> String { "Acme/2026-\(day) 1000 Weekly" }
    private let pricing = "Clients/2026-11-12 1000 Acme pricing", kickoff = "Clients/2026-11-05 1000 Acme kickoff"
    private let legal = "Clients/2026-11-13 1000 Acme legal", board = "2026-11-14 1000 Board"
    private let series = "series-acme-weekly"

    /// A weekly call in the category Acme, and that category's other meetings: two with a summary and,
    /// newest, one without. Another category's meeting is beside them.
    private func library() throws -> TestMeetings {
        let meetings = TestMeetings()
        for day in ["11-02", "11-09"] {
            try meetings.write(weekly(day), .summary, "## Offsite\n- Planned on \(day).\n", meta: meta("Acme weekly", day, category: "Acme", series: series))
        }
        try meetings.write(pricing, .summary, "## Pricing\n- The price list is owed to Acme.\n", meta: meta("Acme pricing", "11-12", category: "acme", series: "series-pricing"))
        try meetings.write(pricing, .todo, "- [ ] Send the price list — Jane Doe\n")
        try meetings.write(kickoff, .summary, "- Kicked off.\n", meta: meta("Acme kickoff", "11-05", category: "Acme"))
        try meetings.write(legal, .transcript, "**[00:00] Jane Doe:** Morning.\n", meta: meta("Acme legal", "11-13", category: "Acme"))
        try meetings.write(board, .summary, "- The board met.\n", meta: meta("Board", "11-14", category: "Board"))
        return meetings
    }

    /// A call's brief also reads the latest one meeting with a summary among the others in its
    /// category: never one of its own series, which it reads already, and none without a category.
    /// It's there to write a brief from when the series has no summary of its own.
    @Test func whichMeetingOfTheCategory() throws {
        let meetings = try library()
        defer { meetings.remove() }
        let lib = Meetings(root: meetings.root)
        let tree = lib.tree()
        let earlier = earlierMeetings(in: tree, title: "Acme weekly", series: series).map(\.path)
        #expect(earlier == [weekly("11-09"), weekly("11-02")])

        // The category's other meetings, newest first, whatever its capitals: not the call's own.
        let others = categoryMeetings(in: tree, category: "ACME", besides: earlier)
        #expect(others == [legal, pricing, kickoff])
        #expect(categoryMeetings(in: tree, category: nil, besides: earlier).isEmpty && categoryMeetings(in: tree, category: " ", besides: earlier).isEmpty)
        #expect(categoryMeetings(in: tree, category: "Hiring", besides: earlier).isEmpty)
        // The series' own as now, then the latest one of the others with a summary.
        #expect(briefCategoryMeetings == 1)
        #expect(briefSources(lib, earlier: earlier) == [weekly("11-09"), weekly("11-02")])
        #expect(briefSources(lib, earlier: earlier, inCategory: others) == [weekly("11-09"), weekly("11-02"), pricing])
        // A category whose only meetings are the call's own adds none.
        try lib.setCategory(weekly("11-09"), "Weekly only")
        #expect(categoryMeetings(in: lib.tree(), category: "Weekly only", besides: earlier).isEmpty)
        try lib.setCategory(weekly("11-09"), "Acme")

        // A series with no meeting of its own yet, started in the category: the brief is offered from it.
        let new = earlierMeetings(in: tree, title: "Acme monthly", series: "series-acme-monthly").map(\.path)
        let all = categoryMeetings(in: tree, category: "Acme", besides: new)
        #expect(new.isEmpty && all == [legal, pricing, weekly("11-09"), kickoff, weekly("11-02")])
        #expect(briefSources(lib, earlier: new, inCategory: all) == [pricing])
        #expect(briefSources(lib, earlier: new, inCategory: categoryMeetings(in: tree, category: "Hiring", besides: new)).isEmpty)
        // No further back than the latest eight of them, as for its own.
        let many = (10...17).map { "Old/2026-10-\($0) 1000 Standup" } + [kickoff]
        #expect(briefSources(lib, earlier: [], inCategory: many).isEmpty)
    }

    /// A brief is looked for again when the category's meeting it read changes, when a meeting joins
    /// or leaves a category, and not for a change to a meeting it didn't read.
    @Test func aBriefIsTouchedByItsCategory() throws {
        let meetings = try library()
        defer { meetings.remove() }
        let lib = Meetings(root: meetings.root)
        let before = lib.tree()
        let earlier = earlierMeetings(in: before, title: "Acme weekly", series: series).map(\.path)
        let others = categoryMeetings(in: before, category: "Acme", besides: earlier)
        let read = briefReads(earlier, inCategory: others)
        #expect(read == earlier + others && briefReads(earlier) == earlier)

        let start = MeetingsChange()
        // A summary written for the category's newest meeting, which had none.
        #expect(start.next(told: ["\(legal)/summary.md"], tree: TreeChanges()).touchesBrief(read: read, since: start))
        #expect(!start.next(told: ["\(legal)/summary.md"], tree: TreeChanges()).touchesBrief(read: briefReads(earlier), since: start))
        #expect(!start.next(told: ["\(board)/summary.md"], tree: TreeChanges()).touchesBrief(read: read, since: start))
        // A meeting put in the category, or taken out of it: which meetings are its others has changed.
        try lib.setCategory(board, "Acme")
        let joined = try #require(treeChanges(from: before, to: lib.tree()))
        #expect(joined.paths == [board] && joined.outline)
        #expect(start.next(told: [], tree: joined).touchesBrief(read: read, since: start))
        #expect(categoryMeetings(in: lib.tree(), category: "Acme", besides: earlier).first == board)
        let after = lib.tree()
        try lib.setCategory(pricing, nil)
        #expect(try #require(treeChanges(from: after, to: lib.tree())).outline)
    }

    /// The category's meeting is given after the call's own, marked as another call, and a point that
    /// cites it says which category it's from, after its link. The model isn't told there are
    /// categories, or this one's name. A brief with no category is asked for exactly as before.
    @Test func briefReadsTheCategory() async throws {
        let meetings = try library()
        defer { meetings.remove() }
        let lib = Meetings(root: meetings.root)
        let tree = lib.tree()
        let earlier = earlierMeetings(in: tree, title: "Acme weekly", series: series).map(\.path)
        let others = categoryMeetings(in: tree, category: "Acme", besides: earlier)
        let server = try await StandIn.model { _ in
            "## Agreed last time\n- The offsite was planned [M1].\n\n## Still open\n- Jane Doe owes Acme the price list [M3], as planned [M2].\n- Nothing from [M4] or [M30].\n"
        }
        var config = server.config
        config.outputDir = meetings.root.path

        let brief = try await callBrief(config, from: earlier, category: ("Acme", others), meetings: lib, now: november, locale: american)
        let first = "[Weekly · Nov 9](Acme/2026-11-09%201000%20Weekly)", second = "[Weekly · Nov 2](Acme/2026-11-02%201000%20Weekly)"
        let other = "[Acme pricing · Nov 12](Clients/2026-11-12%201000%20Acme%20pricing) (another call in “Acme”)"
        #expect(brief == "## Agreed last time\n- The offsite was planned \(first).\n\n## Still open\n- Jane Doe owes Acme the price list \(other), as planned \(second).\n- Nothing from [M4] or [M30].")

        var asked = try #require(server.requests.last).messages
        #expect(asked.user.hasPrefix("[M1] Acme weekly · Mon, Nov 9, 2026\n\nSummary:\n## Offsite\n- Planned on 11-09."))
        #expect(asked.user.contains("[M2] Acme weekly · Mon, Nov 2, 2026\n"))
        #expect(asked.user.contains("[M3] Acme pricing · Thu, Nov 12, 2026 (another call on the same subject)\n\nSummary:\n## Pricing\n- The price list is owed to Acme.\n\nTo-dos ([ ] = still open, [x] = done):\n- [ ] Send the price list — Jane Doe"))
        // The latest one only, and none without a summary.
        #expect(!asked.user.contains("[M4]") && !asked.user.contains("Kicked off") && !asked.user.contains("Acme legal") && !asked.user.contains("board"))
        #expect(asked.system.contains("A meeting marked (another call on the same subject) isn't one of this call's own earlier meetings"))
        #expect(!asked.system.lowercased().contains("categor") && !asked.user.lowercased().contains("categor"))

        // With no category, or none of its other meetings to read: asked for as it always was.
        _ = try await callBrief(config, from: earlier, meetings: lib, now: november, locale: american)
        let plain = try #require(server.requests.last).messages
        #expect(!plain.system.contains("another call") && !plain.user.contains("another call") && !plain.user.contains("[M3]"))
        _ = try await callBrief(config, from: earlier, category: ("Hiring", []), meetings: lib, now: november, locale: american)
        #expect(try #require(server.requests.last).messages.system == plain.system && #require(server.requests.last).messages.user == plain.user)

        // The series has no summary of its own: the brief is written from the category's meeting alone.
        let alone = try await StandIn.model { _ in "## Agreed last time\n- Nothing noted.\n\n## Still open\n- The price list [M1].\n" }
        config.llm = alone.config.llm
        let fromCategory = try await callBrief(config, from: [], category: ("Acme $1", [legal, pricing, kickoff]), meetings: lib, now: november, locale: american)
        #expect(fromCategory == "## Agreed last time\n- Nothing noted.\n\n## Still open\n- The price list [Acme pricing · Nov 12](Clients/2026-11-12%201000%20Acme%20pricing) (another call in “Acme $1”).")
        asked = try #require(alone.requests.last).messages
        #expect(asked.user.hasPrefix("[M1] Acme pricing · Thu, Nov 12, 2026 (another call on the same subject)\n") && !asked.user.contains("[M2]"))
        // And with neither, the model isn't asked.
        await #expect(throws: OatcakeError(noBriefSourcesMessage)) { try await callBrief(config, from: [], category: ("Acme", [legal]), meetings: lib) }
        #expect(alone.requests.count == 1)
    }

    // MARK: Ask

    /// Ask can look through one category's meetings, whatever its capitals and accents, beside the
    /// open meeting or from Home. A category with nothing in it, or nothing that matches, is said.
    @Test func askScope() async throws {
        let meetings = try library()
        defer { meetings.remove() }
        let lib = Meetings(root: meetings.root)
        let all = lib.tree().allMeetings
        func paths(_ scope: AskScope) -> Set<String> { Set(scope.narrowed(all).map(\.path)) }
        #expect(paths(.category("ACME")) == [weekly("11-02"), weekly("11-09"), pricing, kickoff, legal])
        #expect(paths(.category("Board")) == [board] && paths(.category("Acm")).isEmpty && paths(.category("")).isEmpty)
        #expect(AskScope.category("Acme").label == "Category: Acme" && AskScope.category("Acme").withoutOpenMeeting == .category("Acme"))

        // From Home, only the category's meetings are searched, though another has the word.
        try meetings.write(board, .notes, "- The price list came up.\n")
        let server = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":true,"search":["price list"]}"# : "Jane Doe owes it [M1]." }
        var config = server.config
        config.outputDir = meetings.root.path
        let question = "Who owes the price list?"
        let answer = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .category("acme"), now: november, locale: american)
        #expect(answer == "Jane Doe owes it [Acme pricing · Nov 12](Clients/2026-11-12%201000%20Acme%20pricing).")
        var read = try #require(server.requests.last).messages.user
        #expect(read.hasPrefix("[M1] Acme pricing") && !read.contains("Board") && !read.contains("[M2]"))
        // Beside a meeting, that meeting first, then the category's.
        _ = try await OatcakeCore.ask(config, meeting: board, question: question, meetings: lib, scope: .category("Acme"))
        read = try #require(server.requests.last).messages.user
        #expect(read.hasPrefix("[M1] Board") && read.contains("[M2] Acme pricing") && !read.contains("[M3]"))

        // Nothing in it: said from Home without asking the model.
        let asked = server.requests.count
        let none = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .category("Hiring"))
        #expect(none == "There are no saved meetings in the “Hiring” category. Choose All meetings to look through everything.")
        #expect(server.requests.count == asked)
        // Meetings in it, and none with the words: it says where it looked.
        let noMatch = try await StandIn.model { _ in #"{"beyond":true,"search":["zebra"]}"# }
        config.llm = noMatch.config.llm
        let missing = try await OatcakeCore.ask(config, meeting: nil, question: "What about the zebra?", meetings: lib, scope: .category("Acme"))
        #expect(missing == "I couldn’t find a meeting in the “Acme” category that matches. Try adding a name, meeting title or topic, or choose All meetings to look through everything.")
        #expect(noMatch.requests.count == 1)
    }

    // MARK: Other apps

    /// `category` is written as the other strings in meeting.json are, and left out when there's none.
    @Test func meetingMetaRoundTrips() throws {
        let text = """
            {
              "category" : "Acme renewal",
              "startedAt" : "2026-11-09T10:00:00.000Z",
              "title" : "Pricing"
            }
            """
        let decoded = try JSONDecoder().decode(MeetingMeta.self, from: Data(text.utf8))
        #expect(decoded.category == "Acme renewal")
        #expect(try encodeJSON(decoded) == text)
        #expect(try !encodeJSON(MeetingMeta()).contains("category"))
    }

    /// The MCP server gives each meeting's category, as the window shows it, where it gives its tags,
    /// and a meeting with none has no key.
    @Test func mcpResultsHaveTheCategory() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        try folder.write("Clients/2026-11-09 1000 Acme renewal", .summary, "The renewal budget was agreed.",
                         meta: ##"{"title":"Acme renewal","startedAt":"2026-11-09T10:00:00.000Z","tags":["Renewal"],"category":" #Acme  renewals "}"##)
        try folder.write("2026-11-10 1000 Budget", .summary, "Budget only.", meta: #"{"title":"Budget","category":" "}"#)
        let mcp = try MeetingMCP(root: folder.root, approved: nil)
        for result in [mcp.call("browse_meetings", [:]), mcp.call("search_meetings", ["query": "budget"])] {
            let listed = try #require(result?["meetings"] as? [[String: Any]])
            #expect(listed.count == 2)
            let renewal = try #require(listed.first { $0["title"] as? String == "Acme renewal" })
            #expect(renewal["category"] as? String == "Acme renewals" && renewal["tags"] as? [String] == ["Renewal"])
            #expect(listed.first { $0["title"] as? String == "Budget" }?["category"] == nil)
        }
    }
}
