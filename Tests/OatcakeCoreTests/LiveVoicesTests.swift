import Foundation
@testable import OatcakeCore
import Testing

@Suite struct LiveVoicesTests {
    /// A made-up fingerprint: mostly one direction of its own, with some of another for a voice that
    /// doesn't sound quite the same every time.
    private func voice(_ own: Int, _ other: Int? = nil, by amount: Float = 0.3) -> [Float] {
        var v = [Float](repeating: 0, count: 8)
        v[own] = 1
        if let other { v[other] += amount }
        return normalise(v)
    }

    private func known(_ people: [String: [Float]]) -> Voiceprints {
        Voiceprints(model: voiceprintModel, people: people.mapValues { .init(samples: [.init(embedding: $0, call: "earlier", at: "2026-11-01T10:00:00Z")]) })
    }

    /// People Oatcake knows by voice are named as review would suggest them: a clear match, ahead of
    /// anyone else. A voice nobody knows, and one that sounds like two people, stay unnamed.
    @Test func knownVoicesAreNamed() {
        let prints = known(["John Doe": voice(0), "Jane Doe": voice(1)])
        let lines = [LiveVoice(line: "a", embedding: voice(0, 2), known: prints),
                     LiveVoice(line: "b", embedding: voice(3), known: prints),
                     LiveVoice(line: "c", embedding: voice(0, 1, by: 1), known: prints)]
        #expect(nameLiveVoices(lines, named: [:]) == ["a": "John Doe"])
    }

    /// A line you name is that person's, whoever it sounds like, and their other lines follow it:
    /// before it as well as after. Someone else's don't. Here it sounded like John Doe, whom Oatcake
    /// knows: you've said it isn't them, so their kept fingerprints don't name anyone in this call.
    @Test func aNamedLineIsFollowed() {
        let prints = known(["John Doe": voice(4)])
        let lines = [LiveVoice(line: "earlier", embedding: voice(4, 5), known: prints),
                     LiveVoice(line: "named", embedding: voice(4), known: prints),
                     LiveVoice(line: "later", embedding: voice(4, 6), known: prints),
                     LiveVoice(line: "someone else", embedding: voice(7), known: prints)]
        #expect(nameLiveVoices(lines, named: ["named": "Jane Smith"]) == ["earlier": "Jane Smith", "named": "Jane Smith", "later": "Jane Smith"])
    }

    /// A voice is followed by its lines so far, averaged: a line too far from the one you named is
    /// still theirs once the lines between have shown the way their voice goes.
    @Test func linesSoFarAreAveraged() {
        let none = known([:])
        let named = LiveVoice(line: "named", embedding: voice(4), known: none)
        let between = LiveVoice(line: "between", embedding: voice(4, 5, by: 0.9), known: none)
        let far = LiveVoice(line: "far", embedding: voice(5, 4, by: 0.5), known: none)
        #expect(nameLiveVoices([named, far], named: ["named": "Jane Doe"])["far"] == nil)
        #expect(nameLiveVoices([named, between, far], named: ["named": "Jane Doe"])["far"] == "Jane Doe")
    }

    /// After the call, a voice starts Who's who with the name you gave the lines it said most of. A
    /// line two voices shared counts for neither.
    @Test func namesCarryToWhosWho() {
        let turns = [Turn(start: 0, end: 10, speaker: "S1"), Turn(start: 10, end: 20, speaker: "S2"), Turn(start: 20, end: 30, speaker: "S1")]
        let letters = ["S1": "A", "S2": "B"]
        func named(_ start: Double, _ end: Double, _ name: String) -> LiveName {
            LiveName(line: LiveTranscriptLine(track: .system, start: start, end: end, text: "…"), name: name)
        }
        let given = [named(1, 8, "Jane Doe"), named(8, 12, "John Doe"), named(21, 29, "Jane Doe"), named(11, 19, "John Smith"), named(12, 13, "John Doe")]
        let live = { (name: String) in Suggestion(name: name, how: .live, detail: "") }
        #expect(liveNameSuggestions(given, turns: turns, letters: letters) == ["A": live("Jane Doe"), "B": live("John Smith")])
        // Nobody told apart: the call audio is one voice.
        #expect(liveNameSuggestions([named(0, 5, "Jane Doe")], turns: [], letters: [:]) == ["A": live("Jane Doe")])
    }

