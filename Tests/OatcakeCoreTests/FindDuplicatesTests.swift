import Foundation
@testable import OatcakeCore
import Testing

@Suite struct FindDuplicatesTests {
    /// Someone as the People page lists them, with a voice when `voice` is given (the name it's kept under).
    private func person(_ name: String, voice: String? = nil) -> PersonSummary {
        PersonSummary(id: personKey(name), name: name, meetings: 1,
                      voice: voice.map { KnownVoice(name: $0, calls: 1, lastSaved: nil, email: nil) })
    }

    /// Made-up fingerprints of length two at an angle: the score between two is the cosine between them.
    private func unit(_ degrees: Double) -> [Float] {
        [Float(cos(degrees * .pi / 180)), Float(sin(degrees * .pi / 180))]
    }

    private func pairs(_ found: [PossibleDuplicate]) -> [[String]] { found.map { [$0.short.name, $0.full.name] } }

    /// A name of one word and the one other person whose name starts with that word, whatever the case
    /// and a note in brackets. Only a whole first word: "Jo" isn't "John Smith", nor "John" "Johnny Roe".
    @Test func aFirstNameAndTheOneFullNameStartingWithIt() {
        let people = [person("John Smith"), person("JOHN (Acme)"), person("Jo"), person("Johnny Roe"),
                      person("Jane Doe"), person("Joe Bloggs Roe"), person("Joe Bloggs")]
        let found = possibleDuplicates(among: people, myName: "", fingerprints: [:], checked: [])
        #expect(pairs(found) == [["JOHN (Acme)", "John Smith"]])
        #expect(found.first?.id == ["john", "john smith"] && found.first?.sameVoice == false)
        // Two names of more than one word aren't paired, even when one starts the other.
        #expect(possibleDuplicates(among: [person("Joe Bloggs"), person("Joe Bloggs Roe")], myName: "", fingerprints: [:], checked: []).isEmpty)
        // Accents don't count either.
        #expect(pairs(possibleDuplicates(among: [person("Jáne"), person("Jane Smith")], myName: "", fingerprints: [:], checked: [])) == [["Jáne", "Jane Smith"]])
    }

    /// "John" with both "John Smith" and "John Doe": the names can't say which, so neither is listed.
    @Test func aFirstNameThatStartsSeveralNamesPairsWithNone() {
        let people = [person("John"), person("John Smith"), person("John Doe"), person("Jane"), person("Jane Doe")]
        #expect(pairs(possibleDuplicates(among: people, myName: "", fingerprints: [:], checked: [])) == [["Jane", "Jane Doe"]])
        // Nor when the fuller name is one person with two voices, kept under different notes in brackets.
        let twoVoices = [person("Jane"), person("Jane Doe", voice: "Jane Doe"),
                         PersonSummary(id: "voice Jane Doe (Acme)", name: "Jane Doe (Acme)", voice: KnownVoice(name: "Jane Doe (Acme)", calls: 1))]
        #expect(possibleDuplicates(among: twoVoices, myName: "", fingerprints: [:], checked: []).isEmpty)
    }

