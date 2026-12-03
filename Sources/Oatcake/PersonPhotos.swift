// The photos avatars show, and the profiles a person's page shows, for the people with an email
// address, while Settings › People › Show photos and profiles from Gravatar is on. The asking and
// the keeping are the core's (Gravatar.swift): this runs its passes in the background and holds what
// they found for Avatar and PersonView to draw.

import AppKit
import OatcakeCore
import SwiftUI

@MainActor @Observable
final class PersonPhotos {
    /// By address, in lower case.
    private var images: [String: NSImage] = [:]
    private var profiles: [String: GravatarProfile] = [:]
    /// The name on each profile that has one, by address: what an invite that only had the address
    /// calls them (attendeeName).
    private(set) var names: [String: String] = [:]
    /// Each person's address, by their name trimmed and in lower case: Avatar is only ever given a name.
    private var addresses: [String: String] = [:]
    /// The same photos as their files' bytes, to tell when a pass has changed nothing.
    @ObservationIgnored private var shown: [String: Data] = [:]
    @ObservationIgnored var config: @MainActor () -> Config = { Config.defaults() }
    /// The calendar's events, for the people invited to them (gravatarPeople).
    @ObservationIgnored var events: @MainActor () -> [CalendarEvent] = { [] }
    /// The people Oatcake recognises, as the last pass read them.
    @ObservationIgnored private var voices: [KnownVoice] = []
    /// The addresses the last pass was given.
    @ObservationIgnored private var asked: [String]?
    @ObservationIgnored private var pass: Task<Void, Never>?
    @ObservationIgnored private var lastPass = Date.distantPast

    /// The photo for someone of this name, if one is kept for them. Nobody has one while the switch is off.
    func image(for name: String) -> NSImage? {
        images.isEmpty ? nil : addresses[name.trimmed.lowercased()].flatMap { images[$0] }
    }

    /// Their public Gravatar profile, if one is kept for them. Nobody has one while the switch is off.
    func profile(for name: String) -> GravatarProfile? {
        profiles.isEmpty ? nil : addresses[name.trimmed.lowercased()].flatMap { profiles[$0] }
    }

    /// Everyone to look up, each under the name Oatcake shows them by.
    private func people(at now: Date = Date()) -> [GravatarPerson] {
        gravatarPeople(voices: voices, events: events(), now: now, names: names)
    }

    /**
     * Looks again at who has an email address and what's kept for them, and asks Gravatar about
     * anyone who's due (none of it on the main thread). Run at launch, when the switch changes, and
     * whenever the people Oatcake recognises do. One pass at a time: a pass still asking is stopped
     * and this one follows it, so nothing more is asked for once the switch is off, and a photo
     * fetched for an address that has just been removed is cleared away by the pass behind it.
     */
    func refresh() {
        let config = config()
        let earlier = pass
        earlier?.cancel()
        lastPass = Date()
        pass = Task {
            await earlier?.value
            let voices = await Self.readVoices()
            self.voices = voices
            let addresses = people().map(\.email)
            let found = await AvatarCache().refresh(config, addresses: addresses)
            let loaded = await Self.read(found.photos)
            guard !Task.isCancelled else { return }
            asked = addresses
            if loaded != shown {
                shown = loaded
                images = loaded.compactMapValues { NSImage(data: $0) }
            }
            if found.profiles != profiles {
                profiles = found.profiles
                names = found.profiles.compactMapValues(\.displayName)
            }
            // Gravatar's names may have just named someone an invite only had the address of.
            place()
        }
    }

    /// Who's who for Avatar: each person's name, as it's shown now, to their address.
    private func place() {
        let placed = Dictionary(people().map { ($0.name.trimmed.lowercased(), $0.email) }, uniquingKeysWith: { first, _ in first })
        if placed != addresses { addresses = placed }
    }

    /// The calendar has changed: someone new on an invite is looked up, and someone no longer on
    /// one has what was kept for them cleared away.
    func calendarChanged() {
        guard config().gravatarPhotos else { return }
        place()
        if asked != people().map(\.email) { refresh() }
    }

    /// Called every half minute by the app's timer. An hour after the last pass there's another, so
    /// a lookup that failed (the Mac was offline) is tried again, and a photo or profile is asked
    /// about again once it's due, without Oatcake being reopened. A pass with nothing due asks nothing.
    func refreshIfStale() {
        if config().gravatarPhotos, Date().timeIntervalSince(lastPass) >= 3_600 { refresh() }
    }

    @concurrent private nonisolated static func readVoices() async -> [KnownVoice] { knownVoices() }

    @concurrent private nonisolated static func read(_ files: [String: URL]) async -> [String: Data] {
        files.compactMapValues { try? Data(contentsOf: $0) }
    }
}