    /// A voice you named as two people, on two lines or more each, has neither name for sure: Who's who
    /// says both and starts with neither. One line of someone else's, however long, is a slip, and the
    /// voice has the name it was given for most of its time, as before. A line counts once however
    /// many lines the live transcript has cut it into since, and lines that only sounded like one you
    /// named don't count, as they aren't kept: only what you said is here.
    @Test func aVoiceNamedAsTwoPeople() {
        let turns = [Turn(start: 0, end: 100, speaker: "S1"), Turn(start: 100, end: 200, speaker: "S2")]
        func named(_ lines: [(Double, Double, String)]) -> Suggestion? {
            liveNameSuggestions(lines.map { LiveName(line: LiveTranscriptLine(track: .system, start: $0.0, end: $0.1, text: "…"), name: $0.2) },
                                turns: turns, letters: ["S1": "A", "S2": "B"])["A"]
        }
        let both = named([(0, 5, "Jane Doe"), (10, 18, "John Smith"), (20, 25, "Jane Doe"), (30, 38, "John Smith")])
        #expect(both?.name == "John Smith" && both?.how == .live && both?.alsoNamed == ["Jane Doe"] && both?.startingName == "")
        // One stray line, short or long.
        let stray = named([(0, 5, "Jane Doe"), (10, 12, "John Smith"), (20, 25, "Jane Doe"), (30, 38, "Jane Doe")])
        #expect(stray == Suggestion(name: "Jane Doe", how: .live, detail: "") && stray?.startingName == "Jane Doe")
        #expect(named([(0, 5, "Jane Doe"), (10, 12, "John Smith")])?.alsoNamed == nil)
        // The other name's second line was another voice's, or one two voices shared.
        #expect(named([(0, 5, "Jane Doe"), (10, 18, "John Smith"), (20, 25, "Jane Doe"), (130, 138, "John Smith")])?.alsoNamed == nil)
        #expect(named([(0, 5, "Jane Doe"), (10, 18, "John Smith"), (20, 25, "Jane Doe"), (95, 105, "John Smith")])?.alsoNamed == nil)
        // One person spelt two ways isn't two people.
        #expect(named([(0, 5, "José Smith"), (10, 18, "Jose Smith"), (20, 25, "José Smith"), (30, 38, "Jose Smith")])?.alsoNamed == nil)
        // Three people, and a stray fourth.
        let three = named([(0, 5, "Jane Doe"), (10, 18, "John Smith"), (20, 25, "Jane Doe"), (30, 38, "John Smith"),
                           (40, 43, "Joe Bloggs"), (50, 53, "Joe Bloggs"), (60, 62, "Richard Roe")])
        #expect(three?.name == "John Smith" && three?.alsoNamed == ["Jane Doe", "Joe Bloggs"])
    }

    /// A name you gave still finds its line when the live transcript has started again and cut the call
    /// into slightly different lines; a neighbouring line it barely touches isn't it.
    @Test func namesFindTheirLineAgain() {
        let given = [LiveName(line: LiveTranscriptLine(track: .system, start: 11, end: 16, text: "The build went out."), name: "Jane Smith")]
        #expect(liveName(for: LiveTranscriptLine(track: .system, start: 10.8, end: 16.2, text: "The build went out."), in: given)?.name == "Jane Smith")
        #expect(liveName(for: LiveTranscriptLine(track: .system, start: 15.5, end: 19, text: "Great, thanks."), in: given) == nil)
        #expect(liveName(for: LiveTranscriptLine(track: .mic, start: 11, end: 16, text: "Yes."), in: given) == nil)
    }

