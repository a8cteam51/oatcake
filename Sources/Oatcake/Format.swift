// People, folders and paths, formatted the way the design shows them. Dates, times and lengths of
// time are the core's (Dates.swift).

import OatcakeCore
import SwiftUI

/// The meeting's folder path for display: "Team 51 › Leads sync". "" is the top level.
func folderPath(_ rel: String) -> String { rel.isEmpty ? "Meetings" : rel.split(separator: "/").joined(separator: " › ") }
func baseName(_ rel: String) -> String { rel.split(separator: "/").last.map(String.init) ?? rel }
func parentOf(_ rel: String) -> String { rel.split(separator: "/").dropLast().joined(separator: "/") }

/// The folder's name (or whole path) says the same as the title, e.g. "Team 51/Leads sync" for "Team 51 – Leads sync".
func sameAsFolder(_ title: String, _ folder: String) -> Bool {
    !folder.isEmpty && !loose(title).isEmpty && (loose(title) == loose(baseName(folder)) || loose(title) == loose(folder))
}
/// The path above a title, without its last part when that only repeats the title.
func pathAbove(_ folder: String, _ title: String) -> String { folderPath(sameAsFolder(title, folder) ? parentOf(folder) : folder) }

/// An owner as shown: "You" for you.
func ownerLabel(_ owner: String, _ myName: String) -> String { isMe(owner, myName) ? "You" : owner }

/// Said when a to-do that was ticked turns out to be worded differently in its file now (it was
/// edited there since this was read): nothing is ticked, and what's shown is read again.
let todoChangedMessage = "That to-do has changed in its meeting since this list was read, so it wasn’t ticked. The list has been read again."


/// What the middle column lists: a folder's own meetings, or every meeting for the top level.
func listedIn(_ folder: TreeNode?) -> [TreeNode] {
    guard let folder else { return [] }
    return (folder.path.isEmpty ? folder.allMeetings : folder.meetings).sorted(by: newestFirst)
}

/// What it lists for a tag or category chosen in the sidebar instead (`group`): its meetings from
/// every folder, newest first. `folder` is the top level then, which the group narrows.
func listedIn(_ folder: TreeNode?, group: MeetingGroup?) -> [TreeNode] {
    guard let group, let folder else { return listedIn(folder) }
    return groupMeetings(group, in: folder)
}

extension MeetingGroup {
    /// Which of the two it is, as the meeting list says under its name.
    var kind: String {
        switch self {
        case .tag: "Tag"
        case .category: "Category"
        }
    }
}

/// The first `count` of what `listedIn` gives, found without sorting the whole library for them.
func newestIn(_ folder: TreeNode?, _ count: Int) -> [TreeNode] {
    guard let folder, count > 0 else { return [] }
    var newest: [TreeNode] = []
    for m in folder.path.isEmpty ? folder.allMeetings : folder.meetings {
        guard newest.count < count || newestFirst(m, newest[newest.count - 1]) else { continue }
        newest.insert(m, at: newest.firstIndex { newestFirst(m, $0) } ?? newest.count)
        if newest.count > count { newest.removeLast() }
    }
    return newest
}

// MARK: - People

private let hues = SwatchColour.allCases.map(\.hue)
/// The colours Oatcake gave, by first name (firstNameKey).
private let colorsKey = "personColors"
/// Colours you chose, by full name (personKey): apart from the first-name colours above, which a
/// one-word name ("Jane") would otherwise share with everyone of that first name.
private let chosenColorsKey = "personChosenColors"
/// Bumped when you choose someone's colour, so avatars already on screen take it straight away.
let colorsChangedKey = "personColorsChanged"

/**
 * Colours kept by an earlier version, under names as they were written (in lower case), are kept
 * under the keys above instead, so "José Smith" and "Jose Smith" have one: run at launch. Where two
 * spellings each had a colour, one is kept (rekeyed). Once that's done there's nothing to change.
 */
func rekeyColors() {
    var changed = false
    for (key, by) in [(colorsKey, firstNameKey), (chosenColorsKey, personKey)] as [(String, (String) -> String)] {
        guard let kept = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] else { continue }
        let folded = rekeyed(kept, by: by)
        if folded != kept {
            UserDefaults.standard.set(folded, forKey: key)
            changed = true
        }
    }
    if changed { UserDefaults.standard.set(UserDefaults.standard.integer(forKey: colorsChangedKey) + 1, forKey: colorsChangedKey) }
}

extension SwatchColour {
    var swatch: Color { oklch(0.55, 0.15, hue) }
}

/// The colour you chose for someone on the People page (an index into the palette), if you did.
func chosenColor(_ name: String) -> Int? {
    let chosen = (UserDefaults.standard.dictionary(forKey: chosenColorsKey) as? [String: Int]) ?? [:]
    return chosen[personKey(name)].flatMap { hues.indices.contains($0) ? $0 : nil }
}

/// Chooses someone's colour (nil: back to the one Oatcake gave them). It's kept under their full
/// name, ahead of the one their first name has, so two people called Jane can have different colours.
func chooseColor(_ index: Int?, for name: String) {
    var chosen = (UserDefaults.standard.dictionary(forKey: chosenColorsKey) as? [String: Int]) ?? [:]
    chosen[personKey(name)] = index
    UserDefaults.standard.set(chosen, forKey: chosenColorsKey)
    UserDefaults.standard.set(UserDefaults.standard.integer(forKey: colorsChangedKey) + 1, forKey: colorsChangedKey)
}

