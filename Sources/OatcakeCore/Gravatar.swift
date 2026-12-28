// Photos and public profiles for people, from Gravatar. This is the one place Oatcake asks a server
// about a person, so what it sends is kept to the least that works: a request to gravatar.com for
// the photo, and one to api.gravatar.com for the profile, each by the SHA-256 of the person's
// address, with no cookies, no API key and nothing kept by the connection. It happens while
// Settings › People › Show photos and profiles from Gravatar is on (Config.gravatarPhotos, on to
// start with), for the people gravatarPeople lists: those Oatcake recognises by voice who have an
// address, and those invited to the calls of the last day, today and tomorrow. What comes back is
// kept in the `avatars` folder (AvatarCache), so each address is asked about once a week at most.

import CryptoKit
import Foundation
import ImageIO

public enum Gravatar {
    /// Where photos are asked for. Tests put a stand-in on this Mac here; the app never asks anywhere else.
    public static let address = URL(string: "https://gravatar.com")!
    /// Where profiles are asked for: Gravatar's REST API (docs.gravatar.com), version 3.
    public static let apiAddress = URL(string: "https://api.gravatar.com")!

    /// What stands for an email address in the request: the SHA-256 of it, trimmed and in lower
    /// case, as Gravatar itself works it out.
    public static func hash(_ email: String) -> String {
        SHA256.hash(data: Data(email.trimmed.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The photo for an email address.
    public static func photoURL(for email: String) -> URL { photoURL(hash: hash(email), at: address) }

    /// 160 pixels across (an avatar is drawn at 30 points at most), and `d=404` so that someone with
    /// no photo is a plain "not found" rather than a picture Gravatar makes up for them.
    static func photoURL(hash: String, at base: URL) -> URL {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        parts.path = "/avatar/" + hash
        parts.query = "s=160&d=404"
        return parts.url ?? base
    }

    /// The public profile for an address's hash. Without an API key Gravatar gives the fields
    /// GravatarProfile keeps (and a few it doesn't), and up to four verified accounts; other links
    /// need a key, so they're left out.
    static func profileURL(hash: String, at base: URL) -> URL {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        parts.path = "/v3/profiles/" + hash
        return parts.url ?? base
    }

    /// Whether Gravatar may be asked at `base`: over https only. (http is let through for this
    /// Mac's own address, which is how the tests stand in for Gravatar, as for a calendar.)
    static func mayAsk(_ base: URL) -> Bool {
        let host = (base.host(percentEncoded: false) ?? "").lowercased()
        guard !host.isEmpty, let scheme = base.scheme?.lowercased() else { return false }
        return scheme == "https" || (scheme == "http" && ["127.0.0.1", "localhost"].contains(host))
    }

    /// Whether a redirect may be followed: only to `base` itself or a host of its own
    /// ("secure.gravatar.com"), over the same kind of connection. Hosts are compared whole, so
    /// "gravatar.com.example.net" and "notgravatar.com" aren't Gravatar's.
    static func isOwn(_ url: URL, of base: URL) -> Bool {
        guard let own = base.host(percentEncoded: false)?.lowercased(), let host = url.host(percentEncoded: false)?.lowercased(),
              let scheme = url.scheme?.lowercased(), scheme == base.scheme?.lowercased() else { return false }
        return (host == own || host.hasSuffix("." + own)) && url.port == base.port
    }

    /// A photo is refused at this size: one drawn 160 pixels across is a few thousand bytes.
    static let sizeLimit = 1_000_000
    /// A profile is refused at this size: one is a few thousand bytes.
    static let profileSizeLimit = 100_000

    /// What asking for one person's photo came to.
    enum Answer: Equatable, Sendable {
        case photo(Data)
        /// Gravatar has no photo for that address.
        case none
        /// It couldn't be asked: offline, or it took too long.
        case unreachable
        /// It answered with something that isn't kept: not a picture, too large, or a redirect elsewhere.
        case refused
    }

    /// What asking for one person's profile came to.
    enum ProfileAnswer: Equatable, Sendable {
        case profile(GravatarProfile)
        /// Gravatar has no public profile for that address, or one with nothing on it.
        case none
        /// It couldn't be asked: offline, or it took too long.
        case unreachable
        /// Gravatar said it has been asked too often (it allows 100 profiles an hour without a key).
        case busy
        /// It answered with something that isn't kept: not a profile, too large, or a redirect elsewhere.
        case refused
    }

    /// Whether the bytes are a picture: one image of a size Gravatar gives (2,048 pixels across at
    /// most), which can be drawn. It's drawn small here, so more than its first bytes are read.
    static func isImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...2048).contains(width), (1...2048).contains(height) else { return false }
        let small = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, small) != nil
    }

