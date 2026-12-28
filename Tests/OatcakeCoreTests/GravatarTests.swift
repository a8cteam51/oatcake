import CoreGraphics
import Foundation
import ImageIO
@testable import OatcakeCore
import Testing

@Suite struct GravatarTests {
    private static let jane = "jane.doe@example.com"
    /// `printf 'jane.doe@example.com' | shasum -a 256`
    private static let janeHash = "86e0b9e56c17cc4d12387e1949b85053fbe73bc3ce5a1188713a9d300cc6133d"

    /// A small picture, as Gravatar would send one.
    private static func png() throws -> Data {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// Oatcake's data folder for a test: voiceprints.json with these people (name: email address, or
    /// nil for none), and where the `avatars` folder goes.
    private struct Home {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-gravatar-\(UUID().uuidString)")
        var voiceprints: URL { dir.appendingPathComponent("voiceprints.json") }
        var avatars: URL { dir.appendingPathComponent("avatars") }
        let clock = Locked(Date(timeIntervalSince1970: 1_800_000_000))

        init(_ people: [String: String?]) throws {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let sample = Voiceprints.Sample(embedding: [1, 0], call: "a", at: "2026-11-01T10:00:00.000Z")
            try Voiceprints(model: voiceprintModel, people: people.mapValues { .init(samples: [sample], email: $0) }).save(voiceprints)
        }

        /// The cache, asking `standIn` in Gravatar's place for photos and `profiles` for profiles
        /// (nothing listens at port 1, so with none, a profile can't be reached), by this test's clock.
        func cache(asking standIn: StandIn, profiles: StandIn? = nil) -> AvatarCache {
            cache(at: standIn.address, profiles: profiles?.address ?? "http://127.0.0.1:1")
        }

        func cache(at address: String, profiles: String? = nil) -> AvatarCache {
            var cache = AvatarCache(folder: avatars)
            cache.base = URL(string: address)!
            cache.api = URL(string: profiles ?? address)!
            cache.now = { [clock] in clock.value }
            return cache
        }

        func wait(_ seconds: TimeInterval) { clock.value = clock.value.addingTimeInterval(seconds) }
        func kept() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: avatars.path)) ?? []).sorted() }
        func remove() { try? FileManager.default.removeItem(at: dir) }
    }

    private static func mode(_ file: URL) throws -> Int {
        try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
    }

    private static var photosOn: Config { with(Config.defaults()) { $0.gravatarPhotos = true } }
    private static var photosOff: Config { with(Config.defaults()) { $0.gravatarPhotos = false } }
    private static func path(_ email: String) -> String { "/avatar/\(Gravatar.hash(email))?s=160&d=404" }

    /// What's sent for an address is the SHA-256 of it, trimmed and in lower case, and nothing else of it.
    @Test func addressForAnEmail() {
        #expect(Gravatar.hash(Self.jane) == Self.janeHash)
        #expect(Gravatar.hash("  Jane.Doe@Example.COM \n") == Self.janeHash)
        #expect(Gravatar.hash("jane.doe@example.org") != Self.janeHash)
        #expect(Gravatar.photoURL(for: " Jane.Doe@example.com").absoluteString == "https://gravatar.com/avatar/\(Self.janeHash)?s=160&d=404")
    }

    /// Photos are asked for over https, and a redirect is followed only to Gravatar's own hosts.
    @Test func onlyGravatarsOwnHosts() throws {
        let gravatar = Gravatar.address
        let own = { (address: String) in Gravatar.isOwn(URL(string: address)!, of: gravatar) }
        #expect(own("https://gravatar.com/avatar/x") && own("https://secure.gravatar.com/avatar/x") && own("https://GRAVATAR.com/avatar/x"))
        #expect(!own("http://gravatar.com/avatar/x") && !own("https://gravatar.com.example.net/avatar/x") && !own("https://notgravatar.com/avatar/x"))
        #expect(!own("https://example.com/gravatar.com") && !own("https://gravatar.com:8443/avatar/x") && !own("https://user@example.com/avatar/x"))
        #expect(Gravatar.mayAsk(gravatar) && Gravatar.mayAsk(URL(string: "http://127.0.0.1:8080")!))
        #expect(!Gravatar.mayAsk(URL(string: "http://gravatar.com")!) && !Gravatar.mayAsk(URL(string: "ftp://gravatar.com")!))
    }

    /// Only something shaped like an address is kept from an invite.
    @Test func addressesFromInvites() {
        #expect(inviteEmail("  jane.doe@example.com\n") == "jane.doe@example.com")
        #expect(inviteEmail("") == nil && inviteEmail(nil) == nil && inviteEmail("Jane Doe") == nil)
        #expect(inviteEmail("jane@") == nil && inviteEmail("@example.com") == nil && inviteEmail("jane doe@example.com") == nil && inviteEmail("a@b@c") == nil)
        #expect(inviteEmail(String(repeating: "a", count: 250) + "@example.com") == nil)
    }

    /// A photo is kept in a file only you can read, and "no photo" is remembered too: neither address
    /// is asked about again for 30 days. Someone with no address is never asked about.
    @Test func keepsAPhotoAndRemembersAMiss() async throws {
        let home = try Home(["Jane Doe": Self.jane, "John Smith": "john.smith@example.com", "Joe Bloggs": nil])
        defer { home.remove() }
        let png = try Self.png()
        let janeHasPhoto = Locked(true)
        let gravatar = try await StandIn { request in
            guard request.path == Self.path(Self.jane), janeHasPhoto.value else { return .init(status: 404, body: Data("Not found".utf8)) }
            return .init(headers: ["Content-Type": "image/png", "Set-Cookie": "visitor=1; Path=/"], body: png)
        }
        let cache = home.cache(asking: gravatar)
        let photo = home.avatars.appendingPathComponent(Self.janeHash)

        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints) == ["Jane Doe": photo])
        #expect(try Data(contentsOf: photo) == png)
        #expect(try Self.mode(photo) == 0o600 && Self.mode(home.avatars.appendingPathComponent("checked.json")) == 0o600 && Self.mode(home.avatars) == 0o700)
        #expect(home.kept() == [Self.janeHash, "checked.json"])
        #expect(cache.entries()[Gravatar.hash("john.smith@example.com")]?.photo == false)
        // One request for each person with an address, for the hash and nothing else; it names itself only as Oatcake.
        #expect(gravatar.requests.map(\.path).sorted() == [Self.path(Self.jane), Self.path("john.smith@example.com")].sorted())
        #expect(gravatar.requests.allSatisfy { $0.headers["user-agent"] == "Oatcake" && $0.headers["cookie"] == nil && $0.headers["referer"] == nil && $0.body.isEmpty })

        // Asked again straight away, and for the 30 days after: nothing is sent.
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints) == ["Jane Doe": photo])
        home.wait(30 * 86_400 - 60)
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints) == ["Jane Doe": photo])
        #expect(gravatar.requests.count == 2 && cache.photos(voiceprints: home.voiceprints) == ["Jane Doe": photo])

        // After 30 days both are asked about again, the photo and the miss. The cookie Gravatar set isn't sent back.
        home.wait(120)
        janeHasPhoto.value = false
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).isEmpty)
        #expect(gravatar.requests.count == 4 && gravatar.requests.allSatisfy { $0.headers["cookie"] == nil })
        // The photo they've since taken down goes from here too.
        #expect(home.kept() == ["checked.json"] && cache.entries()[Self.janeHash]?.photo == false)
    }

    /// An answer that isn't a small picture from Gravatar itself is refused: nothing of it is kept.
    @Test func refusesWhatIsNotAPhoto() async throws {
        let home = try Home(["Jane Doe": "page@example.com", "Jane Smith": "notapicture@example.com", "Joe Bloggs": "large@example.com",
                             "John Smith": "elsewhere@example.com", "Richard Roe": "moved@example.com"])
        defer { home.remove() }
        let png = try Self.png()
        let elsewhere = try await StandIn { _ in .init(headers: ["Content-Type": "image/png"], body: png) }
        let own = Locked("")
        let gravatar = try await StandIn { request in
            switch request.path {
            // A web page, whatever it's made of.
            case Self.path("page@example.com"): .init(headers: ["Content-Type": "text/html"], body: png)
            // Called a picture, but it can't be drawn.
            case Self.path("notapicture@example.com"): .init(headers: ["Content-Type": "image/png"], body: Data("<html>Sign in</html>".utf8))
            // A picture with over a megabyte after it.
            case Self.path("large@example.com"): .init(headers: ["Content-Type": "image/png"], body: png + Data(count: 1_200_000))
            // Sent on to another server: not followed.
            case Self.path("elsewhere@example.com"): .init(status: 302, headers: ["Location": elsewhere.address + "/avatar/x"])
            // Sent on within Gravatar itself: followed.
            case Self.path("moved@example.com"): .init(status: 302, headers: ["Location": own.value + "/photos/moved"])
            case "/photos/moved": .init(headers: ["Content-Type": "image/png"], body: png)
            default: .init(status: 500)
            }
        }
        own.value = gravatar.address
        let cache = home.cache(asking: gravatar)

        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints) == ["Richard Roe": home.avatars.appendingPathComponent(Gravatar.hash("moved@example.com"))])
        #expect(home.kept() == [Gravatar.hash("moved@example.com"), "checked.json"].sorted())
        #expect(elsewhere.requests.isEmpty && gravatar.requests.count == 6)
        // Not a miss to remember for a month, and not asked again in a loop: once more a day later.
        #expect(cache.entries().values.filter { $0.photo == nil && $0.retryAt != nil }.count == 4)
        home.wait(86_400 - 60)
        await cache.refresh(Self.photosOn, voiceprints: home.voiceprints)
        #expect(gravatar.requests.count == 6)
        home.wait(120)
        await cache.refresh(Self.photosOn, voiceprints: home.voiceprints)
        #expect(gravatar.requests.count == 10 && elsewhere.requests.isEmpty && home.kept().count == 2)
    }

    /// Offline, or no answer: nothing changes, and it's tried again an hour later.
    @Test func aFailureIsTriedAgainLater() async throws {
        let home = try Home(["Jane Doe": Self.jane])
        defer { home.remove() }
        let png = try Self.png()
        let gravatar = try await StandIn { _ in .init(headers: ["Content-Type": "image/png"], body: png) }
        // Nothing listens at port 1.
        let offline = home.cache(at: "http://127.0.0.1:1")
        #expect(await offline.refresh(Self.photosOn, voiceprints: home.voiceprints).isEmpty)
        #expect(offline.entries()[Self.janeHash]?.photo == nil && home.kept() == ["checked.json"])

        let online = home.cache(asking: gravatar)
        home.wait(3_540)
        #expect(await online.refresh(Self.photosOn, voiceprints: home.voiceprints).isEmpty && gravatar.requests.isEmpty)
        home.wait(120)
        #expect(await online.refresh(Self.photosOn, voiceprints: home.voiceprints).keys.sorted() == ["Jane Doe"])
        // A photo that's kept stays while Gravatar can't be reached, 30 days on.
        home.wait(31 * 86_400)
        #expect(await offline.refresh(Self.photosOn, voiceprints: home.voiceprints).keys.sorted() == ["Jane Doe"])
        #expect(gravatar.requests.count == 1 && home.kept() == [Self.janeHash, "checked.json"])
        // Anywhere but https (or this Mac, for these tests) isn't asked at all.
        #expect(await GravatarSession(base: URL(string: "http://gravatar.com")!).photo(hash: Self.janeHash) == .refused)
    }

    /// With the switch off nothing is asked, and turning it off deletes what was fetched.
    @Test func nothingIsAskedWhileTheSwitchIsOff() async throws {
        let home = try Home(["Jane Doe": Self.jane])
        defer { home.remove() }
        let png = try Self.png()
        let gravatar = try await StandIn { _ in .init(headers: ["Content-Type": "image/png"], body: png) }
        let cache = home.cache(asking: gravatar)

        #expect(await cache.refresh(Self.photosOff, voiceprints: home.voiceprints).isEmpty)
        #expect(gravatar.requests.isEmpty && !FileManager.default.fileExists(atPath: home.avatars.path))

        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).count == 1)
        #expect(gravatar.requests.count == 1 && home.kept() == [Self.janeHash, "checked.json"])
        #expect(await cache.refresh(Self.photosOff, voiceprints: home.voiceprints).isEmpty)
        #expect(gravatar.requests.count == 1 && !FileManager.default.fileExists(atPath: home.avatars.path))
        // Nobody with an address: nothing is asked and no folder is made.
        try removeVoiceEmail("Jane Doe", file: home.voiceprints)
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).isEmpty)
        #expect(gravatar.requests.count == 1 && !FileManager.default.fileExists(atPath: home.avatars.path))
    }

    /// A photo belongs to an address somebody has: Remove Email, a newer address and Forget each take
    /// it away, and renaming someone takes it with them.
    @Test func thePhotoGoesWithTheAddress() async throws {
        let home = try Home(["Jane Doe": Self.jane, "John Smith": "john.smith@example.com", "Richard Roe": "richard.roe@example.com"])
        defer { home.remove() }
        let png = try Self.png()
        let gravatar = try await StandIn { _ in .init(headers: ["Content-Type": "image/png"], body: png) }
        let cache = home.cache(asking: gravatar)
        let hash = Gravatar.hash
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).count == 3)
        #expect(home.kept() == [Self.janeHash, hash("john.smith@example.com"), hash("richard.roe@example.com"), "checked.json"].sorted())

        try removeVoiceEmail("Jane Doe", file: home.voiceprints)
        try addVoiceEmails(["John Smith": "john@example.org"], file: home.voiceprints)
        try forgetVoice("Richard Roe", file: home.voiceprints)
        let after = await cache.refresh(Self.photosOn, voiceprints: home.voiceprints)
        #expect(after == ["John Smith": home.avatars.appendingPathComponent(hash("john@example.org"))])
        #expect(home.kept() == [hash("john@example.org"), "checked.json"].sorted() && Array(cache.entries().keys) == [hash("john@example.org")])
        // Only the new address was asked about.
        #expect(gravatar.requests.count == 4 && gravatar.requests.last?.path == Self.path("john@example.org"))

        try renameVoice("John Smith", to: "Joe Bloggs", file: home.voiceprints)
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).keys.sorted() == ["Joe Bloggs"])
        #expect(gravatar.requests.count == 4)
    }

    // MARK: Profiles

    /// A profile as Gravatar's API sends one without a key (the Profile schema in its OpenAPI
    /// description, api.gravatar.com/v3/openapi), made up for Jane Doe.
    private static func profileJSON(name: String = "Jane Doe") -> Data {
        let json: [String: Any] = [
            "hash": janeHash, "display_name": name, "profile_url": "https://gravatar.com/example",
            "avatar_url": "https://0.gravatar.com/avatar/\(janeHash)", "avatar_alt_text": "",
            "location": "Leeds,\u{202E} UK ", "job_title": "Engineer", "company": "Example Ltd",
            "description": "Builds bridges.\n\n\n[Click here](https://example.net) # not a heading\n<b>bold</b>",
            "verified_accounts": [
                ["service_type": "mastodon", "service_label": "Mastodon", "service_icon": "https://gravatar.com/icons/mastodon.svg",
                 "url": "https://example.com/@janedoe", "is_hidden": false],
                ["service_type": "tumblr", "service_label": "Tumblr", "service_icon": "https://gravatar.com/icons/tumblr.svg",
                 "url": "https://janedoe.example.com/", "is_hidden": true],
                ["service_type": "other", "service_label": "Mail", "service_icon": "https://gravatar.com/icons/mail.svg",
                 "url": "mailto:jane.doe@example.com", "is_hidden": false],
            ],
            "pronunciation": "", "pronouns": "she/her",
        ]
        return try! JSONSerialization.data(withJSONObject: json)
    }

    private static let janeProfile = GravatarProfile(
        displayName: "Jane Doe", jobTitle: "Engineer", company: "Example Ltd", location: "Leeds, UK",
        bio: "Builds bridges.\n[Click here](https://example.net) # not a heading\n<b>bold</b>",
        accounts: [.init(service: "Mastodon", url: URL(string: "https://example.com/@janedoe")!)])

    /// What's kept of a profile is its own words, plain: nothing that can't be seen, no blank lines,
    /// and only the verified accounts the profile shows that are web pages.
    @Test func whatIsKeptOfAProfile() throws {
        #expect(Gravatar.profileURL(hash: Self.janeHash, at: Gravatar.apiAddress).absoluteString == "https://api.gravatar.com/v3/profiles/\(Self.janeHash)")
        #expect(Gravatar.profile(from: Self.profileJSON()) == Self.janeProfile)
        #expect(Gravatar.profile(from: Data("<html>Sign in</html>".utf8)) == nil && Gravatar.profile(from: Data("[1]".utf8)) == nil)
        // Long text is cut short; a profile with nothing on it is nothing.
        let long = try JSONSerialization.data(withJSONObject: ["display_name": String(repeating: "a", count: 300), "description": String(repeating: "b ", count: 900)])
        let cut = try #require(Gravatar.profile(from: long))
        #expect(cut.displayName?.count == 100 && cut.displayName?.hasSuffix("…") == true && (cut.bio?.count ?? 0) <= 1_000)
        #expect(try #require(Gravatar.profile(from: Data(#"{"display_name":" ","location":"","verified_accounts":[]}"#.utf8))).isEmpty)
    }

    /// A person's page draws the profile as Markdown: the person's own words come out as written,
    /// with no link, heading or HTML of their own, and each verified account is a link whose text is
    /// where it goes, so a click on it opens straight away.
    @Test func aProfileAsAPageShowsIt() throws {
        let markdown = Self.janeProfile.markdown
        let shown = try AttributedString(markdown: markdown, options: .init(interpretedSyntax: .full))
        let text = String(shown.characters)
        #expect(text.contains("Jane Doe") && text.contains("Engineer, Example Ltd") && text.contains("Leeds, UK"))
        #expect(text.contains("[Click here](https://example.net) # not a heading") && text.contains("<b>bold</b>"))
        #expect(text.contains("From their public Gravatar profile."))
        let links = shown.runs.compactMap { run in run.link.map { (String(shown[run.range].characters), $0) } }
        #expect(links.count == 1 && links.first?.0 == "example.com/@janedoe" && links.first?.1 == URL(string: "https://example.com/@janedoe"))
        #expect(linkClick(text: "example.com/@janedoe", url: URL(string: "https://example.com/@janedoe")!) == .open)
        // Nothing is a heading or a list: every block is a paragraph.
        #expect(shown.runs.allSatisfy { $0.presentationIntent?.components.allSatisfy { if case .paragraph = $0.kind { true } else { false } } ?? true })
    }

    /// A profile is kept on this Mac, in a file only you can read, and asked about again after a
    /// week; "no profile" is remembered for 30 days. The request carries the hash and nothing else.
    @Test func keepsAProfileForAWeek() async throws {
        let home = try Home(["Jane Doe": Self.jane, "John Smith": "john.smith@example.com"])
        defer { home.remove() }
        let photos = try await StandIn { _ in .init(status: 404) }
        let profiles = try await StandIn { request in
            request.path == "/v3/profiles/\(Self.janeHash)" ? .init(headers: ["Content-Type": "application/json", "Set-Cookie": "visitor=1"], body: Self.profileJSON())
                : .init(status: 404, headers: ["Content-Type": "application/json"], body: Data(#"{"error":"Profile not found"}"#.utf8))
        }
        let cache = home.cache(asking: photos, profiles: profiles)
        let addresses = [Self.jane, "john.smith@example.com"]

        let found = await cache.refresh(Self.photosOn, addresses: addresses)
        #expect(found.profiles == [Self.jane: Self.janeProfile] && found.photos.isEmpty)
        let file = home.avatars.appendingPathComponent(Self.janeHash + ".json")
        #expect(try Self.mode(file) == 0o600 && home.kept() == ["\(Self.janeHash).json", "checked.json"])
        #expect(cache.entries()[Gravatar.hash("john.smith@example.com")]?.profile == false)
        #expect(profiles.requests.map(\.path).sorted() == ["/v3/profiles/\(Self.janeHash)", "/v3/profiles/\(Gravatar.hash("john.smith@example.com"))"].sorted())
        #expect(profiles.requests.allSatisfy {
            $0.headers["user-agent"] == "Oatcake" && $0.headers["accept"] == "application/json" && $0.headers["cookie"] == nil
                && $0.headers["authorization"] == nil && $0.body.isEmpty
        })

        // For a week nothing is asked; then the profile is, and the miss isn't until its 30 days are up.
        home.wait(7 * 86_400 - 60)
        #expect(await cache.refresh(Self.photosOn, addresses: addresses).profiles.count == 1)
        #expect(profiles.requests.count == 2)
        home.wait(120)
        await cache.refresh(Self.photosOn, addresses: addresses)
        #expect(profiles.requests.count == 3 && profiles.requests.last?.path == "/v3/profiles/\(Self.janeHash)")
        #expect(profiles.requests.allSatisfy { $0.headers["cookie"] == nil })
        home.wait(23 * 86_400)
        await cache.refresh(Self.photosOn, addresses: addresses)
        #expect(profiles.requests.count == 5 && photos.requests.count == 4)
        // Off, the profiles go with the photos.
        #expect(await cache.refresh(Self.photosOff, addresses: addresses) == GravatarFound() && !FileManager.default.fileExists(atPath: home.avatars.path))
    }

    /// Gravatar answers only so many profile requests an hour without a key. Told it has had too
    /// many, Oatcake asks for no more profiles in that pass (photos go on), and tries again an hour later.
    @Test func stopsWhenGravatarIsBusy() async throws {
        let home = try Home([:])
        defer { home.remove() }
        let photos = try await StandIn { _ in .init(status: 404) }
        let busy = Locked(true)
        let profiles = try await StandIn { _ in
            busy.value ? .init(status: 429, headers: ["Content-Type": "application/json"], body: Data(#"{"error":"Rate limit exceeded","code":"rate_limit_exceeded"}"#.utf8))
                : .init(status: 404)
        }
        let cache = home.cache(asking: photos, profiles: profiles)
        let addresses = ["jane.doe@example.com", "john.doe@example.com", "jane.smith@example.com", "john.smith@example.com", "joe.bloggs@example.com", "richard.roe@example.com"]

        await cache.refresh(Self.photosOn, addresses: addresses)
        #expect(photos.requests.count == 6)
        #expect((1...AvatarCache.atOnce).contains(profiles.requests.count))
        #expect(cache.entries().values.allSatisfy { $0.profile == nil })

        home.wait(3_540)
        await cache.refresh(Self.photosOn, addresses: addresses)
        let asked = profiles.requests.count
        // Those that weren't asked are still due, but nothing is asked until the hour is up.
        #expect(asked <= AvatarCache.atOnce * 2 && photos.requests.count == 6)
        busy.value = false
        home.wait(3_660)
        await cache.refresh(Self.photosOn, addresses: addresses)
        #expect(Set(profiles.requests.dropFirst(asked).map(\.path)).count == 6 && cache.entries().values.allSatisfy { $0.profile == false })
    }

    /// Someone who's no longer on an invite has their photo and profile deleted at once, but a miss is
    /// remembered for its 30 days, so they aren't asked about again if they come back sooner.
    @Test func aMissOutlastsTheInvite() async throws {
        let home = try Home(["Jane Doe": Self.jane, "John Smith": "john.smith@example.com"])
        defer { home.remove() }
        let png = try Self.png()
        let photos = try await StandIn { request in
            request.path == Self.path("john.smith@example.com") ? .init(headers: ["Content-Type": "image/png"], body: png) : .init(status: 404)
        }
        let profiles = try await StandIn { _ in .init(status: 404) }
        let cache = home.cache(asking: photos, profiles: profiles)
        let john = Gravatar.hash("john.smith@example.com")
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).keys.sorted() == ["John Smith"])
        #expect(photos.requests.count == 2 && profiles.requests.count == 2)

        try removeVoiceEmail("Jane Doe", file: home.voiceprints)
        try removeVoiceEmail("John Smith", file: home.voiceprints)
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).isEmpty)
        let entries = cache.entries()
        #expect(home.kept() == ["checked.json"] && entries.count == 2)
        #expect(entries[Self.janeHash]?.photo == false && entries[Self.janeHash]?.profile == false)
        #expect(entries[john]?.photo == nil && entries[john]?.profile == false)

        // Back a week later: Jane isn't asked about again, and John only for his photo, which went.
        home.wait(7 * 86_400)
        try setVoiceEmail("Jane Doe", to: Self.jane, file: home.voiceprints)
        try setVoiceEmail("John Smith", to: "john.smith@example.com", file: home.voiceprints)
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).keys.sorted() == ["John Smith"])
        #expect(photos.requests.count == 3 && profiles.requests.count == 2 && photos.requests.last?.path == Self.path("john.smith@example.com"))

        // Gone again for 30 days: the miss goes too.
        try removeVoiceEmail("Jane Doe", file: home.voiceprints)
        home.wait(30 * 86_400)
        await cache.refresh(Self.photosOn, voiceprints: home.voiceprints)
        #expect(cache.entries()[Self.janeHash] == nil)
    }

    // MARK: Who's asked about

    /// An invite that only has someone's address calls them by their Gravatar name, if there is one.
    @Test func namesFromGravatar() {
        let named = CalendarEvent.Attendee(name: "Jane Doe", email: "jdoe@example.com")
        let bare = CalendarEvent.Attendee(name: nil, email: "JDoe@example.com")
        let other = CalendarEvent.Attendee(name: nil, email: "john.smith@example.com")
        let names = ["jdoe@example.com": "Jane Q. Doe", "john.smith@example.com": " "]
        #expect(attendeeName(named, names: names) == "Jane Doe")
        #expect(attendeeName(bare, names: names) == "Jane Q. Doe" && attendeeName(bare) == "JDoe")
        #expect(attendeeName(other, names: names) == "John Smith")
    }

    /// Everyone with an address is asked about: people recognised by voice, then the people on the
    /// calls of the last day, today and tomorrow, you among them; never rooms or anyone who declined,
    /// and only the saved address of someone recognised by voice.
    @Test func whoIsAskedAbout() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = parseISO("2026-12-02T10:00:00.000Z")!
        func event(_ id: String, _ start: String, hours: Double = 1, allDay: Bool = false, _ attendees: [CalendarEvent.Attendee]) -> CalendarEvent {
            let begins = parseISO(start)!
            return CalendarEvent(id: id, title: id, start: isoString(begins), end: isoString(begins.addingTimeInterval(hours * 3_600)), allDay: allDay, attendees: attendees)
        }
        let person = { (name: String?, email: String) in CalendarEvent.Attendee(name: name, email: email) }
        let voices = [KnownVoice(name: "Jane Doe", calls: 2, email: "jane.doe@example.com"), KnownVoice(name: "Joe Bloggs", calls: 1, email: nil),
                      KnownVoice(name: "Richard Roe", calls: 1, email: "Richard.Roe@Example.com ")]
        let events = [
            event("tomorrow", "2026-12-03T15:00:00.000Z", [person("Jane Smith", "jane.smith@example.com"), person(nil, "jsmith@example.com")]),
            event("yesterday", "2026-12-01T13:00:00.000Z", [person("John Doe", "john.doe@example.com"), person("Jane Doe", "jane@example.org")]),
            event("today", "2026-12-02T11:00:00.000Z", [
                person("John Smith", "john.smith@example.com"),
                CalendarEvent.Attendee(name: "Declined Person", email: "declined@example.com", declined: true),
                CalendarEvent.Attendee(name: "Room 1", email: "room1@resource.example.com", resource: true),
                person("Nobody", "not an address"),
            ]),
            event("last week", "2026-11-25T10:00:00.000Z", [person("Old Contact", "old@example.com")]),
            event("too long ago", "2026-12-01T08:00:00.000Z", [person("Too Early", "early@example.com")]),
            event("day after tomorrow", "2026-12-04T09:00:00.000Z", [person("Too Late", "late@example.com")]),
            event("holiday", "2026-12-02T00:00:00.000Z", hours: 24, allDay: true, [person("All Day", "allday@example.com")]),
        ]
        let people = gravatarPeople(voices: voices, events: events, now: now, names: ["jsmith@example.com": "Jane Q. Smith"], calendar: calendar)
        #expect(people.map(\.name) == ["Jane Doe", "Richard Roe", "John Doe", "John Smith", "Jane Smith", "Jane Q. Smith"])
        #expect(people.map(\.email) == ["jane.doe@example.com", "richard.roe@example.com", "john.doe@example.com", "john.smith@example.com",
                                        "jane.smith@example.com", "jsmith@example.com"])
    }

    /// What a voice confirmed on a call is saved with: the invite's address for that name, unless the
    /// invite lists the name under two.
    @Test func aVoiceIsGivenNoAddressWhenItsNameHasTwo() {
        let person = { (name: String?, email: String) in CalendarEvent.Attendee(name: name, email: email) }
        let all = [person("Jane Doe", "jane.doe@example.com"), person("John Smith", "john.smith@example.com"), person("jane doe", "someone.else@example.org"),
                   person("Joe Bloggs", "joe@example.com"), person("Joe Bloggs", " JOE@example.com"), person("Richard Roe", ""),
                   CalendarEvent.Attendee(name: "John Smith", email: "declined@example.com", declined: true)]
        // As the app lists them: the first of each name.
        let listed = [all[0], all[1], all[3], all[5]]
        #expect(attendeeEmails(listed, among: all) == ["John Smith": "john.smith@example.com", "Joe Bloggs": "joe@example.com"])
        // Two spellings of one name, as photos have it (personKey), are that name with two addresses;
        // under one address, they're one person with it.
        let spelt = [person("José Smith", "jose@example.com"), person("Jose Smith", "jose.smith@example.org"), person("Jane Doé", "jd@example.com"),
                     person("Jane Doe (Acme)", "JD@example.com")]
        #expect(attendeeEmails(spelt, among: spelt) == ["Jane Doé": "jd@example.com", "Jane Doe (Acme)": "JD@example.com"])
        // Named by their Gravatar profile, as someone else on the invite is.
        let bare = [person("Jane Smith", "jane.smith@example.com"), person(nil, "js@example.org")]
        #expect(attendeeEmails([bare[0]], among: bare, names: ["js@example.org": "Jane Smith"]).isEmpty)
        #expect(attendeeEmails(bare, among: bare) == ["Jane Smith": "jane.smith@example.com", "Js": "js@example.org"])
    }

    /// Someone recognised by voice who has an address keeps it when a call's invite only has another
    /// address, one Gravatar names after them: whoever has an address chooses the name on its
    /// profile. Someone with no address yet is given the one Gravatar names after them, and the
    /// invite's own name for someone still brings its address in place of the one they had.
    @Test func aVoicesAddressIsNotReplacedOnGravatarsWord() throws {
        let home = try Home(["Jane Smith": "jane@work.example", "Joe Bloggs": nil])
        defer { home.remove() }
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = home.dir.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let names = ["jane.personal@example.org": "Jane Smith", "jb@example.org": "Joe Bloggs"]
        let person = { (name: String?, email: String) in CalendarEvent.Attendee(name: name, email: email) }
        let speaker = { (id: String) in SpeakerInfo(id: id, seconds: 300, embedding: [1, 0], suggestion: nil, quotes: []) }
        /// A call recorded from an invite with these people, saved with its two voices confirmed as
        /// Jane Smith and Joe Bloggs: the address each then has.
        func saved(_ day: String, _ invited: [CalendarEvent.Attendee]) throws -> [String: String?] {
            let dir = home.dir.appendingPathComponent(day)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let analysis = Analysis(title: "Planning", startedAt: "\(day)T14:00:00.000Z", endedAt: "\(day)T14:25:00.000Z",
                                    lines: [Line(speaker: "A", start: 1, end: 2, text: "Shall we start?"), Line(speaker: "B", start: 10, end: 12, text: "Yes.")],
                                    speakers: [speaker("A"), speaker("B")], echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            // As the app starts a recording from a calendar event.
            let recording = Recording(id: "\(day)T14-00-00-000Z", dir: dir, title: "Planning", folder: "", attendees: invited.map { attendeeName($0, names: names) },
                                      attendeeEmails: attendeeEmails(invited, among: invited, names: names, voices: knownVoices(home.voiceprints)),
                                      startedAt: Date(), state: .processed)
            try saveMeeting(config, recording, decisions: ["A": .name("Jane Smith"), "B": .name("Joe Bloggs")], folder: "", data: home.dir)
            return Dictionary(uniqueKeysWithValues: knownVoices(home.voiceprints).map { ($0.name, $0.email) })
        }
        #expect(try saved("2026-12-02", [person(nil, "jane.personal@example.org"), person(nil, "jb@example.org")])
            == ["Jane Smith": "jane@work.example", "Joe Bloggs": "jb@example.org"])
        #expect(try saved("2026-12-03", [person("Jane Smith", "jane.smith@example.com")])
            == ["Jane Smith": "jane.smith@example.com", "Joe Bloggs": "jb@example.org"])
    }

    @Test func aNameTwoAddressesAreListedUnderIsShownNoPhoto() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = parseISO("2026-12-02T10:00:00.000Z")!
        func event(_ id: String, _ start: String, _ attendees: [CalendarEvent.Attendee]) -> CalendarEvent {
            let begins = parseISO(start)!
            return CalendarEvent(id: id, title: id, start: isoString(begins), end: isoString(begins.addingTimeInterval(3_600)), allDay: false, attendees: attendees)
        }
        let person = { (name: String?, email: String) in CalendarEvent.Attendee(name: name, email: email) }
        let voices = [KnownVoice(name: "Jane Doe", calls: 2, email: "jane.doe@example.com"), KnownVoice(name: "Joe Bloggs", calls: 1, email: nil)]
        let events = [
            // Two addresses under one name, on two invites: whose it is can't be told.
            event("today", "2026-12-02T11:00:00.000Z", [person("John Smith", "john.smith@example.com"), person("Jane Doe", "someone.else@example.org"),
                                                        person("Joe Bloggs", "joe@example.com")]),
            event("tomorrow", "2026-12-03T15:00:00.000Z", [person(" john smith ", "J.Smith@Example.org"), person("Joe Bloggs", "JOE@example.com"),
                                                           // Named by their Gravatar profile, as someone else on the invite is.
                                                           person("Richard Roe", "richard.roe@example.com"), person(nil, "rr@example.org")]),
        ]
        let people = gravatarPeople(voices: voices, events: events, now: now, names: ["rr@example.org": "Richard Roe"], calendar: calendar)
        // Each is still asked about: what's kept for them, the profile's name among it, isn't cleared and fetched again.
        #expect(people.map(\.email) == ["jane.doe@example.com", "john.smith@example.com", "joe@example.com", "j.smith@example.org",
                                        "richard.roe@example.com", "rr@example.org"])
        // The address saved with a voice is that person's, whatever an invite lists under their name. One
        // address under a name, however often and however it's written, is theirs.
        #expect(photoAddresses(people) == ["jane doe": "jane.doe@example.com", "joe bloggs": "joe@example.com"])
    }

    /// An invite that only has someone's address, when the name on their Gravatar profile is that of
    /// someone recognised by voice: the address is asked about once, like anyone's, and what's kept for
    /// it isn't cleared and fetched again, through a day of hourly passes, with or without the
    /// calendar being read again between them. They're listed under the one name throughout, and the
    /// voice is still shown the photo of its own address.
    @Test(arguments: [false, true])
    func anInviteeGravatarNamesAfterAVoiceIsAskedAboutOnce(calendarChanges: Bool) async throws {
        let home = try Home([:])
        defer { home.remove() }
        let voice = "jane@work.example", invitee = "jane.personal@example.org", other = "jd@example.org"
        let png = try Self.png()
        let photos = try await StandIn { request in
            request.path == Self.path(other) ? .init(status: 404) : .init(headers: ["Content-Type": "image/png"], body: png)
        }
        let profiles = try await StandIn { request in
            let name = request.path == "/v3/profiles/\(Gravatar.hash(other))" ? "John Doe" : "Jane Smith"
            return .init(headers: ["Content-Type": "application/json"], body: Self.profileJSON(name: name))
        }
        let cache = home.cache(asking: photos, profiles: profiles)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let voices = [KnownVoice(name: "Jane Smith", calls: 3, email: voice)]
        // A call each day, so the invite is within reach all the way through.
        let events = (0...2).map { day in
            let begins = home.clock.value.addingTimeInterval(Double(day) * 86_400 + 3_600)
            return CalendarEvent(id: "call-\(day)", title: "Call", start: isoString(begins), end: isoString(begins.addingTimeInterval(3_600)), allDay: false,
                                 attendees: [.init(name: nil, email: invitee), .init(name: nil, email: other)])
        }
        // As the app runs it: a pass asks about everyone listed, and the names on the profiles kept
        // go into the next listing.
        var names: [String: String] = [:]
        var asked: [String] = []
        func people() -> [GravatarPerson] { gravatarPeople(voices: voices, events: events, now: home.clock.value, names: names, calendar: calendar) }
        func pass() async {
            asked = people().map(\.email)
            names = await cache.refresh(Self.photosOn, addresses: asked).profiles.compactMapValues(\.displayName)
        }

        await pass()
        var listed = Set<[String]>()
        var shown = Set<[String: String]>()
        for _ in 1...24 {
            if calendarChanges {
                // The calendar is read again between the hourly passes: there's a pass at once if who's asked about has changed.
                home.wait(1_800)
                if people().map(\.email) != asked { await pass() }
                home.wait(1_800)
            } else {
                home.wait(3_600)
            }
            await pass()
            listed.insert(people().map(\.name))
            shown.insert(photoAddresses(people()))
        }
        #expect(profiles.requests.map(\.path).sorted() == [voice, invitee, other].map { "/v3/profiles/\(Gravatar.hash($0))" }.sorted())
        #expect(photos.requests.map(\.path).sorted() == [voice, invitee, other].map(Self.path).sorted())
        #expect(listed == [["Jane Smith", "Jane Smith", "John Doe"]])
        #expect(shown == [[personKey("Jane Smith"): voice, personKey("John Doe"): other]])
        #expect(cache.found(asked).photos.keys.sorted() == [invitee, voice])
    }

    /// A name's photo is the person's, as people are told apart (personKey): "José Smith" and "Jose
    /// Smith" are one person with one photo, and so is a name with a note in brackets after it. The
    /// address saved with a voice is theirs, whatever an invite lists under another spelling of it.
    @Test func aPhotoIsTheirsWhateverTheAccents() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = parseISO("2026-12-02T10:00:00.000Z")!
        let person = { (name: String?, email: String) in CalendarEvent.Attendee(name: name, email: email) }
        let voices = [KnownVoice(name: "José Smith", calls: 2, email: "jose@example.com")]
        let events = [CalendarEvent(id: "today", title: "Pitch", start: "2026-12-02T11:00:00.000Z", end: "2026-12-02T12:00:00.000Z", allDay: false,
                                    attendees: [person("Jose Smith", "j.smith@example.org"), person("Renée Roe", "renee@example.com"),
                                                person("RENEE ROE (Acme)", "Renee@example.com")])]
        let people = gravatarPeople(voices: voices, events: events, now: now, calendar: calendar)
        #expect(people.map(\.email) == ["jose@example.com", "renee@example.com"])
        let shown = photoAddresses(people)
        #expect(shown == [personKey("Jose Smith"): "jose@example.com", personKey("Renee Roe"): "renee@example.com"])
        #expect(shown[personKey("JOSÉ SMITH (Acme)")] == "jose@example.com")
    }
}

/// A pass for the people in voiceprints.json, as the app would give them, with what's found by name.
extension AvatarCache {
    private func voices(_ voiceprints: URL) -> [GravatarPerson] { gravatarPeople(voices: knownVoices(voiceprints), events: [], now: now()) }

    func refresh(_ config: Config, voiceprints: URL) async -> [String: URL] {
        let people = voices(voiceprints)
        return byName(await refresh(config, addresses: people.map(\.email)).photos, people)
    }

    func photos(voiceprints: URL) -> [String: URL] {
        let people = voices(voiceprints)
        return byName(found(people.map(\.email)).photos, people)
    }
}

private func byName<T>(_ found: [String: T], _ people: [GravatarPerson]) -> [String: T] {
    Dictionary(people.compactMap { person in found[person.email].map { (person.name, $0) } }, uniquingKeysWith: { first, _ in first })
}