    /// You're never one of a pair: not under your name, nor under your first name alone, which is you as
    /// isMe has it. A stray "John" isn't offered against "John Doe" when that's you, even as the same voice.
    @Test func youAreNeverListed() throws {
        let people = [person("John", voice: "John"), person("John Doe", voice: "John Doe"), person("Jane"), person("Jane Smith")]
        let close: [String: [[Float]]] = ["John": [unit(0)], "John Doe": [unit(10)]]
        // With no name set, nobody is you.
        #expect(pairs(possibleDuplicates(among: people, myName: "", fingerprints: close, checked: [])) == [["Jane", "Jane Smith"], ["John", "John Doe"]])
        // As John Doe, however your name is written, or just John.
        for me in ["John Doe", " john doe (Acme)", "Jóhn Doe", "John"] {
            #expect(pairs(possibleDuplicates(among: people, myName: me, fingerprints: close, checked: [])) == [["Jane", "Jane Smith"]])
        }
        // As Jane Doe, a "Jane" on her own is you too, so she isn't offered against Jane Smith.
        #expect(pairs(possibleDuplicates(among: people, myName: "Jane Doe", fingerprints: close, checked: [])) == [["John", "John Doe"]])
        // Find Duplicates… leaves you out as well (no files yet: nothing checked, no voices).
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("duplicates-\(UUID().uuidString)")
        #expect(pairs(try findDuplicates(among: people, myName: "John Doe", voiceprints: missing.appendingPathComponent("voiceprints.json"),
                                         checked: missing.appendingPathComponent("checked-duplicates.json"))) == [["Jane", "Jane Smith"]])
    }

    /// When Oatcake has fingerprints of both voices they decide: close, and the pair is the same voice
    /// too; far apart, and it isn't listed. When either has none, the names decide.
    @Test func voicesDecideWhenBothAreKnown() {
        let people = [person("John", voice: "John"), person("John Smith", voice: "John Smith"),
                      person("Jane", voice: "Jane"), person("Jane Doe", voice: "Jane Doe"),
                      person("Joe", voice: "Joe"), person("Joe Bloggs"),
                      person("Richard", voice: "Richard"), person("Richard Roe", voice: "Richard Roe")]
        let prints: [String: [[Float]]] = [
            // Their closest two are 30 degrees apart (0.87): one call where they sounded alike is enough.
            "John": [unit(0), unit(150)], "John Smith": [unit(120), unit(-90)],
            // 70 degrees apart at the closest (0.34): two people.
            "Jane": [unit(0)], "Jane Doe": [unit(70), unit(-70)],
            "Joe": [unit(0)],
            // A voice kept with no fingerprints (from the Electron version) can't be compared.
            "Richard": [], "Richard Roe": [unit(0)],
        ]
        let found = possibleDuplicates(among: people, myName: "", fingerprints: prints, checked: [])
        #expect(pairs(found) == [["Joe", "Joe Bloggs"], ["John", "John Smith"], ["Richard", "Richard Roe"]])
        #expect(found.map(\.sameVoice) == [false, true, false])
        // Merge… merges voices: only when both have one.
        #expect(found.map(\.canMerge) == [false, true, true])
        // Just at the threshold is close enough; just short isn't.
        let edge = [person("John", voice: "John"), person("John Smith", voice: "John Smith")]
        #expect(possibleDuplicates(among: edge, myName: "", fingerprints: ["John": [[1, 0]], "John Smith": [[0.6, 0.8]]], checked: []).first?.sameVoice == true)
        #expect(possibleDuplicates(among: edge, myName: "", fingerprints: ["John": [[1, 0]], "John Smith": [[0.59, 0.81]]], checked: []).isEmpty)
    }

    /// A pair said not to be the same person, or merged, isn't listed again: not after their case or
    /// the note in brackets changes, and not from a file that can't be read, which is left as it is.
    @Test func checkedPairsAreNotListedAgain() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("duplicates-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let checked = folder.appendingPathComponent("checked-duplicates.json")
        let voiceprints = folder.appendingPathComponent("voiceprints.json")
        let people = [person("John", voice: "John"), person("John Smith", voice: "John Smith"), person("Jane"), person("Jane Doe")]
        // Nothing checked yet, and no file: both listed, John by voice too.
        try Voiceprints(model: voiceprintModel, people: [
            "John": .init(samples: [.init(embedding: unit(0), call: "a", at: "2026-11-01T10:00:00.000Z")]),
            "John Smith": .init(samples: [.init(embedding: unit(10), call: "b", at: "2026-11-02T10:00:00.000Z")]),
        ]).save(voiceprints)
        let found = try findDuplicates(among: people, myName: "", voiceprints: voiceprints, checked: checked)
        #expect(pairs(found) == [["Jane", "Jane Doe"], ["John", "John Smith"]] && found.map(\.sameVoice) == [false, true])

        // Not the same person, and a merge: each remembered once.
        try CheckedDuplicates.add(found[0], to: checked)
        try CheckedDuplicates.add(found[1], to: checked)
        try CheckedDuplicates.add(found[1], to: checked)
        #expect(try CheckedDuplicates.load(checked) == [["jane", "jane doe"], ["john", "john smith"]])
        #expect(readText(checked) == """
            [
              [
                "jane",
                "jane doe"
              ],
              [
                "john",
                "john smith"
              ]
            ]

            """)
        #expect(try findDuplicates(among: people, myName: "", voiceprints: voiceprints, checked: checked).isEmpty)
        // Written another way since: still checked.
        let respelt = [person("JANE (Acme)"), person("jane doe"), person("John Smith (Acme)"), person("john")]
        #expect(possibleDuplicates(among: respelt, myName: "", fingerprints: [:], checked: try CheckedDuplicates.load(checked)).isEmpty)
        // Another pair still is.
        #expect(pairs(try findDuplicates(among: people + [person("Joe"), person("Joe Bloggs")], myName: "", voiceprints: voiceprints, checked: checked)) == [["Joe", "Joe Bloggs"]])

        // A file that can't be read: nothing listed as if new, nothing written over it.
        try "{ not a list".write(to: checked, atomically: true, encoding: .utf8)
        #expect(throws: OatcakeError.self) { try findDuplicates(among: people, myName: "", voiceprints: voiceprints, checked: checked) }
        #expect(throws: OatcakeError.self) { try CheckedDuplicates.add(found[0], to: checked) }
        #expect(readText(checked) == "{ not a list")
    }
}