    /**
     * What Oatcake keeps of a profile Gravatar sent: the person's own words, so each is plain text
     * with nothing that can't be seen, on one line (the bio keeps its line breaks), and cut short if
     * it's long. A verified account is kept only if the profile shows it and its address is a web
     * page. nil for something that isn't a profile.
     */
    static func profile(from data: Data) -> GravatarProfile? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func line(_ key: String, _ limit: Int = 100) -> String? { plainText(json[key] as? String, limit: limit, lines: false) }
        let accounts = (json["verified_accounts"] as? [[String: Any]] ?? []).compactMap { account -> GravatarProfile.Account? in
            guard account["is_hidden"] as? Bool != true, let service = plainText(account["service_label"] as? String, limit: 40, lines: false),
                  let text = account["url"] as? String, let url = URL(string: text.trimmed), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.host(percentEncoded: false)?.isEmpty == false, text.count <= 400 else { return nil }
            return GravatarProfile.Account(service: service, url: url)
        }
        return GravatarProfile(displayName: line("display_name"), jobTitle: line("job_title"), company: line("company"),
                               location: line("location"), bio: plainText(json["description"] as? String, limit: 1_000, lines: true),
                               accounts: Array(accounts.prefix(10)))
    }

    /// Text from a profile as it's kept: without characters that can't be seen (some turn the text
    /// round), spaces run together, blank lines too, and no longer than `limit` letters. nil if nothing's left.
    static func plainText(_ text: String?, limit: Int, lines: Bool) -> String? {
        guard let text else { return nil }
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.filter {
            ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) || $0 == "\n" || $0 == "\t"
        }))
        let kept = (lines ? visible.components(separatedBy: "\n") : [visible])
            .map { $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmed }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        guard !kept.isEmpty else { return nil }
        return kept.count > limit ? String(kept.prefix(limit - 1)).trimmed + "…" : kept
    }
}

/// What Oatcake keeps of someone's public Gravatar profile, for their page: what Gravatar gives
/// without an API key, less what isn't shown.
public struct GravatarProfile: Codable, Equatable, Sendable {
    /// An account elsewhere that they've shown Gravatar is theirs.
    public struct Account: Codable, Equatable, Sendable {
        /// The service, as Gravatar names it ("GitHub").
        public var service: String
        public var url: URL
    }
    /// The name on their profile: what an invite that only had their address calls them (attendeeName).
    public var displayName: String?
    public var jobTitle: String?
    public var company: String?
    public var location: String?
    /// Their "about me", line breaks kept.
    public var bio: String?
    public var accounts: [Account] = []

    public var isEmpty: Bool { [displayName, jobTitle, company, location, bio].allSatisfy { $0 == nil } && accounts.isEmpty }

