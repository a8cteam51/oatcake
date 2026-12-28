// Ask during a call: questions about the call being recorded, answered from what the live
// transcript has heard so far and the notes for it. It's Ask's model, with Ask's rules (Ask.swift):
// the model is only given the text written out here, never opens a file or runs anything, and its
// answers cite the times they draw on, as the call's screen shows them. The other meetings aren't
// read: a question during a call is about the call.

import Foundation

/// The call being recorded, as far as it has got: what Ask is given during it.
public struct CallSoFar: Sendable, Equatable {
    /// The recording's ID, which the links to times in an answer name (callPath).
    public var recording: String
    public var title: String
    public var startedAt: Date
    /// The others on the calendar invite, when it was started from one.
    public var attendees: [String]
    /// How far into the call it is, by its clock (a pause stops it, as it stops the recording).
    public var elapsed: Double
    /// The live transcript's lines as the call's screen shows them (liveTranscript); nil when the
    /// live transcript is turned off.
    public var lines: [LiveTranscriptLine]?
    /// Several people are on the microphone, so its lines aren't all yours.
    public var severalOnMic: Bool
    /// The notes: typed during the call (`at` says when), or before it (prep, with no time).
    public var notes: [Note]

    public init(recording: String, title: String, startedAt: Date, attendees: [String] = [], elapsed: Double,
                lines: [LiveTranscriptLine]?, severalOnMic: Bool = false, notes: [Note]) {
        self.recording = recording
        self.title = title
        self.startedAt = startedAt
        self.attendees = attendees
        self.elapsed = elapsed
        self.lines = lines
        self.severalOnMic = severalOnMic
        self.notes = notes
    }
}

/**
 * Where the times in an answer during a call link to. The call isn't a meeting yet, so it's a path
 * no meeting can have (a folder starting with a dot is hidden, and never listed as a meeting). Once
 * the call is saved, its links go to the meeting instead (pointCallLinks).
 */
public func callPath(_ recording: String) -> String { ".call/\(recording)" }

/// The recording a link in an answer during a call is to, when it's one of those.
public func callRecording(inPath path: String) -> String? {
    path.hasPrefix(".call/") ? String(path.dropFirst(".call/".count)) : nil
}

/// An answer from during a call, once the call has been saved as `meeting`: its times go to that
/// moment in the meeting's transcript, as the times in any answer about a meeting do. `start`: the
/// call was more of a meeting (Carry On Recording), whose times carry on from there, so each time
/// in the answer, and its link, says that many seconds more.
public func pointCallLinks(_ answer: String, from recording: String, to meeting: String, after start: Double = 0) -> String {
    let call = "](\(meetingHref(callPath(recording)))"
    var answer = answer
    if start > 0 {
        // Its text is from the nearest "[": in "\[[02:05](…), notes\]" the one before it is only a bracket.
        let link = try! NSRegularExpression(pattern: #"\[([^\[\]\n]*)\]\("# + NSRegularExpression.escapedPattern(for: meetingHref(callPath(recording)))
                                            + "#(\(stampForm))\\)")
        let text = answer as NSString
        // From the end, so the places of those before it stay where they were.
        for found in link.matches(in: answer, range: NSRange(location: 0, length: text.length)).reversed() {
            let stamp = text.substring(with: found.range(at: 2)), said = text.substring(with: found.range(at: 1))
            let later = clock(seconds(stamp) + start)
            answer = (answer as NSString).replacingCharacters(in: found.range, with: "[\(said == stamp ? later : said)\(call)#\(later))")
        }
    }
    return answer
        .replacingOccurrences(of: call + "#", with: "](\(meetingHref(meeting))#")
        .replacingOccurrences(of: call + ")", with: "](\(meetingHref(meeting)))")
}

/**
 * The least room a question during a call asks for. The model's window has to hold the call so far,
 * which grows as it goes: asked for only what each question needs, the model would be started again
 * with a bigger window every so often, and each question then waits for it to load. 32,768 tokens
 * holds about an hour of talk with room for the reply, for a few hundred MB more than a small window,
 * and is also what the summary of a call that long asks for, so it starts without loading it again.
 */
let callWindow = 32_768

/// What's said in place of an answer when there's nothing yet to give the model, so it isn't
/// loaded for nothing: no lines heard and no notes.
func nothingToAskYet(_ call: CallSoFar) -> String? {
    guard !call.notes.contains(where: { !$0.text.trimmed.isEmpty }), call.lines?.isEmpty ?? true else { return nil }
    return call.lines == nil
        ? "There’s nothing to ask about yet: the live transcript is off, and there are no notes for this call. Type a note, or turn on the live transcript in Settings › General."
        : "Nothing has been transcribed yet. Each line appears in the live transcript a moment after it’s said, so ask again once there are some."
}

