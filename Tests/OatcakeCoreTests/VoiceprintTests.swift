import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct VoiceprintTests {
    @Test func renamesAndMerges() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let sample = { (call: String, at: String) in Voiceprints.Sample(embedding: [1, 0], call: call, at: at) }
        try Voiceprints(model: voiceprintModel, people: [
            "John": .init(samples: [sample("a", "2026-11-01T10:00:00.000Z"), sample("b", "2026-11-03T10:00:00.000Z")]),
            "John Smith": .init(samples: [sample("c", "2026-11-02T10:00:00.000Z")]),
            "Jane": .init(samples: [sample("c", "2026-11-02T11:00:00.000Z"), sample("d", "2026-11-04T10:00:00.000Z")]),
        ]).save(file)

        try renameVoice("John", to: "  John Smith ", file: file)
        let voices = knownVoices(file)
        #expect(voices.map(\.name) == ["Jane", "John Smith"])
        #expect(Voiceprints.load(file).people["John Smith"]?.samples.map(\.call) == ["a", "c", "b"])
        #expect(voices.last?.calls == 3)
        #expect(throws: OatcakeError.self) { try renameVoice("Nobody", to: "X", file: file) }
        #expect(throws: OatcakeError.self) { try renameVoice("Jane", to: " ", file: file) }

        // Merge Into: only between two people who are both still known.
        #expect(throws: OatcakeError.self) { try mergeVoice("Jane", into: "Jane", file: file) }
        #expect(throws: OatcakeError.self) { try mergeVoice("Jane", into: "Nobody", file: file) }
        #expect(throws: OatcakeError.self) { try mergeVoice("Nobody", into: "Jane", file: file) }
        #expect(knownVoices(file).map(\.name) == ["Jane", "John Smith"])
        // Both were saved from call c: one fingerprint for it, the one that was already John Smith's.
        #expect(mergedFingerprints("Jane", into: "John Smith", file: file) == 4)
        try mergeVoice("Jane", into: "John Smith", file: file)
        #expect(knownVoices(file).map(\.name) == ["John Smith"] && knownVoices(file).first?.calls == 4)
        let merged = Voiceprints.load(file).people["John Smith"]?.samples ?? []
        #expect(merged.map(\.call) == ["a", "c", "b", "d"] && merged.first { $0.call == "c" }?.at == "2026-11-02T10:00:00.000Z")

        try forgetVoice("John Smith", file: file)
        #expect(knownVoices(file).isEmpty)

        // A file that can't be read loads as nobody; it's kept beside the new one rather than lost to it.
        let kept = file.deletingPathExtension().appendingPathExtension("unreadable.json")
        defer { try? FileManager.default.removeItem(at: kept) }
        try "{ not what it should be".write(to: file, atomically: true, encoding: .utf8)
        try addVoiceprints([(name: "Jane", embedding: [0, 1])], call: "e", file: file)
        #expect(knownVoices(file).map(\.name) == ["Jane"] && readText(kept) == "{ not what it should be")
    }

    /// A file that can't be read at all (its permissions, say) can't be kept beside a new one either:
    /// it's left as it is, and the change is refused, saying so, rather than saved over it.
    @Test func aFileThatCannotBeReadIsLeftAsItIs() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        let kept = file.deletingPathExtension().appendingPathExtension("unreadable.json")
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: kept) }
        try Voiceprints(model: voiceprintModel, people: ["Jane Doe": .init(samples: [.init(embedding: [1, 0], call: "a", at: "2026-11-01T10:00:00.000Z")])]).save(file)
        let before = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(knownVoices(file).isEmpty)
        let unreadable = OatcakeError("Oatcake couldn’t read \(file.lastPathComponent), in its data folder, so it has left it as it is. Fix the file, or move it out of that folder to start afresh.")
        #expect(throws: unreadable) { try addVoiceprints([(name: "Joe Bloggs", embedding: [0, 1])], call: "b", file: file) }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == before && !FileManager.default.fileExists(atPath: kept.path))
    }

    /// A call's save and the People page change voiceprints.json at the same time, each on a thread
    /// of its own as in the app (the save off the main thread, the People page on it): neither's
    /// change is lost to the other's. Nobody forgotten comes back, and nobody saved goes missing.
    /// The file has enough fingerprints in it for reading and writing it to take a while.
    @Test func twoChangesAtOnceAreBothKept() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let embedding = (0..<256).map { Float($0) / 256 }
        let samples = (0..<maxSamplesPerPerson).map { Voiceprints.Sample(embedding: embedding, call: "call-\($0)", at: "2026-11-01T10:00:00.000Z") }
        var people: [String: Voiceprints.Person] = ["Jane Doe": .init(samples: samples)]
        for i in 1...25 { people["John Doe \(i)"] = .init(samples: samples) }
        try Voiceprints(model: voiceprintModel, people: people).save(file)

        async let forgetting: Void = offTaskThreads { for i in 1...25 { try? forgetVoice("John Doe \(i)", file: file) } }
        async let saving: Void = offTaskThreads {
            for i in 1...25 { try? addVoiceprints([(name: "Jane Smith \(i)", embedding: embedding)], call: "new-\(i)", file: file) }
        }
        _ = await (forgetting, saving)
        #expect(Set(Voiceprints.load(file).people.keys) == Set(["Jane Doe"] + (1...25).map { "Jane Smith \($0)" }))
    }

    /// Rename People in a saved meeting moves that call's fingerprint to the new name. When the name
    /// is only spelt out and it was their one fingerprint, their address goes with it; when the new
    /// name is someone else, it doesn't.
    @Test func emailFollowsANameSpeltOut() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let sample = { (call: String) in Voiceprints.Sample(embedding: [1, 0], call: call, at: "2026-11-01T10:00:00.000Z") }
        try Voiceprints(model: voiceprintModel, people: [
            "Jane": .init(samples: [sample("a")], email: "jane.doe@example.com"),
            "Joe": .init(samples: [sample("a")], email: "joe.bloggs@example.com"),
        ]).save(file)
        try moveCallVoiceprints(call: "a", renames: ["Jane": "Jane Doe", "Joe": "Richard Roe"], me: "John Smith", file: file)
        let emails = Dictionary(uniqueKeysWithValues: knownVoices(file).map { ($0.name, $0.email) })
        #expect(emails == ["Jane Doe": "jane.doe@example.com", "Richard Roe": nil])
    }

    /// An email address stays with its person: through a rename, into someone who has none when two
    /// are merged, and away with them when they're forgotten. Remove Email takes only the address.
    @Test func emailsStayWithThePerson() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let sample = { (call: String) in Voiceprints.Sample(embedding: [1, 0], call: call, at: "2026-11-01T10:00:00.000Z") }
        try Voiceprints(model: voiceprintModel, people: [
            "Jane": .init(samples: [sample("a")], email: "jane.doe@example.com"),
            "John Smith": .init(samples: [sample("b")], email: "john.smith@example.com"),
            "Joe Bloggs": .init(samples: [sample("c")]),
            "Richard Roe": .init(samples: [sample("d")], email: "richard.roe@example.com"),
        ]).save(file)
        let emails = { Dictionary(uniqueKeysWithValues: knownVoices(file).map { ($0.name, $0.email) }) }

        try renameVoice("Jane", to: "Jane Doe", file: file)
        #expect(emails() == ["Jane Doe": "jane.doe@example.com", "John Smith": "john.smith@example.com", "Joe Bloggs": nil, "Richard Roe": "richard.roe@example.com"])
        // Merged into someone with an address of their own: theirs stays. Into someone with none: it comes along.
        try mergeVoice("Jane Doe", into: "John Smith", file: file)
        try mergeVoice("Richard Roe", into: "Joe Bloggs", file: file)
        #expect(emails() == ["John Smith": "john.smith@example.com", "Joe Bloggs": "richard.roe@example.com"])

        // Only someone Oatcake recognises is given an address, and a newer one takes the older one's place.
        try addVoiceEmails(["John Smith": "john@example.org", "Jane Smith": "jane.smith@example.com"], file: file)
        #expect(emails() == ["John Smith": "john@example.org", "Joe Bloggs": "richard.roe@example.com"])
        let before = readText(file)
        try addVoiceEmails(["John Smith": "john@example.org"], file: file)
        try addVoiceEmails([:], file: file)
        #expect(readText(file) == before)

        try removeVoiceEmail("John Smith", file: file)
        try removeVoiceEmail("Nobody", file: file)
        #expect(emails() == ["John Smith": nil, "Joe Bloggs": "richard.roe@example.com"])

        // An address typed on the People page: someone saved without one gets it, trimmed, and it
        // changes; something that isn't an address is refused; a blank one removes it.
        try setVoiceEmail("John Smith", to: "  john.smith@example.net ", file: file)
        #expect(emails()["John Smith"] == "john.smith@example.net")
        #expect(throws: OatcakeError.self) { try setVoiceEmail("John Smith", to: "John Smith", file: file) }
        #expect(throws: OatcakeError.self) { try setVoiceEmail("Nobody", to: "nobody@example.com", file: file) }
        #expect(emails() == ["John Smith": "john.smith@example.net", "Joe Bloggs": "richard.roe@example.com"])
        try setVoiceEmail("John Smith", to: " ", file: file)
        #expect(emails() == ["John Smith": nil, "Joe Bloggs": "richard.roe@example.com"])
        #expect(Set(Voiceprints.load(file).people["John Smith"]?.samples.map(\.call) ?? []) == ["a", "b"])
        try forgetVoice("Joe Bloggs", file: file)
        #expect(emails() == ["John Smith": nil] && !readText(file).contains("@"))

        // A file written before addresses were kept reads as it always did, and one from another
        // fingerprint model keeps its addresses with its names.
        try #"{"model":"wespeaker-v2","people":{"Jane Doe":{"samples":[]}}}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(knownVoices(file) == [KnownVoice(name: "Jane Doe", calls: 0, lastSaved: nil, email: nil)])
        try #"{"model":"campplus","people":{"Jane Doe":{"samples":[],"email":"jane.doe@example.com"}}}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(knownVoices(file).map(\.email) == ["jane.doe@example.com"])
    }

    /// A voice is recognised only when it's clearly one person: close enough, and clear of the next closest.
    @Test func matchesOnlyWhenSure() {
        // Made-up fingerprints of length one: the score is the cosine between them.
        let unit = { (degrees: Double) -> [Float] in [Float(cos(degrees * .pi / 180)), Float(sin(degrees * .pi / 180))] }
        let sample = { (v: [Float]) in Voiceprints.Sample(embedding: v, call: "c", at: "2026-11-01T10:00:00.000Z") }
        let prints = Voiceprints(model: voiceprintModel, people: ["Jane": .init(samples: [sample(unit(0)), sample(unit(90))]), "John": .init(samples: [sample(unit(180))])])
        // Each person's best sample counts.
        #expect(prints.match(unit(10))?.name == "Jane")
        #expect(prints.match(unit(80))?.name == "Jane")
        #expect(prints.match(unit(170))?.name == "John")
        // Below 0.6 (cosine of 60 degrees is 0.5): nobody.
        #expect(prints.match(unit(-60)) == nil)
        // Two people within 0.1 of each other: nobody, rather than a guess.
        let close = Voiceprints(model: voiceprintModel, people: ["Jane": .init(samples: [sample(unit(0))]), "John": .init(samples: [sample(unit(20))])])
        #expect(close.match(unit(10)) == nil)
        #expect(close.match(unit(-30))?.name == "Jane")
        #expect(Voiceprints(model: voiceprintModel, people: [:]).match(unit(0)) == nil)
    }

    /// On a call you recorded you're on the microphone, so the call's voices are matched against
    /// everyone but you; whatever the case and the space around your name.
    @Test func callVoicesAreNotYou() {
        let sample = { (v: [Float]) in Voiceprints.Sample(embedding: v, call: "c", at: "2026-11-01T10:00:00.000Z") }
        let prints = Voiceprints(model: voiceprintModel, people: ["Jane Doe": .init(samples: [sample([1, 0])]), "John Smith": .init(samples: [sample([0, 1])])])
        #expect(prints.match([1, 0])?.name == "Jane Doe")
        let others = prints.without(you: " jane doe ")
        #expect(others.match([1, 0]) == nil && others.match([0, 1])?.name == "John Smith" && Set(others.people.keys) == ["John Smith"])
        // No name of your own: nobody is left out.
        #expect(prints.without(you: "").people.count == 2)
    }

    /// One person has one name here, however it's written the next time: in other capitals, with
    /// other accents or with space around it. Not with a note in brackets, which is someone else.
    @Test func oneNameHoweverItIsWritten() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try addVoiceprints([(name: "José Doe", embedding: [1, 0])], call: "a", file: file)
        // Two voices of one call given the one name in two spellings: one fingerprint for the call, the first's.
        try addVoiceprints([(name: "JOSE DOE", embedding: [0, 1]), (name: " josé doe", embedding: [1, 1])], call: "b", file: file)
        try addVoiceprints([(name: "José Doe (Acme)", embedding: [1, 0])], call: "b", file: file)
        let people = Voiceprints.load(file).people
        #expect(Set(people.keys) == ["José Doe", "José Doe (Acme)"])
        #expect(people["José Doe"]?.samples.map(\.call) == ["a", "b"] && people["José Doe"]?.samples.last?.embedding == [0, 1])
        #expect(people["José Doe (Acme)"]?.samples.map(\.call) == ["b"])

        try addVoiceEmails(["jose doe": "jose.doe@example.com", "Jose Doe (Example)": "jose@example.org"], file: file)
        #expect(Dictionary(uniqueKeysWithValues: knownVoices(file).map { ($0.name, $0.email) }) == ["José Doe": "jose.doe@example.com", "José Doe (Acme)": nil])
    }

    /// Ten fingerprints a person at most (the newest), and one for each call.
    @Test func keepsTheNewestTenAndOneACall() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        for call in 1...12 { try addVoiceprints([(name: "Jane", embedding: [Float(call), 0])], call: "call-\(call)", file: file) }
        #expect(Voiceprints.load(file).people["Jane"]?.samples.map(\.call) == (3...12).map { "call-\($0)" })
        // Saving the same call again replaces its fingerprint rather than adding another.
        try addVoiceprints([(name: "Jane", embedding: [99, 0])], call: "call-7", file: file)
        let samples = try #require(Voiceprints.load(file).people["Jane"]?.samples)
        #expect(samples.count == 10 && samples.last?.call == "call-7" && samples.last?.embedding == [99, 0])
        #expect(knownPeople(file) == ["Jane"])
        // Nothing to add leaves the file as it is.
        let before = readText(file)
        try addVoiceprints([], call: "call-13", file: file)
        #expect(readText(file) == before)
    }
}