    /**
     * The profile as a person's page shows it, as Markdown to draw as one piece of text: the name in
     * bold, their job, company and location after it, the bio, then each verified account with its
     * address as its link's text, so a click goes where the text says. Everything from the profile is
     * written as itself, so none of it is read as Markdown (a link, a heading) or HTML.
     */
    public var markdown: String {
        let job = [jobTitle, company].compactMap { $0 }.joined(separator: ", ")
        let line = [displayName.map { "**\(literal($0))**" }, job.isEmpty ? nil : literal(job), location.map(literal)].compactMap { $0 }
        let links = accounts.compactMap { account -> String? in
            let address = account.url.absoluteString
            guard !address.contains(where: { $0.isWhitespace || "<>".contains($0) }) else { return nil }
            let text = address.replacingOccurrences(of: #"^https?://"#, with: "", options: [.regularExpression, .caseInsensitive])
            return "\(literal(account.service)): [\(literal(text))](<\(address)>)"
        }
        var parts: [String] = line.isEmpty ? [] : [line.joined(separator: " · ")]
        parts += bio.map { $0.components(separatedBy: "\n").map(literal) } ?? []
        if !links.isEmpty { parts.append(links.joined(separator: " · ")) }
        parts.append("From their public Gravatar profile.")
        return parts.joined(separator: "\n\n")
    }
}

/// Text written as itself in Markdown: every ASCII punctuation mark escaped, as CommonMark allows,
/// so nothing in it starts a link, emphasis, a heading, a list or HTML.
func literal(_ text: String) -> String {
    var out = ""
    for character in text {
        if character.isASCII, character.isPunctuation || character.isSymbol { out.append("\\") }
        out.append(character)
    }
    return out
}

/// Someone Gravatar may be asked about: the name Oatcake shows them by, and their address.
public struct GravatarPerson: Equatable, Sendable {
    public var name: String
    public var email: String
    /// Recognised by voice, at the address saved with their voice: the one their name is shown the
    /// photo of, whatever else is listed under it (photoAddresses).
    public var voice = false
}

/// "Jane Doe" from an attendee: the invite's name for them, or, when the invite only has their
/// address, the name on their Gravatar profile (`names`, by address in lower case), or else one
/// made from the address ("jane.doe@…").
public func attendeeName(_ a: CalendarEvent.Attendee, names: [String: String] = [:]) -> String {
    if let name = a.name, !name.isEmpty { return name }
    if let known = names[a.email.trimmed.lowercased()], !known.trimmed.isEmpty { return known.trimmed }
    return (a.email.split(separator: "@").first.map(String.init) ?? a.email)
        .split(whereSeparator: { "._-".contains($0) }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
}

/**
 * The email addresses of `attendees`, by the name each is listed under, for the ones the invite
 * gives one for: what a voice confirmed under that name on the call is saved with (saveMeeting).
 * None for a name that `all`, everyone on the invite, lists under two different addresses: which
 * of them the voice is can't be told, and the wrong address would stay with that person's voice.
 * Names are told apart as personKey has them, as for photos: "José Smith" and "Jose Smith" are one.
 * None, either, for an address that has its name from Gravatar alone (`names`) when one of `voices`,
 * the people Oatcake recognises, has that name and an address already: whoever has an address
 * chooses the name on its profile, so it doesn't take the place of the address saved with a voice.
 * Someone with no address yet is still given it.
 */
public func attendeeEmails(_ attendees: [CalendarEvent.Attendee], among all: [CalendarEvent.Attendee], names: [String: String] = [:],
                           voices: [KnownVoice] = []) -> [String: String] {
    func key(_ a: CalendarEvent.Attendee) -> String { personKey(attendeeName(a, names: names)) }
    var claimed: [String: Set<String>] = [:]
    for a in all where a.declined != true && a.resource != true && !a.email.trimmed.isEmpty {
        claimed[key(a), default: []].insert(a.email.trimmed.lowercased())
    }
    let settled = Set(voices.filter { inviteEmail($0.email) != nil }.map { personKey($0.name) })
    func replacesByGravatarsName(_ a: CalendarEvent.Attendee) -> Bool { key(a) != personKey(attendeeName(a)) && settled.contains(key(a)) }
    return Dictionary(attendees.filter { !$0.email.trimmed.isEmpty && (claimed[key($0)]?.count ?? 1) == 1 && !replacesByGravatarsName($0) }
        .map { (attendeeName($0, names: names), $0.email) }, uniquingKeysWith: { first, _ in first })
}

/**
 * Everyone Gravatar is asked about, each under the name Oatcake shows them by: the people it
 * recognises by voice who have an address, then the people invited to the calls under Upcoming
 * (today's and tomorrow's) and to those of the last day, so Who's who still has them once the call
 * is over. You're among them, under your name, when an invite lists you by it. Not rooms, and not
 * anyone who declined. A voice's address is the only one for its name, whatever an invite lists
 * under it; names are told apart as personKey has them. A name only invites have is here once for
 * each address listed under it: which of them is that person's can't be told, so nobody of that
 * name is shown a photo (photoAddresses). They're still asked about, so the name Gravatar has for an
 * address stays known and what's kept for it isn't cleared and fetched again. `names` are
 * Gravatar's names for addresses, for attendeeName. Whether an address is left out as listed under
 * a voice's name goes by the invite alone: left out for the name Gravatar gave it, what's kept for
 * it would be cleared, that name with it, and the address asked about again, pass after pass. So it
 * stays, under Gravatar's name, and the voice keeps its own photo (photoAddresses).
 */
public func gravatarPeople(voices: [KnownVoice], events: [CalendarEvent], now: Date, names: [String: String] = [:],
                           calendar: Calendar = .current) -> [GravatarPerson] {
    var people: [GravatarPerson] = []
    var voiced = Set<String>()
    var listed = Set<[String]>()
    for voice in voices {
        guard let email = inviteEmail(voice.email)?.lowercased(), voiced.insert(personKey(voice.name)).inserted else { continue }
        people.append(GravatarPerson(name: voice.name, email: email, voice: true))
    }
    let end = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) ?? now
    let since = now.addingTimeInterval(-86_400)
    for event in events.filter({ !$0.allDay && $0.endDate > since && $0.startDate < end }).sorted(by: { $0.startDate < $1.startDate }) {
        for a in event.attendees where a.declined != true && a.resource != true {
            let name = attendeeName(a, names: names)
            // By the invite alone, not `names`: Gravatar's name for an address never takes it out.
            guard let email = inviteEmail(a.email)?.lowercased(), !voiced.contains(personKey(attendeeName(a))),
                  listed.insert([personKey(name), email]).inserted else { continue }
            people.append(GravatarPerson(name: name, email: email))
        }
    }
    return people
}

/// Whose photo and profile are shown under each name, as people are told apart by it (personKey,
/// so "José Smith" and "Jose Smith" have one): the one address listed under it. A name two addresses
/// are listed under has none: an invite can list anyone's address under a name, and showing the first
/// seen would show one person's photo as another's. A voice's name has the address saved with the
/// voice, whoever else Gravatar gives that name.
public func photoAddresses(_ people: [GravatarPerson]) -> [String: String] {
    var claimed: [String: Set<String>] = [:]
    for person in people { claimed[personKey(person.name), default: []].insert(person.email) }
    var shown = claimed.compactMapValues { $0.count == 1 ? $0.first : nil }
    for person in people where person.voice { shown[personKey(person.name)] = person.email }
    return shown
}

/// Follows a redirect only within Gravatar. Any other comes back as the answer itself, which isn't
/// a photo or a profile, so the address's hash is never sent on to a host that wasn't asked.
private final class GravatarRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    let bases: [URL]
    init(bases: [URL]) { self.bases = bases }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map { url in bases.contains { Gravatar.isOwn(url, of: $0) } } == true ? request : nil)
    }
}

