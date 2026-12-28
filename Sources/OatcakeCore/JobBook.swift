// What the app keeps about work on a meeting by the meeting's path: summaries and drafts being
// written, why the last one failed and what Try again asks for. And Who's who's screens, which keep the
// folder a call is to be saved into. A meeting or folder renamed or moved meanwhile takes all of it
// along, or a spinner, an error or a draft would be left on a path that's gone.

import Foundation
import Observation

/// What you've set on a Who's who screen, kept by the app so looking at something else and coming
/// back loses nothing.
public struct ReviewDraft: Equatable, Sendable {
    public struct Voice: Equatable, Sendable {
        public var name: String
        /// The name was picked from the calendar invite.
        public var fromInvite = false
        public var mixed = false
        /// Not part of the call (people talking in the background, say): its lines aren't saved.
        public var leftOut = false
        /// Merged into another voice (`me` for your microphone).
        public var into: String?

        public init(name: String, fromInvite: Bool = false, mixed: Bool = false, leftOut: Bool = false, into: String? = nil) {
            self.name = name
            self.fromInvite = fromInvite
            self.mixed = mixed
            self.leftOut = leftOut
            self.into = into
        }
    }
    public var title: String
    /// Where the meeting will be saved, relative to the Meetings folder.
    public var folder: String
    public var voices: [String: Voice]
    /// Changed on the screen since it was opened or saved: quitting would lose it.
    public var edited = false

    public init(title: String, folder: String, voices: [String: Voice], edited: Bool = false) {
        self.title = title
        self.folder = folder
        self.voices = voices
        self.edited = edited
    }

    /// Those of `invited`, the people on the call's calendar invite, who haven't been given a voice yet.
    /// A voice that's been merged, marked as several people's or left out keeps the name it had, for
    /// if that's undone, but nothing is saved under it.
    public func unnamed(of invited: [String]) -> [String] {
        let used = Set(voices.values.filter { $0.into == nil && !$0.mixed && !$0.leftOut }.map { $0.name.trimmed.lowercased() })
        return invited.filter { !used.contains($0.lowercased()) }
    }
}

/**
 * Everything the app keeps by a meeting's path (relative to the Meetings folder), or that holds one,
 * so that `moved` can take all of it along. Kept here rather than in the app's Jobs, which has no
 * tests: JobBookTests finds each of these by reflection, fills it and moves it, so one added here and
 * left out of `moved` fails there. Something kept by path that's added to Jobs instead isn't checked.
 * Observed one property at a time, as each was when Jobs kept them, so a view that reads one isn't
 * drawn again when another changes.
 */
@MainActor @Observable
public final class JobBook {
    /// The summary of one part of a meeting carried on, to write: the part, by its recording, and with
    /// `only: .summary`, its summary alone, written again in its place (a voice in it was left out).
    public struct CarriedOnJob: Equatable, Sendable {
        public var part: String
        public var only: SummaryPart?

        public init(part: String, only: SummaryPart? = nil) {
            self.part = part
            self.only = only
        }
    }

    /// Meetings whose summary is being written now, and why the last attempt failed, by path.
    public var summarising = Set<String>()
    public var summaryErrors: [String: String] = [:]
    /// What Regenerate is writing again, by path; kept after a failure, so Try again knows what to retry.
    public var regenerating: [String: SummaryPart] = [:]
    /// The template a summary is being regenerated with, by path; kept after a failure, for Try again.
    public var regeneratingWith: [String: SummaryTemplateChoice] = [:]
    /// What Change Summary… was asked, by path, while the model makes the change; kept after a
    /// failure, so Try again asks the same.
    public var changing: [String: String] = [:]
    /// The part of a meeting carried on (Carry On Recording) whose summary is being written, by path;
    /// kept after a failure, so Try again writes that part's again and nothing else.
    public var carryingOn: [String: CarriedOnJob] = [:]
    /// Parts carried on whose summary waits for another of the same meeting's to be written, in order.
    public var carriedOnWaiting: [(path: String, job: CarriedOnJob)] = []
    /// Where each meeting being summarised lives now: it can be renamed or moved while the model writes.
    public var summaryJobs: [UUID: String] = [:]
    /// Where a meeting kept as being summarised while its transcript is replaced (Regenerate
    /// Transcript…) lives now, so it's let go by the path it has then.
    public var held: [UUID: String] = [:]
    /// Meetings whose to-dos couldn't be read from the model's reply, and why, by path.
    public var todoProblems: [String: String] = [:]
    /// Meetings whose draft for sharing is being written now, and why the last attempt failed, by path.
    public var drafting = Set<String>()
    public var draftErrors: [String: String] = [:]
    /// What was asked for a draft alone, by path: kept after a failure, so Try again asks the same.
    public var draftRequests: [String: String] = [:]
    /// Where each meeting whose draft is being written lives now: it can be renamed or moved meanwhile.
    public var draftJobs: [UUID: String] = [:]
    /// Who's who's screens, by recording. One that's been saved is kept until its screen is left, which
    /// still shows it.
    public var reviewDrafts: [String: ReviewDraft] = [:]

    public init() {}

    /// A folder or meeting has been renamed or moved: `remap` gives a path's new place.
    public func moved(_ remap: (String) -> String) {
        // A summary on its way follows the meeting to where it is now.
        summarising = Set(summarising.map(remap))
        summaryJobs = summaryJobs.mapValues(remap)
        held = held.mapValues(remap)
        summaryErrors = Dictionary(summaryErrors.map { (remap($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        regenerating = Dictionary(regenerating.map { (remap($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        regeneratingWith = Dictionary(regeneratingWith.map { (remap($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        changing = Dictionary(changing.map { (remap($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        carryingOn = Dictionary(carryingOn.map { (remap($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        carriedOnWaiting = carriedOnWaiting.map { (remap($0.path), $0.job) }
        todoProblems = Dictionary(todoProblems.map { (remap($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        drafting = Set(drafting.map(remap))
        draftJobs = draftJobs.mapValues(remap)
        draftErrors = Dictionary(draftErrors.map { (remap($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        draftRequests = Dictionary(draftRequests.map { (remap($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        // A recording waiting in Who's who is still saved into the folder it was set to, wherever that is now.
        reviewDrafts = reviewDrafts.mapValues { draft in
            var draft = draft
            draft.folder = remap(draft.folder)
            return draft
        }
    }

    /**
     * How many of a meeting's `parts` (its recordings, in order) a summary of the whole of it is of
     * (draftSummary's `parts`), or its to-dos alone (`only`): all but those at the end that wait to
     * have their own written after it, which would be written up twice. A part waiting before one that
     * isn't is taken in all the same, or the later one would be in no summary. So is one waiting only
     * for its summary to be written again, when it's to-dos that are asked for: it adds none itself.
     */
    public func partsToSummarise(of parts: [String], at path: String, only: SummaryPart?) -> Int {
        let waiting = Set(carriedOnWaiting.filter { $0.path == path && ($0.job.only == nil || only == .summary) }.map(\.job.part))
        return max(1, (parts.lastIndex { !waiting.contains($0) } ?? 0) + 1)
    }

    /// Where the meeting a summary or draft being written (`job`) lives now, as it may have been
    /// renamed or moved since the job began at `path`; `path` once the job is over.
    public func meetingNow(_ job: UUID, else path: String) -> String {
        summaryJobs[job] ?? draftJobs[job] ?? path
    }
}