    /// A line from call audio that started after the microphone is placed that much later in the call,
    /// as the saved transcript places it; the name you give it is kept by its time in the call audio,
    /// which Who's who goes by, and still finds the line when the transcript has started again.
    @Test func namesKeepTheCallAudiosTime() {
        // The call audio started 6 s into the recording; this was said 11 to 16 s into it.
        let line = LiveTranscriptLine(track: .system, start: 17, end: 22, text: "The build went out.", offset: 6)
        let given = LiveName(line: line, name: "Jane Smith")
        #expect(given.line == "system 17.0" && given.start == 11 && given.end == 16)
        let turns = [Turn(start: 0, end: 16, speaker: "S1"), Turn(start: 16, end: 30, speaker: "S2")]
        #expect(liveNameSuggestions([given], turns: turns, letters: ["S1": "A", "S2": "B"]) == ["A": Suggestion(name: "Jane Smith", how: .live, detail: "")])
        #expect(liveName(for: LiveTranscriptLine(track: .system, start: 16.8, end: 22.1, text: "The build went out.", offset: 6), in: [given])?.name == "Jane Smith")
        #expect(liveName(for: LiveTranscriptLine(track: .system, start: 21.5, end: 25, text: "Great.", offset: 6), in: [given]) == nil)
    }

    /// During the call, a line that arrives is named on its own, after the lines before it, and the
    /// whole call is named again only when what you've named changes. After every look, the names on
    /// the new lines and those that change on earlier ones are what naming the whole call again gave,
    /// as the helper did before (`LiveVoiceNamesAfresh`, kept here): with lines arriving a few at a
    /// time, some without a fingerprint, looks with only your lines, names given, changed and taken
    /// back, and a name given before the live transcript started again finding its line as it arrives.
    @Test(arguments: [1, 2, 3] as [UInt64])
    func namesFollowTheCallLookByLook(seed: UInt64) {
        var seed = seed
        func random(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % n
        }
        // Five made-up voices, two of them known from before. Each line sounds a little different.
        let people = ["John Doe", "Jane Doe", "Jane Smith", "John Smith", "Joe Bloggs"]
        let prints = known(["John Doe": voice(0, 5), "Jane Doe": voice(1, 6)])
        func fingerprint(_ who: Int) -> [Float] {
            var v = voice(who)
            v[random(8)] += Float(random(40)) / 100
            v[random(8)] += Float(random(25)) / 100
            return v
        }
        var naming = LiveVoiceNames(), afresh = LiveVoiceNamesAfresh()
        var given: [LiveName] = []
        var calls: [LiveTranscriptLine] = []
        var at = 0.0
        var renamed = 0, matched = 0
        for look in 1...80 {
            var lines: [LiveTranscriptLine] = []
            var voices: [LiveVoice] = []
            for _ in 0..<random(4) {
                at += 1 + Double(random(80)) / 10
                let line = LiveTranscriptLine(track: .system, start: at, end: at + 1 + Double(random(50)) / 10, text: "…")
                lines.append(line)
                if random(6) != 0 { voices.append(LiveVoice(line: line.id, embedding: fingerprint(random(5)), known: prints)) }
            }
            if random(4) == 0 { lines.append(LiveTranscriptLine(track: .mic, start: at + 0.5, end: at + 2, text: "Yes.")) }
            calls += lines.filter { $0.track == .system }
            switch random(8) {
            case 0 where !calls.isEmpty: given.append(LiveName(line: calls[random(calls.count)], name: people[random(5)]))
            case 1 where !given.isEmpty: given.remove(at: random(given.count))
            case 2:
                // Given before the live transcript started again, to a line still to come that's cut a little differently now.
                given.append(LiveName(line: LiveTranscriptLine(track: .system, start: at + 1.2, end: at + 5.5, text: "…"), name: people[random(5)]))
            default: break
            }
            var named = lines, namedAfresh = lines
            let changed = naming.look(&named, voices: voices, given: given)
            let changedAfresh = afresh.look(&namedAfresh, voices: voices, given: given)
            guard changed == changedAfresh, named == namedAfresh else {
                Issue.record("Differs at look \(look): \(changed.count) names changed or \(changedAfresh.count)")
                return
            }
            if !changed.isEmpty { renamed += 1 }
            matched += named.filter { line in line.speaker != nil && liveName(for: line, in: given) == nil }.count
        }
        // Earlier lines' names did change along the way, and lines were named by how they sound.
        #expect(renamed > 0 && matched > 0)
    }

