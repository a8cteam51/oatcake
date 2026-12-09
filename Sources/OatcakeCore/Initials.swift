// The letters on someone's avatar. Its colour, and whether a name is a person's at all, are the app's (Format.swift).

import Foundation

/**
 * Two letters for a full name ("JD" for Jane Doe), so people who share a first name, and so a
 * colour, can still be told apart, and one for a name of one word. Not what's in brackets ("Jane
 * Doe (Acme)") or a suffix ("Jane Doe Jr."), and a "Voice 2" shows its number. "?" when there's no
 * letter or digit to take.
 */
public func initials(_ name: String) -> String {
    let clean = name.replacingOccurrences(of: "^Voice ", with: "", options: .regularExpression)
    let suffixes: Set<String> = ["jr", "sr", "ii", "iii", "iv"]
    let words = clean.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
        .split(whereSeparator: \.isWhitespace)
        .filter { !suffixes.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
        .compactMap { $0.first { $0.isLetter || $0.isNumber } }
    return (words.count > 1 ? String([words[0], words[words.count - 1]]) : words.first.map(String.init) ?? "?").uppercased()
}