/// The connection Gravatar is asked over, for one pass through the people: it keeps no cookies, no
/// cache and no credentials, in memory or on disk, and says only that it's Oatcake.
struct GravatarSession: Sendable {
    let base: URL
    let api: URL
    private let session: URLSession

    init(base: URL = Gravatar.address, api: URL = Gravatar.apiAddress) {
        self.base = base
        self.api = api
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Short: a photo that doesn't come is only a letter avatar for a while longer.
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        // In place of what macOS would say by itself: the system's version and the Mac's languages.
        configuration.httpAdditionalHeaders = ["User-Agent": "Oatcake", "Accept": "image/png, image/jpeg", "Accept-Language": "en"]
        session = URLSession(configuration: configuration, delegate: GravatarRedirects(bases: [base, api]), delegateQueue: nil)
    }

    func finish() { session.invalidateAndCancel() }

    /// Asks for the photo of the address with this hash. Nothing is written here.
    func photo(hash: String) async -> Gravatar.Answer {
        guard Gravatar.mayAsk(base) else { return .refused }
        do {
            let (bytes, response) = try await session.bytes(for: URLRequest(url: Gravatar.photoURL(hash: hash, at: base)))
            // Whatever is left of an answer that's refused part-way isn't waited for.
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { return .refused }
            if http.statusCode == 404 { return .none }
            // The type it says it is, not one macOS has guessed from the bytes.
            let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").trimmed.lowercased()
            guard http.statusCode == 200, type.hasPrefix("image/"), response.expectedContentLength < Int64(Gravatar.sizeLimit) else { return .refused }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                guard data.count < Gravatar.sizeLimit else { return .refused }
            }
            return Gravatar.isImage(data) ? .photo(data) : .refused
        } catch {
            return .unreachable
        }
    }

    /// Asks for the public profile of the address with this hash, with no API key. Nothing is written here.
    func profile(hash: String) async -> Gravatar.ProfileAnswer {
        guard Gravatar.mayAsk(api) else { return .refused }
        do {
            var request = URLRequest(url: Gravatar.profileURL(hash: hash, at: api))
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { return .refused }
            // No profile, or one its owner has turned off.
            if http.statusCode == 404 { return .none }
            if http.statusCode == 429 { return .busy }
            let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").trimmed.lowercased()
            guard http.statusCode == 200, type.hasPrefix("application/json"), response.expectedContentLength < Int64(Gravatar.profileSizeLimit) else { return .refused }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                guard data.count < Gravatar.profileSizeLimit else { return .refused }
            }
            guard let profile = Gravatar.profile(from: data) else { return .refused }
            return profile.isEmpty ? .none : .profile(profile)
        } catch {
            return .unreachable
        }
    }
}

