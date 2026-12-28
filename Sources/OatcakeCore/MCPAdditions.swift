import Foundation

/**
 * What an app may add over MCP while Settings › Storage lets it (Config.mcpWritesEnabled, which
 * needs reading on too): to-dos ticked, unticked and added, a line at the end of a meeting's notes,
 * and points added to an upcoming call's prep notes. Never the transcript, and nothing taken away.
 *
 * Each goes through the window's own saving. A meeting's file is read afresh and written back in one
 * step (Meetings.update), so a change made meanwhile isn't written over, and typing in the window
 * that's still waiting to be saved goes beside the file rather than over it (MeetingEdits). Prep goes
 * through PrepNotes, as New recording's does.
 */
struct MCPAdditions {
    /// The Meetings folder as it was approved, for checking a path names a meeting.
    let library: MeetingMCP
    let meetings: Meetings
    let config: Config
    /// Oatcake's data folder, where prep.json and the calendars' caches are.
    let data: URL
    let now: Date

    private var prepFile: URL { data.appendingPathComponent(Paths.prep.lastPathComponent) }

    func call(_ name: String, _ args: [String: Any]) -> Result<[String: Any], OatcakeError> {
        let path = args["path"] as? String ?? ""
        let noMeeting = OatcakeError("There’s no saved meeting at that path. browse_meetings gives each meeting’s path.")
        do {
            switch name {
            case "tick_todo":
                let text = args["text"] as? String ?? "", done = (args["done"] as? NSNumber)?.boolValue ?? false
                guard path.isEmpty || library.isMeeting(path) else { return .failure(noMeeting) }
                let owner = args["owner"] as? String
                guard try meetings.markTodo(path, text: text, owner: owner, done: done) else {
                    let whose = owner.map { $0.isEmpty ? " with no owner" : " owned by “\($0)”" } ?? ""
                    return .failure(OatcakeError("There’s no to-do “\(text)”\(whose) in that list. list_todos gives each to-do’s path, text and owner."))
                }
                return .success(["path": path, "text": text, "done": done])
            case "add_todo":
                guard let text = oneLine(args["text"]) else { return .failure(OatcakeError("Give the to-do as one line of text.")) }
                guard path.isEmpty || library.isMeeting(path) else { return .failure(noMeeting) }
                // As the window adds them: on your own list (the To-dos page) it's yours unless it names someone.
                let todo = path.isEmpty ? typedTodo(text, owner: config.myName) : typedTodo(text)
                try meetings.addTodo(path, todo)
                return .success(["path": path, "todo": todo])
            case "add_note":
                guard let text = oneLine(args["text"]) else { return .failure(OatcakeError("Give the note as one line of text.")) }
                guard !path.isEmpty, library.isMeeting(path) else { return .failure(noMeeting) }
                try meetings.addNote(path, text)
                return .success(["path": path, "note": text.trimmed])
            case "list_upcoming_calls":
                // Prep that can't be read doesn't hide the calls: they're listed without it, and why is said.
                var prepProblem: String?
                let calls = upcoming().map { call -> [String: Any] in
                    var listed: [String: Any] = ["event": call.id, "title": call.title, "start": call.start, "end": call.end]
                    do {
                        listed["prep"] = try PrepNotes.load(call.id, from: prepFile)
                    } catch {
                        prepProblem = error.localizedDescription
                    }
                    return listed
                }
                return .success(prepProblem.map { ["calls": calls, "prepProblem": $0] } ?? ["calls": calls])
            case "add_prep_notes":
                if let event = args["event"] as? String, recordedEvents().contains(event) {
                    return .failure(OatcakeError("That call has been recorded already, so prep added now wouldn’t reach its notes."))
                }
                guard let call = upcoming().first(where: { $0.id == args["event"] as? String }) else {
                    return .failure(OatcakeError("That isn’t one of the upcoming calls. list_upcoming_calls gives each call’s event."))
                }
                let points = prepLines(args["notes"] as? String ?? "")
                guard !points.isEmpty else { return .failure(OatcakeError("Give at least one prep note.")) }
                return .success(["event": call.id, "title": call.title, "prep": try PrepNotes.add(call.id, points, to: prepFile, now: now)])
            default:
                return .failure(OatcakeError("Invalid input or meeting unavailable."))
            }
        } catch let error as OatcakeError {
            return .failure(error)
        } catch {
            return .failure(OatcakeError(error.localizedDescription))
        }
    }

    /// A to-do or a note is one line: one with line breaks in it would become several, or a to-do
    /// that isn't one.
    private func oneLine(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmed, !text.isEmpty, !text.contains(where: \.isNewline) else { return nil }
        return text
    }

    /**
     * The calls prep can be added to: those Upcoming shows (through the end of tomorrow, without the
     * ones you ignore) that haven't started yet and haven't been recorded, read from the calendars'
     * caches. One that has started may be being recorded, and one recorded early (from a reminder or
     * Record a call) has had its prep put into its notes already. This Mac's own calendars have no
     * cache: the app reads them through EventKit, which this process isn't allowed.
     */
    private func upcoming() -> [CalendarEvent] {
        let files = (try? FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)) ?? []
        let feeds = files.filter { CalendarSource.isCacheFile($0.lastPathComponent) }.sorted { $0.path < $1.path }
        let events = MergedCalendar(feeds.map { (UUID(), CalendarCache.load($0).events) }).events
            .filter { !ignoredEvent($0.title, config.ignoredEvents) && !isIgnored($0, config.ignoredCalendarEvents) }
        let recorded = recordedEvents()
        return upcomingCalls(events, at: now).filter { $0.startDate > now && !recorded.contains($0.id) }
    }

    /// The calendar events with a recording in Oatcake's data folder: being recorded, or recorded and
    /// kept there since. Each recording's call.json says which event it was started from.
    private func recordedEvents() -> Set<String> {
        Set(Recordings.list(recordings: data.appendingPathComponent(Paths.recordings.lastPathComponent, isDirectory: true)).compactMap(\.eventId))
    }
}