/// A chosen colour goes with the name when someone is renamed or merged into someone else on the
/// People page, unless the name they now go by has one. The old name keeps it too: meetings already saved
/// still use that name.
func carryChosenColor(from old: String, to new: String) {
    guard let index = chosenColor(old), chosenColor(new) == nil else { return }
    chooseColor(index, for: new)
}

/**
 * Each person keeps one colour everywhere and for good: the first time a name is seen it takes the
 * palette's least-used hue (in the order above, which spreads early picks around the wheel), and that
 * choice is remembered. Keyed by first name, so "Jane" and "Jane Doe" match, unless you've chosen a
 * colour for the full name.
 */
private func hueFor(_ name: String, remember: Bool) -> Double {
    var all = (UserDefaults.standard.dictionary(forKey: colorsKey) as? [String: Int]) ?? [:]
    if let chosen = chosenColor(name) { return hues[chosen] }
    let key = firstNameKey(name)
    if let i = all[key], hues.indices.contains(i) { return hues[i] }
    let uses = hues.indices.map { i in all.values.filter { $0 == i }.count }
    let index = uses.firstIndex(of: uses.min()!)!
    // A name typed but not yet saved (in review) gets a colour without claiming one.
    if remember {
        all[key] = index
        UserDefaults.standard.set(all, forKey: colorsKey)
    }
    return hues[index]
}

/// Claims a colour for someone seen for the first time, as hueFor does, from outside a view's body:
/// drawing only reads. Avatars already drawn are told, in case two new names were drawn in the same
/// free colour and the second has just been given another.
func rememberColor(_ name: String) {
    let known = (UserDefaults.standard.dictionary(forKey: colorsKey) as? [String: Int])?[firstNameKey(name)].map(hues.indices.contains) ?? false
    guard !known, chosenColor(name) == nil, isAPerson(name) else { return }
    _ = hueFor(name, remember: true)
    UserDefaults.standard.set(UserDefaults.standard.integer(forKey: colorsChangedKey) + 1, forKey: colorsChangedKey)
}

/**
 * Colours for the names on a Who's who screen, where nothing is claimed until the meeting is saved:
 * someone seen before keeps their colour, and each new name takes the next free one, in the order
 * saving will then claim them. Without this, every new name would show the same least-used colour.
 */
func provisionalColors(_ names: [String]) -> [String: Color] {
    provisionalHues(names).mapValues { oklch(0.55, 0.15, $0) }
}

/// The same colours for those names written as text (the review transcript's speaker names), where
/// the avatar's own shade is too close to the window behind it to read comfortably.
func provisionalNameColors(_ names: [String]) -> [String: Color] {
    provisionalHues(names).mapValues(nameColor)
}

private func provisionalHues(_ names: [String]) -> [String: Double] {
    let all = (UserDefaults.standard.dictionary(forKey: colorsKey) as? [String: Int]) ?? [:]
    var uses = hues.indices.map { i in all.values.filter { $0 == i }.count }
    var taken: [String: Int] = [:]
    var out: [String: Double] = [:]
    for name in names where isAPerson(name) {
        let key = firstNameKey(name)
        let index: Int
        if let known = chosenColor(name) ?? all[key] ?? taken[key], hues.indices.contains(known) {
            index = known
        } else {
            index = uses.firstIndex(of: uses.min()!)!
            uses[index] += 1
            taken[key] = index
        }
        out[name] = hues[index]
    }
    return out
}

/**
 * A person's hue as a colour for their name in text: darker than the avatar's on a light window and
 * lighter on a dark one, so that every hue in the palette stands at least 4.5:1 against the window
 * (worked out for each of the twelve against the window's own background, light and dark).
 */
private func nameColor(_ hue: Double) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let (r, g, b) = oklchRGB(dark ? 0.78 : 0.47, dark ? 0.12 : 0.15, hue)
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    })
}

struct Person {
    var initial: String
    var color: Color
}

/// A person's avatar colour and initials (the core's): the same colour on every screen.
func person(_ name: String, remember: Bool = true) -> Person {
    let initial = initials(name)
    // A label (isAPerson) is someone different in each meeting: its avatar is grey.
    if !isAPerson(name) {
        return Person(initial: initial, color: Color(nsColor: .systemGray))
    }
    return Person(initial: initial, color: oklch(0.55, 0.15, hueFor(name, remember: remember)))
}

/// The design's oklch(L C h) colours, in sRGB.
func oklch(_ l: Double, _ c: Double, _ h: Double) -> Color {
    let (r, g, b) = oklchRGB(l, c, h)
    return Color(.sRGB, red: r, green: g, blue: b)
}

private func oklchRGB(_ l: Double, _ c: Double, _ h: Double) -> (Double, Double, Double) {
    let a = c * cos(h * .pi / 180), b = c * sin(h * .pi / 180)
    let l_ = l + 0.3963377774 * a + 0.2158037573 * b
    let m_ = l - 0.1055613458 * a - 0.0638541728 * b
    let s_ = l - 0.0894841775 * a - 1.2914855480 * b
    let (L, M, S) = (l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_)
    let r = 4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S
    let g = -1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S
    let bl = -0.0041960863 * L - 0.7034186147 * M + 1.7076147010 * S
    func gamma(_ x: Double) -> Double {
        let v = max(0, min(1, x))
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }
    return (gamma(r), gamma(g), gamma(bl))
}