/// What's kept from Gravatar for the addresses asked about, by address (in lower case).
public struct GravatarFound: Equatable, Sendable {
    /// The photo's file, for each address that has one.
    public var photos: [String: URL] = [:]
    public var profiles: [String: GravatarProfile] = [:]
    public init() {}
}

/**
 * What's fetched from Gravatar, in the `avatars` folder of Oatcake's data folder: for each address,
 * by its hash, a file with the photo and one with the profile (`<hash>.json`), and `checked.json`,
 * which says when each hash was last asked about and what came back. "No photo" and "no profile"
 * are remembered too, so the same address isn't asked about again for 30 days; a photo is asked
 * about again after 30 days, and a profile after 7, since a job or a bio changes more often than a
 * photo matters. Everything here can be read only by your user account, and the whole folder goes
 * when the switch is turned off.
 */
public struct AvatarCache: Sendable {
    public var folder: URL
    var base = Gravatar.address
    var api = Gravatar.apiAddress
    var now: @Sendable () -> Date = { Date() }

    public init(folder: URL = Paths.avatars) { self.folder = folder }

    /// A photo, or a miss of either kind, is asked about again after this long.
    static let askAgainAfter: TimeInterval = 30 * 86_400
    /// A profile is asked about again after this long.
    static let profileAgainAfter: TimeInterval = 7 * 86_400
    /// After a pass that couldn't reach Gravatar (or was told it had asked too often), and after an
    /// answer that was refused: later, not in a loop.
    static let retryUnreachableAfter: TimeInterval = 3_600
    static let retryRefusedAfter: TimeInterval = 86_400
    /// How many people are asked about at once.
    static let atOnce = 3

    /// What checked.json holds for one hash: the photo's answer, then the profile's.
    struct Entry: Codable, Equatable {
        /// Gravatar's last answer: a photo (the file beside this one) or none. nil until it has answered.
        var photo: Bool?
        var answeredAt: String?
        /// Asking failed since: not before this time again.
        var retryAt: String?
        /// The same for the profile (the `.json` file beside this one).
        var profile: Bool?
        var profileAnsweredAt: String?
        var profileRetryAt: String?
    }

    private var indexFile: URL { folder.appendingPathComponent("checked.json") }
    private func photoFile(_ hash: String) -> URL { folder.appendingPathComponent(hash) }
    private func profileFile(_ hash: String) -> URL { folder.appendingPathComponent(hash + ".json") }

    func entries() -> [String: Entry] { tryJSON([String: Entry].self, indexFile) ?? [:] }

    private func save(_ entries: [String: Entry]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try writeAtomic(indexFile, try encodeJSON(entries) + "\n", permissions: 0o600)
    }

