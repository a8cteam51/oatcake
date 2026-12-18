import OatcakeCore
import SwiftUI

extension MeetingView {
    // MARK: Transcript

    /// A line of the transcript as shown; one without a speaker is a plain paragraph.
    struct Row {
        var speaker: String?
        var stamp = ""
        var at: Double?
        var text: String
        /// The line between the parts of a call carried on ("Carried on at 14:05."): nobody said it.
        var carriedOn = false
    }

    @ViewBuilder func transcript(_ rows: [Row], current: Int?) -> some View {
        chapterList(rows)
        paragraphs(rows, current: current)
    }

    /// The call's chapters above its transcript: each topic with the time it starts, going there when
    /// it's clicked. Nothing for a meeting without chapters, or for a transcript that has lost its
    /// times since they were written (there's nowhere for one to go).
    @ViewBuilder private func chapterList(_ rows: [Row]) -> some View {
        if !shownChapters.isEmpty, rows.contains(where: { $0.at != nil }) {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel(text: "Chapters").padding(.horizontal, 10).padding(.bottom, 4)
                // Each is known by its place in the list as text, not as a number: a jump finds the
                // transcript's rows below by number, and a chapter mustn't answer to a row's.
                ForEach(Array(zip(shownChapters.indices.map { "chapter \($0)" }, shownChapters)), id: \.0) { _, chapter in
                    Button { goTo(chapter) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(chapter.title).font(.system(size: 14 * scale)).multilineTextAlignment(.leading)
                            Chip(text: chapter.stamp)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(inRecording(chapter) ? "Jump to this chapter in the transcript and the recording" : "Jump to this chapter in the transcript")
                    .accessibilityLabel("\(chapter.title), \(chapter.stamp)")
                }
            }
            .padding(.bottom, 18)
        }
    }

    /// A chapter's line in the transcript, as a click on a time goes to one; with saved audio, the
    /// player goes to that moment too, playing or paused as it was.
    private func goTo(_ chapter: Chapter) {
        jumpTo(chapter.stamp)
        if inRecording(chapter) { playback.seek(to: chapter.at) }
    }

    /// Whether the meeting has saved audio that runs as far as this chapter.
    private func inRecording(_ chapter: Chapter) -> Bool {
        recordingAudio != nil && chapter.at < playback.duration
    }

    /// The line a time in an answer was clicked for, marked while Ask is open (where its chip, filled
    /// in, says which). The same line a jump to that time goes to.
    private func cited(_ rows: [Row]) -> Int? {
        guard let cited = model.ask.activeCitation, cited.path == path, model.askShown else { return nil }
        let at = seconds(cited.stamp)
        return rows.lastIndex { ($0.at ?? .infinity) <= at } ?? (rows.first?.at == nil ? nil : 0)
    }