    /// The names you give are kept in the recording, line by line, and an older live line (without a
    /// speaker) still reads.
    @Test func namesAreKept() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(LiveNames.load(dir).isEmpty)
        let line = LiveTranscriptLine(track: .system, start: 12.5, end: 15, text: "Morning.")
        try LiveNames.save([LiveName(line: line, name: "Jane Doe")], in: dir)
        #expect(LiveNames.load(dir) == [LiveName(line: line, name: "Jane Doe")])
        #expect(LiveNames.load(dir).first?.line == "system 12.5")
        let old = try JSONDecoder().decode(LiveTranscriptLine.self, from: Data(#"{"track":"system","start":1,"end":2,"text":"Hi."}"#.utf8))
        #expect(old.speaker == nil && old.offset == 0)
    }
}

/// How the live helper named the call side before: every line again, from the whole call, at each
/// look with new lines or a change to the names you gave. What LiveVoiceNames must come to.
private struct LiveVoiceNamesAfresh {
    var calls: [LiveTranscriptLine] = []
    var voices: [LiveVoice] = []
    var given: [LiveName] = []
    var shown: [String: String] = [:]

    mutating func look(_ lines: inout [LiveTranscriptLine], voices new: [LiveVoice], given now: [LiveName]) -> [LiveSpeaker] {
        voices += new
        calls += lines.filter { $0.track == .system }
        guard !lines.isEmpty || now != given else { return [] }
        given = now
        var named: [String: String] = [:]
        for line in calls { if let name = liveName(for: line, in: given) { named[line.id] = name.name } }
        var names = nameLiveVoicesAfresh(voices, named: named)
        names.merge(named) { _, yours in yours }
        let new = Set(lines.map(\.id))
        let changed = calls.map(\.id).filter { !new.contains($0) && names[$0] != shown[$0] }
        for i in lines.indices { lines[i].speaker = names[lines[i].id] }
        shown = names
        return changed.map { LiveSpeaker(line: $0, name: names[$0]) }
    }
}

/// nameLiveVoices as it was, the whole call at once.
private func nameLiveVoicesAfresh(_ voices: [LiveVoice], named: [String: String]) -> [String: String] {
    var sums: [String: [Float]] = [:]
    func add(_ name: String, _ embedding: [Float]) {
        sums[name] = zip(sums[name] ?? [Float](repeating: 0, count: embedding.count), embedding).map(+)
    }
    var overruled = Set<String>()
    for voice in voices {
        guard let name = named[voice.line] else { continue }
        add(name, voice.embedding)
        overruled.formUnion(voice.known.filter { $0.key != name && $0.value >= matchThreshold }.keys)
    }
    var names: [String: String] = [:]
    for voice in voices {
        if let name = named[voice.line] {
            names[voice.line] = name
            continue
        }
        var scores = voice.known.filter { !overruled.contains($0.key) }
        for (name, sum) in sums { scores[name] = max(scores[name] ?? -1, cosine(voice.embedding, normalise(sum))) }
        guard let match = bestMatch(scores) else { continue }
        names[voice.line] = match.name
        add(match.name, voice.embedding)
    }
    return names
}