    /// Whether one kind of answer is due to be asked for again: never asked, its wait after a
    /// failure over, or `again` since it was answered (`askAgainAfter` for "none").
    private func isDue(found: Bool?, answeredAt: String?, retryAt: String?, again: TimeInterval, at time: Date) -> Bool {
        if let retry = parseISO(retryAt) { return time >= retry }
        guard let answered = parseISO(answeredAt) else { return true }
        return time.timeIntervalSince(answered) >= (found == true ? again : Self.askAgainAfter)
    }

    private func photoDue(_ entry: Entry?, at time: Date) -> Bool {
        isDue(found: entry?.photo, answeredAt: entry?.answeredAt, retryAt: entry?.retryAt, again: Self.askAgainAfter, at: time)
    }

    private func profileDue(_ entry: Entry?, at time: Date) -> Bool {
        isDue(found: entry?.profile, answeredAt: entry?.profileAnsweredAt, retryAt: entry?.profileRetryAt, again: Self.profileAgainAfter, at: time)
    }

    /**
     * What's still kept for an address nobody has any more: only that Gravatar had no photo or no
     * profile for it, until that's 30 days old, so someone who comes back onto an invite a week
     * later isn't asked about again. A photo, a profile and anything else goes at once.
     */
    private func missesOnly(_ entry: Entry, at time: Date) -> Entry? {
        var kept = Entry()
        if entry.photo == false, !photoDue(entry, at: time) { (kept.photo, kept.answeredAt) = (false, entry.answeredAt) }
        if entry.profile == false, !profileDue(entry, at: time) { (kept.profile, kept.profileAnsweredAt) = (false, entry.profileAnsweredAt) }
        return kept == Entry() ? nil : kept
    }

    /// Each address worth asking about, in lower case, with its hash: the first of any that are the same.
    private func hashed(_ addresses: [String]) -> [(email: String, hash: String)] {
        var seen = Set<String>()
        return addresses.compactMap { inviteEmail($0)?.lowercased() }.filter { seen.insert($0).inserted }.map { ($0, Gravatar.hash($0)) }
    }

    /// The photo and the profile kept for each of these addresses that has them. Reads the disk only.
    public func found(_ addresses: [String]) -> GravatarFound {
        let entries = entries()
        var found = GravatarFound()
        for (email, hash) in hashed(addresses) {
            if entries[hash]?.photo == true, FileManager.default.exists(photoFile(hash)) { found.photos[email] = photoFile(hash) }
            if entries[hash]?.profile == true, let profile = tryJSON(GravatarProfile.self, profileFile(hash)) { found.profiles[email] = profile }
        }
        return found
    }

    /// Turning the switch off: every photo and profile fetched, and the record of what was asked, is deleted.
    public func clear() {
        orLog(.files, "Deleting the photos and profiles", once: true, missingIsFine: true) { try FileManager.default.removeItem(at: folder) }
    }

