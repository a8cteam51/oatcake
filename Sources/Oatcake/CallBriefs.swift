import Foundation
import OatcakeCore
import SwiftUI

/// A call's brief as Record a call shows it: being written, written, or why it couldn't be.
struct CallBrief {
    let id = UUID()
    /// The folder chosen on Record a call when it was asked for, which coming back to that screen
    /// chooses again (folderForRecording).
    var folder: String
    /// The folder that screen had suggested, which may be another: see folderForRecording.
    var suggested: String
    var text: String?
    var error: String?
    var writing = true
    /// Waiting for the language model, which works for one job at a time (ModelServer).
    var waitingForModel = false
    /// The earlier meetings `text` was written from (their paths, newest first), for its label where
    /// they aren't looked for again: the call's screen.
    var sources: [String] = []
    /// The renames and moves since it was asked for, while it's still being written: it's written with
    /// where its meetings were then.
    fileprivate var moves: [(String) -> String] = []
}

/// The briefs written on Record a call, for as long as the app is open: one being written carries on
/// when you leave the screen, and it's there when you come back. Each is kept for its call the way
/// prep notes are (PrepNotes.key), but only here: a brief is never saved. The call's screen shows it
/// until the call is over (AppModel forgets it then), but it isn't put in the call's notes.
@MainActor @Observable
final class CallBriefs {
    private var briefs: [String: CallBrief] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    var isWriting: Bool { briefs.values.contains(where: \.writing) }

    subscript(event: String?) -> CallBrief? { briefs[PrepNotes.key(event)] }

    /// The brief a call's screen shows. A calendar call's is its event's, kept by it (PrepNotes.key),
    /// whichever folder it went in. One with no event has the brief Record a call wrote for the
    /// folder it's in.
    func forCall(_ rec: Recording) -> CallBrief? {
        guard let brief = self[rec.eventId] else { return nil }
        return rec.eventId != nil || brief.folder == rec.folder ? brief : nil
    }

    /// Writes a call's brief from its `earlier` meetings (their paths, newest first) and, for a call
    /// in a `category`, that category's other meetings, with the notes on its `invitees` (callBrief).
    /// A brief already there for the same folder stays until the new one is ready, and if it can't be written.
    func write(for event: String?, folder: String, suggested: String, earlier: [String], category: (name: String, meetings: [String])? = nil,
               invitees: [String] = [], config: Config, downloads: ModelDownloads, meetings: Meetings) {
        let key = PrepNotes.key(event)
        tasks[key]?.cancel()
        let kept = briefs[key].flatMap { $0.folder == folder ? $0 : nil }
        let brief = CallBrief(folder: folder, suggested: suggested, text: kept?.text, sources: kept?.sources ?? [])
        briefs[key] = brief
        let id = brief.id
        tasks[key] = Task {
            do {
                // The first brief may find the model still on its way.
                try await downloads.ensureModel()
                let asking = ModelJob(doing: "writing a brief") { wait in
                    Task { @MainActor in if self.briefs[key]?.id == id { self.briefs[key]?.waitingForModel = wait != .over } }
                }
                let text = try await ModelJob.$current.withValue(asking) {
                    try await callBrief(config, from: earlier, category: category, invitees: invitees, meetings: meetings)
                }
                // Which meetings it was written from, as callBrief chose them: read from their files, so
                // off the main thread.
                let moves = briefs[key]?.id == id ? briefs[key]?.moves ?? [] : []
                let now = { (paths: [String]) in paths.map { moves.reduce($0) { $1($0) } } }
                let from = now(earlier), inCategory = now(category?.meetings ?? [])
                let sources = await offTaskThreads { briefSources(meetings, earlier: from, inCategory: inCategory) }
                finish(key, id) {
                    $0.text = $0.moves.reduce(text) { movedLinks($0, $1) }
                    // Those since the sources were looked for.
                    let since = $0.moves.dropFirst(moves.count)
                    $0.sources = sources.map { since.reduce($0) { $1($0) } }
                }
            } catch {
                logFailure(.models, "Writing a call's brief", error)
                let message = error.localizedDescription
                finish(key, id) { $0.error = message }
            }
        }
    }

    /// A folder or meeting has been renamed or moved (`remap`): each brief is still its folder's, and
    /// says which meetings it was written from, and links to them, where they are now.
    func moved(_ remap: @escaping (String) -> String) {
        briefs = briefs.mapValues { brief in
            var brief = brief
            brief.folder = remap(brief.folder)
            brief.suggested = remap(brief.suggested)
            brief.sources = brief.sources.map(remap)
            brief.text = brief.text.map { movedLinks($0, remap) }
            if brief.writing { brief.moves.append(remap) }
            return brief
        }
    }

    /// Forgets a call's brief, and stops one that's being written.
    func forget(_ event: String?) {
        let key = PrepNotes.key(event)
        tasks.removeValue(forKey: key)?.cancel()
        briefs[key] = nil
    }

    /// Not for a brief that has been forgotten or asked for again since: that one's task was stopped,
    /// and what it ends with isn't the call's brief.
    private func finish(_ key: String, _ id: UUID, _ change: (inout CallBrief) -> Void) {
        guard var brief = briefs[key], brief.id == id else { return }
        change(&brief)
        brief.writing = false
        brief.moves = []
        briefs[key] = brief
        tasks[key] = nil
    }
}

// MARK: - A brief as Home and Record a call show it

/// "Brief · from Partner check-in, Thu 26 Nov": over a call's brief, the newest of the meetings it's
/// written from (`sources`, newest first).
struct BriefLabel: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    let sources: [String]

    var body: some View {
        let newest = sources.first.flatMap { model.library.tree?.find($0) }
        let from = newest.map { m in "from \(meetingTitle(m))\(meetingDate(m).map { ", \(shortDay($0))" } ?? "")" }
        Text(from.map { "Brief · \($0)" } ?? "Brief")
            .font(.scaled(.subheadline, textScale, weight: .semibold)).foregroundStyle(.secondary)
            .accessibilityLabel(from.map { "Brief, \($0)" } ?? "Brief")
            .accessibilityAddTraits(.isHeader)
    }
}

/**
 * A call's brief as one text, so one drag (or ⌘A in it) selects all of it, both parts and their
 * headings, and VoiceOver reads it as one. Its two parts are side by side in two columns of that
 * text, or, where each would be under 200 points, the brief's Markdown as it stands, one part above
 * the other. One that isn't in the two parts it was asked for is shown whole.
 */
struct BriefText: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    let text: String
    /// How wide it's drawn: always the whole width it's given, whichever way its parts are laid out.
    @ViewState private var width: CGFloat = 0

    var body: some View {
        let parts = briefParts(text).flatMap { (width - 28) / 2 < 200 * TextScale.clamped(textScale) ? nil : $0 }
        SelectableMarkdown(markdown: answerMarkdown(parts.map { "## Agreed last time\n\n\($0.agreed)" } ?? text),
                           fontSize: 13 * TextScale.clamped(textScale), label: "Brief",
                           beside: parts.map { answerMarkdown("## Still open\n\n\($0.stillOpen)") })
            .environment(\.openURL, OpenURLAction { url in
                // The model's own links go nowhere: only a meeting in the Meetings folder is opened.
                guard let rel = meetingPath(from: url) else { return .discarded }
                model.openMeeting(rel, jump: meetingStamp(from: url).map { Jump(tab: .transcript, stamp: $0) })
                return .handled
            })
            // No narrower than nothing: the text alone would ask for 400 points (SelectableMarkdown.narrowest).
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