private func callSystem(_ config: Config) -> String {
    [
        "You answer \(config.myName)'s questions during a call that is still going, from what has been said so far and \(config.myName)'s own notes, written out below.",
        "Use only what they say, and name who said or decided each thing. \(checkWhoIsSpeaking)",
        "After each point, cite the [mm:ss] time of the transcript line or note you rely on, like [12:34]. A note written before the call has no time: say it's from the notes.",
        "If what's below doesn't answer the question, say so rather than guessing. \(answerConcisely)",
        config.jargonLine,
    ].filter { !$0.isEmpty }.joined(separator: " ")
}

/**
 * The call as it's given to the model: the transcript so far, then the notes. In that order, and
 * with how far into the call it is left to the question, because the model's server keeps its
 * reading of a prompt: the next question, with a few more lines heard, reads only what's new.
 * Each line is put down to whoever the screen says: you on the microphone (or "someone in the
 * room" when several people are on it), and on the call side the name it has, or "someone on the
 * call", as the names only come after it. A call too long for `tokens` keeps the lines that share a
 * word with the question, or else the latest.
 */
func callText(_ config: Config, _ call: CallSoFar, question: String, tokens: Int) -> String {
    var heading = "\(call.title.trimmed.isEmpty ? "Untitled meeting" : call.title.trimmed) · \(longDate(call.startedAt)) (the call \(config.myName) is on now, still going)"
    if !call.attendees.isEmpty { heading += "\nInvited: \(call.attendees.joined(separator: ", "))" }
    let notes = section("\(config.myName)'s own notes ([mm:ss] is when each was started)",
                        notesMarkdown(call.notes.filter { !$0.text.trimmed.isEmpty }))
    let transcript: String?
    if let lines = call.lines {
        let paragraphs = lines.map { line in
            let speaker = switch line.track {
            case .mic: call.severalOnMic ? "Someone in the room" : config.myName
            case .system: line.speaker ?? "Someone on the call"
            }
            return "**[\(clock(line.start))] \(speaker):** \(line.text.trimmed)"
        }
        let room = max(500, tokens - LocalModels.tokens(in: heading + (notes ?? "")) - 50)
        let (text, whole) = transcriptFor(paragraphs.joined(separator: "\n\n"), question: question, tokens: room, latest: true)
        let title = whole ? "Transcript so far ([mm:ss] is the time into the call; the last line is the latest)"
            : "Transcript so far ([mm:ss] is the time into the call; it's too long to give whole, so these are the parts nearest the question, or the latest)"
        transcript = section(title, text) ?? "Nothing has been transcribed yet."
    } else {
        transcript = "There's no transcript: the live transcript is turned off, so only the notes are given."
    }
    return [heading, transcript, notes].compactMap { $0 }.joined(separator: "\n\n")
}

/**
 * Answers a question about the call being recorded, from `call`: the transcript so far and the
 * notes. `history` is what has been asked and answered so far in the conversation. `loading` is told
 * when the model has to be loaded first, which the first question during a call usually waits for.
 * With nothing heard and no notes, it says so without loading the model. The times the answer cites
 * link to the call (callPath).
 */
public func askDuringCall(_ config: Config, call: CallSoFar, question: String, history: [AskExchange] = [], now: Date = Date(),
                          locale: Locale = .autoupdatingCurrent, onStep: @escaping @Sendable (String) -> Void = { _ in },
                          loading: @escaping @Sendable () -> Void = {}) async throws -> String {
    if let nothing = nothingToAskYet(call) { return nothing }
    let system = ChatMessage("system", callSystem(config))
    // Last, after the call: the model keeps its reading of that for the next question.
    let tail = "\(historyBlock(history))Today is \(longDate(now)), and the call is \(clock(call.elapsed)) in.\nQuestion: \(question)"
    let room = replyRoom(config.llm)
    let fixed = windowTokens(for: system.content + tail, reply: room, spare: 300)
    let text = callText(config, call, question: question, tokens: max(1_000, largestContext(config.llm) - fixed))
    return try await withModel(config.llm, tokens: max(callWindow, LocalModels.tokens(in: text) + fixed), job: askJob(onStep), loading: loading) { model, _ in
        onStep("Writing the answer")
        let answer = try await model.complete([system, ChatMessage("user", "\(text)\n\n\(tail)")], think: config.llm.reasoning.ask, maxTokens: room)
        let names = [config.myName] + call.attendees + (call.lines ?? []).compactMap(\.speaker)
        return citationLinks(theyThem(answer, names: names), sources: [callPath(call.recording)], hasOpenMeeting: true, now: now, locale: locale)
    }
}