    /**
     * One pass, for the app to run in the background at launch, when the switch, the people or the
     * calendar change, and now and then while it's open. With the switch off, nothing is asked and
     * the folder is deleted. With it on: what's kept for an address nobody has any more is deleted
     * (someone forgotten, an address removed or replaced by a newer one, a call that has gone from
     * the calendar), all but a recent miss (missesOnly); then Gravatar is asked about each address
     * whose photo or profile is due, a few at a time, in the order they're given. Once Gravatar says
     * it has been asked for too many profiles, no more are asked for until a later pass. A failure
     * says nothing and changes nothing on screen: it's tried again on a later pass. Returns what's
     * kept for these addresses.
     */
    @concurrent @discardableResult
    public func refresh(_ config: Config, addresses: [String]) async -> GravatarFound {
        guard config.gravatarPhotos else {
            clear()
            return GravatarFound()
        }
        let started = now()
        let people = hashed(addresses)
        let wanted = Set(people.map(\.hash))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name != indexFile.lastPathComponent {
            let hash = name.hasSuffix(".json") ? String(name.dropLast(5)) : name
            if !wanted.contains(hash) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        }
        var entries = entries()
        let kept = entries.reduce(into: [String: Entry]()) { kept, item in
            kept[item.key] = wanted.contains(item.key) ? item.value : missesOnly(item.value, at: started)
        }
        if kept != entries {
            entries = kept
            try? save(entries)
        }

        let due = people.map(\.hash).filter { photoDue(entries[$0], at: started) || profileDue(entries[$0], at: started) }
        if !due.isEmpty {
            let gravatar = GravatarSession(base: base, api: api)
            defer { gravatar.finish() }
            let busy = Locked(false)
            let ask = { @Sendable (hash: String, photo: Bool, profile: Bool) async -> (String, Gravatar.Answer?, Gravatar.ProfileAnswer?) in
                let picture = photo ? await gravatar.photo(hash: hash) : nil
                guard profile, !busy.value else { return (hash, picture, nil) }
                let answer = await gravatar.profile(hash: hash)
                if answer == .busy { busy.value = true }
                return (hash, picture, answer)
            }
            await withTaskGroup(of: (String, Gravatar.Answer?, Gravatar.ProfileAnswer?).self) { group in
                var waiting = due[...]
                func next() {
                    guard let hash = waiting.popFirst() else { return }
                    let (photo, profile) = (photoDue(entries[hash], at: started), profileDue(entries[hash], at: started))
                    group.addTask { await ask(hash, photo, profile) }
                }
                for _ in 0..<Self.atOnce { next() }
                for await (hash, photo, profile) in group {
                    // Stopped part-way (the switch went off, or the people changed and a new pass is
                    // waiting): what was cut short isn't a failure to remember.
                    guard !Task.isCancelled else {
                        group.cancelAll()
                        break
                    }
                    if let photo { record(photo, for: hash, in: &entries) }
                    if let profile { record(profile, for: hash, in: &entries) }
                    try? save(entries)
                    next()
                }
            }
        }
        return found(addresses)
    }

    /// Keeps one photo answer: the photo's file (written in one step, readable only by you) and what
    /// checked.json says of it. A photo that can't be written is tried again like any other failure.
    private func record(_ answer: Gravatar.Answer, for hash: String, in entries: inout [String: Entry]) {
        let time = now()
        var entry = entries[hash] ?? Entry()
        switch answer {
        case .photo(let data):
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try writeAtomic(photoFile(hash), data, permissions: 0o600)
                (entry.photo, entry.answeredAt, entry.retryAt) = (true, isoString(time), nil)
            } catch {
                entry.retryAt = isoString(time.addingTimeInterval(Self.retryUnreachableAfter))
            }
        case .none:
            try? FileManager.default.removeItem(at: photoFile(hash))
            (entry.photo, entry.answeredAt, entry.retryAt) = (false, isoString(time), nil)
        // The photo already kept, if there is one, stays until Gravatar gives another answer.
        case .unreachable: entry.retryAt = isoString(time.addingTimeInterval(Self.retryUnreachableAfter))
        case .refused: entry.retryAt = isoString(time.addingTimeInterval(Self.retryRefusedAfter))
        }
        entries[hash] = entry
    }

    /// Keeps one profile answer, as a photo's is kept.
    private func record(_ answer: Gravatar.ProfileAnswer, for hash: String, in entries: inout [String: Entry]) {
        let time = now()
        var entry = entries[hash] ?? Entry()
        switch answer {
        case .profile(let profile):
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try writeAtomic(profileFile(hash), try encodeJSON(profile) + "\n", permissions: 0o600)
                (entry.profile, entry.profileAnsweredAt, entry.profileRetryAt) = (true, isoString(time), nil)
            } catch {
                entry.profileRetryAt = isoString(time.addingTimeInterval(Self.retryUnreachableAfter))
            }
        case .none:
            try? FileManager.default.removeItem(at: profileFile(hash))
            (entry.profile, entry.profileAnsweredAt, entry.profileRetryAt) = (false, isoString(time), nil)
        // The profile already kept, if there is one, stays until Gravatar gives another answer.
        case .unreachable, .busy: entry.profileRetryAt = isoString(time.addingTimeInterval(Self.retryUnreachableAfter))
        case .refused: entry.profileRetryAt = isoString(time.addingTimeInterval(Self.retryRefusedAfter))
        }
        entries[hash] = entry
    }
}