    private func paragraphs(_ rows: [Row], current: Int?) -> some View {
        let citedRow = cited(rows)
        return LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                // A long turn is several paragraphs: the ones after the first show only their time.
                let continued = i > 0 && row.speaker != nil && rows[i - 1].speaker == row.speaker
                HStack(alignment: .top, spacing: 10) {
                    if let speaker = row.speaker {
                        Avatar(name: speaker, size: 24).opacity(continued ? 0 : 1)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                if !continued { Text(speaker).fontWeight(.semibold) }
                                transcriptTime(row)
                            }
                            .font(.callout)
                            Text(marked(row.text)).font(.system(size: 14 * scale)).lineSpacing(3).textSelection(.enabled)
                        }
                    } else if row.carriedOn {
                        Text(marked(row.text)).font(.system(size: 13 * scale)).italic().foregroundStyle(.secondary).textSelection(.enabled)
                    } else {
                        Text(marked(row.text)).font(.system(size: 14 * scale)).lineSpacing(3).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, continued ? 3 : 7)
                .padding(.top, row.carriedOn ? 12 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Find's line first; then the cited one, which the jump to it would otherwise flash in orange.
                .background(RoundedRectangle(cornerRadius: 8).fill(i == current ? Color.orange.opacity(0.16)
                    : i == citedRow ? Color.accentColor.opacity(0.14) : i == flash ? Color.orange.opacity(0.16) : .clear))
                .id(i)
            }
            if rows.isEmpty { Text("This meeting has no transcript.").foregroundStyle(.secondary) }
        }
        // Its lines are what the meeting's scroll view says is showing, for where you are (MeetingPlace).
        .scrollTargetLayout()
    }

    @ViewBuilder private func transcriptTime(_ row: Row) -> some View {
        if let at = row.at, recordingAudio != nil, at < playback.duration {
            // The same chip as a to-do's or a note's time.
            Chip(text: row.stamp, help: "Go to this moment in the recording") { playback.seek(to: at) }
        } else {
            Text(row.stamp).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

/// Regenerate Transcript…: the speech-to-text model to transcribe the meeting's audio with this time,
/// and what the new transcript replaces. Nothing is asked after it. For a meeting it can't be done
/// for (its audio wasn't kept, or it's being regenerated already), the sheet says why instead.
struct RegenerateTranscriptSheet: View {
    /// Why it can't be regenerated (whyNotRegenerated), when it can't.
    let unavailable: String?
    /// Whether to-dos are collected (Settings › To-dos): while they're off, they aren't written again or mentioned.
    let todos: Bool
    /// The meeting has a draft for sharing, which is written again too.
    let hasDraft: Bool
    let start: (_ asrModel: String, _ asrLanguage: String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState private var asrModel: String
    @ViewState private var asrLanguage: String

    /// It starts on the model, and the language, that Settings › Models has now.
    init(unavailable: String?, config: Config, hasDraft: Bool, start: @escaping (_ asrModel: String, _ asrLanguage: String) -> Void) {
        self.unavailable = unavailable
        todos = config.todosEnabled
        self.hasDraft = hasDraft
        self.start = start
        _asrModel = ViewState(initialValue: SpeechModels.asrChoice(config.asrModel).key)
        _asrLanguage = ViewState(initialValue: SpeechModels.language(config.asrLanguage).key)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Regenerate transcript").font(.headline)
            if let unavailable {
                Text(unavailable).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            } else {
                choices
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    @ViewBuilder private var choices: some View {
        let chosen = SpeechModels.asrChoice(asrModel)
        // Everything that was written from the transcript: "summary", "summary and to-dos", "summary, to-dos and draft for sharing".
        let parts = ["summary"] + (todos ? ["to-dos"] : []) + (hasDraft ? ["draft for sharing"] : [])
        let written = parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1] : parts[0]
        Text("Oatcake transcribes this meeting’s audio again on this Mac. The new transcript replaces this one, and the \(written) \(parts.count > 1 ? "are" : "is") then written again from it.")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 6) {
            Picker("Speech to text", selection: $asrModel) {
                ForEach(SpeechModels.asr, id: \.key) { Text($0.title).tag($0.key) }
            }
            Text(chosen.detail + " For this transcript only: Settings › Models stays as it is.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            // Only for a model that has to be told the language (Nemotron), as in Settings.
            if !chosen.languages.isEmpty {
                Picker("Language", selection: $asrLanguage) {
                    ForEach(chosen.languages, id: \.key) { Text($0.title).tag($0.key) }
                }
            }
            if SpeechModels.needsDownload(asrModel) {
                Text("This model isn’t on this Mac yet. It’s downloaded first, which needs the internet.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        Text("Your edits to the \(written) are lost\(todos ? ", and so are to-dos you’ve ticked or added" : ""). The audio, the meeting’s details (its title, date, folder and tags) and My notes are kept.")
            .fixedSize(horizontal: false, vertical: true)
        Text("The audio has everyone in one track, so your own voice is one of the voices. Each voice gets the name this transcript has for whoever was talking then. A voice Oatcake can’t put a name to waits under Who’s who for you. Until the new transcript is saved, this meeting stays as it is.")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        HStack {
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Regenerate transcript") {
                start(asrModel, asrLanguage)
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}
