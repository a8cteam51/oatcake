// Find Duplicates, on the People page: people who may be one person listed under two names ("John"
// in one meeting, "John Smith" in another), and the pairs already checked, which aren't listed again.
// Nothing is checked until it's asked for.

import Foundation

/// Two people the People page lists who may be one: a name that's a single word, and the one other
/// person whose name starts with that word.
public struct PossibleDuplicate: Identifiable, Equatable, Sendable {
    /// The one-word name ("John").
    public var short: PersonSummary
    /// The other person's, which starts with it ("John Smith").
    public var full: PersonSummary
    /// Oatcake has fingerprints of both voices and they're as close as one person's: the same voice
    /// kept under two names. False when the names alone found them.
    public var sameVoice: Bool

    /// What the pair is remembered by once it's checked: both names as people are told apart by
    /// them (personKey), so a change of case or of the note in brackets doesn't bring it back.
    public var id: [String] { [personKey(short.name), personKey(full.name)] }

    /// Merge… merges their voices, as Merge Into does, so it's there only when Oatcake keeps a voice
    /// for both. Saved meetings keep their names either way.
    public var canMerge: Bool { short.voice != nil && full.voice != nil }
}

/**
 * The pairs Find Duplicates lists, from the People page's list (`people`), the fingerprints kept of
 * each voice (by the name the voice is kept under) and the pairs already checked.
 *
 * A name that's a single word is paired with the one other person whose name starts with that word:
 * "John" with "John Smith". Case, accents and a note in brackets don't count, as with personKey. A
 * word that starts several people's names ("John Smith" and "John Doe") pairs with none of them, as
 * the names can't say which is meant; nor does one of two voices listed under one name with different
 * notes in brackets. Close spellings and email addresses aren't used. You (`myName`) are never one of
 * a pair, under your name or your first name alone, as isMe has it: a "John" in some meeting isn't
 * offered against you when you're John Doe.
 *
 * When Oatcake has fingerprints of both voices, they decide: as close as Oatcake needs to recognise
 * someone (matchThreshold, between the closest two of their fingerprints) and the pair is listed as the
 * same voice; further apart and it isn't listed at all. When either has none (saved meetings don't
 * keep fingerprints), the names alone decide.
 */
public func possibleDuplicates(among people: [PersonSummary], myName: String, fingerprints: [String: [[Float]]], checked: Set<[String]>) -> [PossibleDuplicate] {
    let byKey = Dictionary(grouping: people) { personKey($0.name) }
    let words = byKey.keys.reduce(into: [String: [Substring]]()) { $0[$1] = $1.split(whereSeparator: \.isWhitespace) }
    // The names of more than one word, by their first.
    let byFirstWord = Dictionary(grouping: words.filter { $0.value.count > 1 }.keys) { String(words[$0]?.first ?? "") }
    var found: [PossibleDuplicate] = []
    for (key, rows) in byKey where words[key]?.count == 1 {
        guard let fuller = byFirstWord[key], fuller.count == 1, let others = byKey[fuller[0]],
              rows.count == 1, others.count == 1 else { continue }
        let (short, full) = (rows[0], others[0])
        if isMe(short.name, myName) || isMe(full.name, myName) { continue }
        var sameVoice = false
        if let a = short.voice.flatMap({ fingerprints[$0.name] }), let b = full.voice.flatMap({ fingerprints[$0.name] }), !a.isEmpty, !b.isEmpty {
            guard closestScore(a, b) >= matchThreshold else { continue }
            sameVoice = true
        }
        let pair = PossibleDuplicate(short: short, full: full, sameVoice: sameVoice)
        if !checked.contains(pair.id) { found.append(pair) }
    }
    return found.sorted { $0.short.name.localizedCaseInsensitiveCompare($1.short.name) == .orderedAscending }
}

/// The best score between two people's fingerprints: one call where they sounded alike is enough, as
/// it is for recognising someone (Voiceprints.scores).
private func closestScore(_ a: [[Float]], _ b: [[Float]]) -> Float {
    a.flatMap { x in b.map { cosine(x, $0) } }.max() ?? -1
}

/// Find Duplicates…: the pairs to list now, from the People page's list, the voiceprints and the pairs
/// already checked. Reads both files, so it's run off the main thread. Throws when the file of checked
/// pairs is there and can't be read (CheckedDuplicates.load).
public func findDuplicates(among people: [PersonSummary], myName: String, voiceprints: URL = Paths.voiceprints,
                           checked: URL = Paths.checkedDuplicates) throws -> [PossibleDuplicate] {
    let done = try CheckedDuplicates.load(checked)
    let prints = Voiceprints.load(voiceprints).people.mapValues { $0.samples.map(\.embedding) }
    return possibleDuplicates(among: people, myName: myName, fingerprints: prints, checked: done)
}

/**
 * The pairs Find Duplicates isn't to list again: each one you said isn't the same person, and each
 * one merged (both can still be listed after a merge, as saved meetings keep the names they have).
 * Kept in Oatcake's data folder beside the voiceprints, whose merges it remembers, rather than in the
 * Meetings folder: a JSON list of pairs, each the two names as people are told apart by them.
 */
public enum CheckedDuplicates {
    /// Throws when the file is there and can't be read: taken for none, every pair would be listed
    /// again, and the next one checked would write over the rest (readJSONIfThere).
    public static func load(_ file: URL = Paths.checkedDuplicates) throws -> Set<[String]> {
        Set(try readJSONIfThere([[String]].self, file) ?? [])
    }

    /// Remembers a pair, so it isn't listed again.
    public static func add(_ pair: PossibleDuplicate, to file: URL = Paths.checkedDuplicates) throws {
        var pairs = try load(file)
        guard pairs.insert(pair.id).inserted else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeAtomic(file, try encodeJSON(pairs.sorted { $0.lexicographicallyPrecedes($1) }) + "\n")
    }
}
