// People, as the Meetings folder has them: who was in each meeting (meeting.json's participants) and
// who owns each to-do. Nothing about anyone is looked up anywhere else.

import Foundation

/// A name without what's in brackets after it: "Jane Doe" for "Jane Doe (Acme)". The brackets are a
/// note typed with the name in Who's who or Rename People, not part of it: a meeting's header has
/// always left them out, and so do avatars' initials. A name that is nothing but brackets stays as it is.
public func plainName(_ name: String) -> String {
    let trimmed = name.trimmed
    // Most names have no note: they're compared often (personKey, isMe), and the pattern is slower to try.
    guard trimmed.hasSuffix(")") else { return trimmed }
    let plain = trimmed.replacingOccurrences(of: #"\s*\(.*\)$"#, with: "", options: .regularExpression).trimmed
    return plain.isEmpty ? trimmed : plain
}

/// A name as people are told apart by it: case, accents, the space around it and a note in brackets
/// after it don't count, so "Jane Doe (Acme)" in one meeting is the Jane Doé who owns a to-do in
/// another. Nothing else is folded away: "John" and "John Smith" are two people until one of them is
/// renamed. A voice is kept under its name as first written, and found again by voiceKey; a colour
/// you choose for someone is kept under this (Format.swift, in the app).
public func personKey(_ name: String) -> String { foldedForSearch(plainName(name)) }

/// A name as voices are told apart by it: case, accents and the space around it don't count, as for
/// personKey, but a note in brackets does: "Jane Doe" and "Jane Doe (Acme)" can be two people of one
/// name, each with a voice of their own (people).
func voiceKey(_ name: String) -> String { foldedForSearch(name.trimmed) }

/// A first name as personKey compares names: "jose" for "José Smith". The colour Oatcake gives
/// someone is kept under it, so "Jose" and "José Smith" share it (a colour you choose is kept
/// under personKey, the whole name).
public func firstNameKey(_ name: String) -> String {
    foldedForSearch(name.trimmed.split(separator: " ").first.map(String.init) ?? "")
}

/**
 * What was kept under names as they were written (an avatar's colour, kept by the app under the name
 * in lower case before names were compared as personKey compares them), kept under the key each name
 * has now (`key`: personKey or firstNameKey), so what "José Smith" had is found for "Jose Smith".
 * Where two spellings each had their own, the first in alphabetical order's is kept, so it's always
 * the same one. Kept under these keys already, nothing changes.
 */
public func rekeyed<Value>(_ kept: [String: Value], by key: (String) -> String) -> [String: Value] {
    var rekeyed: [String: Value] = [:]
    for name in kept.keys.sorted() where rekeyed[key(name)] == nil { rekeyed[key(name)] = kept[name] }
    return rekeyed
}

/**
 * The labels a transcript gives lines that aren't one person's: "Several people" (a voice more than
 * one person shares), "Call audio" (a call whose audio wasn't told apart into voices), "Voice 2" (a
 * voice nobody has named), "Microphone" and "System audio" (Granola's two tracks) and "Unknown" (a
 * voice Who's who has lost track of). Each is someone different in each meeting.
 */
private let notAPerson = #"^(Voice \d+|Several people|Call audio|Microphone|System audio|Unknown)$"#

/**
 * A name that stands for one person, rather than one of the labels above: what has a page and a
 * colour of its own, is offered as a name, and is remembered by voice. "Me", your lines' name with
 * none set in Settings, is you. `orUnnamedVoice`: "Voice 2" counts too, as it does among a meeting's
 * people (its `participants`), which is how a meeting knows it has a voice still to be named.
 */
public func isAPerson(_ name: String, orUnnamedVoice: Bool = false) -> Bool {
    let clean = name.trimmed
    if clean.isEmpty { return false }
    if orUnnamedVoice, clean.range(of: #"^Voice \d+$"#, options: .regularExpression) != nil { return true }
    return clean.range(of: notAPerson, options: .regularExpression) == nil
}

/// The people a meeting had, offered as names in Who's who when it's carried on, as an invite's are:
/// not you, and not a label (isAPerson).
public func carriedOnAttendees(_ participants: [String], myName: String) -> [String] {
    let me = myName.trimmed.isEmpty ? "Me" : myName.trimmed
    return participants.filter { $0 != me && isAPerson($0) }
}

/// Is this owner you? "John" counts for "John Smith". Names are told apart as personKey has them,
/// so "Jose" is you when you're José Smith.
public func isMe(_ owner: String?, _ myName: String) -> Bool {
    let me = personKey(myName)
    guard let owner = owner.map(personKey), !owner.isEmpty, !me.isEmpty else { return false }
    return owner == me || owner == me.split(separator: " ").first.map(String.init)
}

/// Whether a to-do with this owner is `person`'s. Yours are the ones the To-dos page lists under
/// Mine, so your first name alone counts for you there; anyone else's carry their name.
public func owns(_ person: String, todoOwnedBy owner: String, myName: String) -> Bool {
    let key = personKey(person)
    guard !key.isEmpty else { return false }
    return personKey(owner) == key || (key == personKey(myName) && isMe(owner, myName))
}

/// Whose to-dos there are, for choosing one person's on the To-dos page: each person once however
/// their to-dos spell them, by personKey, written as the newest meeting with a to-do of theirs writes
/// them, without what's in brackets after it. Not you: yours are under Mine.
public func todoOwners(_ items: [TodoItem], besides myName: String) -> [String: String] {
    var owners: [String: (name: String, met: Date)] = [:]
    for item in items where !isMe(item.todo.owner, myName) {
        let key = personKey(item.todo.owner), met = item.meeting.startedAt ?? .distantPast
        if !key.isEmpty, owners[key].map({ $0.met < met }) ?? true { owners[key] = (plainName(item.todo.owner), met) }
    }
    return owners.mapValues(\.name)
}

/// What a person's page shows.
public struct PersonPage: Equatable, Sendable {
    /// Their name as the newest meeting they were in writes it, or else as it was asked for, in
    /// either case without what's in brackets after it.
    public var name: String
    /// The meetings they were in, newest first.
    public var meetings: [TreeNode]
    /// The to-dos they own, each with its meeting, earliest due first.
    public var open: [TodoItem]
    public var done: [TodoItem]

    /// Nobody of this name has been met: no meetings, and no to-dos.
    public var isEmpty: Bool { meetings.isEmpty && open.isEmpty && done.isEmpty }
}

/**
 * A person's page, from the tree as it was last read and every to-do (`items`). With `todos` false
 * (to-dos turned off in Settings), only their meetings. Your own name has a page like anyone else's.
 */
public func personPage(_ name: String, in tree: TreeNode?, items: [TodoItem], myName: String, todos: Bool = true) -> PersonPage {
    let key = personKey(name)
    let meetings = key.isEmpty ? [] : (tree?.allMeetings ?? []).filter { $0.participants.contains { personKey($0) == key } }.sorted(by: newestFirst)
    let theirs = todos ? items.filter { owns(name, todoOwnedBy: $0.todo.owner, myName: myName) } : []
    let written = meetings.first?.participants.first { personKey($0) == key }
    return PersonPage(name: plainName(written ?? name), meetings: meetings,
                      open: theirs.filter { !$0.todo.done }.sorted(by: dueFirst),
                      done: theirs.filter { $0.todo.done }.sorted(by: dueFirst))
}

/// Someone and how many of some meetings they took part in.
public struct PersonCount: Equatable, Sendable {
    public var name: String
    public var meetings: Int
}

/**
 * The people who took part in `meetings`, each with how many of them, the most first and A–Z among
 * equals: Ask's pop-up and a folder's page rank them this way. A name is written as it's first met,
 * so the meetings' order decides the spelling. `me` is left out: nearly every meeting is yours. So
 * is a label that isn't one person ("Voice 2", isAPerson), which is someone different in each meeting.
 */
public func peopleByMeetings(_ meetings: [TreeNode], besides me: String) -> [PersonCount] {
    var people: [String: PersonCount] = [:]
    for meeting in meetings {
        // Once for a meeting, however often its meeting.json lists them.
        var seen: Set<String> = [personKey(me), ""]
        for name in meeting.participants where isAPerson(name) && seen.insert(personKey(name)).inserted {
            people[personKey(name), default: PersonCount(name: name.trimmed, meetings: 0)].meetings += 1
        }
    }
    return people.values
        .sorted { $0.meetings != $1.meetings ? $0.meetings > $1.meetings : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}

/// One person as the People page lists them.
public struct PersonSummary: Identifiable, Equatable, Sendable {
    /// One row each: their name as people are told apart by it (personKey), or, for a second voice
    /// that goes by the same name with another note in brackets after it, that voice's name in full.
    public var id: String
    /// Their name as the newest meeting they were in writes it, without what's in brackets after it.
    /// For someone in no meeting, the name their voice is known by.
    public var name: String
    /// How many saved meetings they were in, and when the newest of them was.
    public var meetings = 0
    public var lastMet: Date?
    /// The open to-dos they own. Yours include the ones under your first name alone.
    public var openTodos = 0
    /// Their voice, when Oatcake recognises it: what can be renamed, merged or forgotten.
    public var voice: KnownVoice?
}

/**
 * Everyone on the People page: each person named in a saved meeting, each person Oatcake recognises
 * by voice, whether or not a saved meeting has them, and anyone with notes (`notes`: whose files are in
 * the People folder, NotesFile.person), met or not. Whoever was met most recently comes first; people
 * in no meeting come last, by name. You are one of them, as you have a page like anyone else's. With
 * `todos` false (to-dos turned off in Settings) nobody has any counted.
 */
public func people(in tree: TreeNode?, voices: [KnownVoice], items: [TodoItem], myName: String, todos: Bool = true, notes: [String] = []) -> [PersonSummary] {
    // The same few names come round in meeting after meeting: each is worked out once.
    var keys: [String: String] = [:]
    func key(_ name: String) -> String {
        if let known = keys[name] { return known }
        let made = personKey(name)
        keys[name] = made
        return made
    }
    var found: [String: PersonSummary] = [:]
    // Newest first, so the first spelling met of a name is the newest meeting's.
    for meeting in (tree?.allMeetings ?? []).sorted(by: newestFirst) {
        var counted: Set<String> = [""]
        for name in meeting.participants where counted.insert(key(name)).inserted {
            found[key(name), default: PersonSummary(id: key(name), name: plainName(name), lastMet: meetingDate(meeting))].meetings += 1
        }
    }
    for voice in voices where !key(voice.name).isEmpty {
        let id = key(voice.name)
        if found[id] != nil, found[id]?.voice == nil {
            found[id]?.voice = voice
        } else if found[id] == nil {
            found[id] = PersonSummary(id: id, name: plainName(voice.name), voice: voice)
        } else {
            // "Jane Doe" and "Jane Doe (Acme)" are two voices and one page: the second has a row of
            // its own, under its name in full, so it can still be merged or forgotten.
            found["voice " + voice.name] = PersonSummary(id: "voice " + voice.name, name: voice.name.trimmed, voice: voice)
        }
    }
    // Matched to a person as their file is (notesKey), so "AC-DC.md" is AC/DC's.
    var noted = Set(found.values.map { notesKey($0.name) })
    for name in notes where noted.insert(notesKey(name)).inserted && !key(name).isEmpty {
        found[key(name)] = found[key(name)] ?? PersonSummary(id: key(name), name: plainName(name))
    }
    if todos {
        let me = key(myName)
        for item in items where !item.todo.done {
            let owner = key(item.todo.owner)
            let whose = owner != me && isMe(item.todo.owner, myName) ? me : owner
            found[whose]?.openTodos += 1
        }
    }
    return found.values.sorted { a, b in
        if a.lastMet != b.lastMet { return (a.lastMet ?? .distantPast) > (b.lastMet ?? .distantPast) }
        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
}
