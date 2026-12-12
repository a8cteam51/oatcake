// What Oatcake is in the middle of, as quitting, closing the last window and an update each ask
// about it: one list (AppModel.workUnderWay), worded here three ways.

import Foundation

public enum WorkUnderWay: Equatable, Sendable {
    /// A call being recorded, by its title when it's the one on the live screen.
    case recording(String?)
    case saving
    case transcribing
    /// A summary being written: `ofAMeeting` when one of them is a whole meeting's, which Write
    /// summary can write later. A part carried on's is taken up at the next launch instead.
    case summarising(ofAMeeting: Bool)
    /// A part carried on whose summary is owed: written at the next launch, so nothing waits for it.
    case partsOwed
    /// A saved call's audio being put into its meeting (Recordings.tidySaved).
    case tidying
    /// A script or Shortcut for a saved meeting, running or waiting its turn.
    case afterSave
    case drafting
    case answering
    case writingBrief
    case importing(from: String)
    case importingRecording(title: String)
    // Kept nowhere that outlasts Oatcake, and none of them ends by itself.
    case unrecordedNotes(title: String)
    case failedEdits
    case namesTyped
}

extension [WorkUnderWay] {
    /// What quitting now would interrupt or lose, as a question to ask first; nil when it would do
    /// neither. A call being recorded is asked about on its own.
    public var quitQuestion: (title: String, text: String, ok: String)? {
        for case .recording(let title) in self {
            return ("Stop recording and quit?",
                    "Oatcake is recording \(title.map { "“\($0)”" } ?? "a call"). Quitting stops recording. What’s been recorded so far is transcribed the next time you open Oatcake.",
                    "Stop recording and quit")
        }
        var doing: [String] = []
        var after: [String] = []
        var lost: [String] = []
        for work in self {
            switch work {
            case .recording: break
            case .saving: doing.append("saving a meeting")
            case .transcribing:
                doing.append("transcribing a call")
                after.append("Transcribing starts again the next time you open Oatcake.")
            case .summarising(let ofAMeeting):
                doing.append("writing a summary")
                if ofAMeeting { after.append("A summary that isn’t finished can be written later, with Write summary in its meeting.") }
            case .partsOwed:
                after.append("A part carried on whose summary isn’t written yet has its summary and to-dos written the next time you open Oatcake.")
            case .tidying:
                doing.append("putting a saved call’s audio into its meeting")
                after.append("Audio that isn’t in its meeting yet goes in the next time you open Oatcake.")
            case .afterSave:
                doing.append("running your script or Shortcut for a saved meeting")
                after.append("One that hasn’t started yet runs the next time you open Oatcake.")
            case .drafting:
                doing.append("writing a draft for sharing")
                after.append("A draft that isn’t finished can be written later, with Draft for Sharing… in its meeting.")
            case .answering:
                doing.append("answering a question")
                after.append("You can ask it again the next time you open Oatcake.")
            case .writingBrief:
                doing.append("writing a brief for a call")
                after.append("A brief that isn’t finished can be written again on Record a call.")
            case .importing(let from):
                doing.append("importing from \(from)")
                after.append("Importing again carries on with the meetings that didn’t come in.")
            case .importingRecording(let title):
                doing.append("importing “\(title)”")
                after.append("A file that isn’t fully imported is left out. Import it again the next time you open Oatcake.")
            case .unrecordedNotes(let title): lost.append("the notes you’ve typed for “\(title)”, a call that wasn’t recorded")
            case .failedEdits: lost.append("edits that couldn’t be saved")
            case .namesTyped: lost.append("the names you’ve typed in Who’s who")
            }
        }
        guard !doing.isEmpty || !lost.isEmpty else { return nil }
        func listed(_ items: [String]) -> String { items.count > 1 ? items.dropLast().joined(separator: ", ") + " and " + items.last! : items[0] }
        let text = [doing.isEmpty ? nil : "Oatcake is \(listed(doing)).", lost.isEmpty ? nil : "Quitting loses \(listed(lost))."].compactMap { $0 } + after
        return ("Quit Oatcake?", text.joined(separator: " "), "Quit")
    }

    /// What closing the last window (with Run in background off) waits for, and an update too: the
    /// first of the work that ends by itself, as the update says it.
    public var busyReason: String? {
        lazy.compactMap { work -> String? in
            switch work {
            case .recording: "Oatcake is recording a call. Install the update after you stop."
            case .saving: "Oatcake is saving a meeting. Try again in a moment."
            case .transcribing: "Oatcake is transcribing a call. Install the update when it’s done."
            case .summarising: "Oatcake is writing a summary. Try again in a moment."
            case .tidying: "Oatcake is putting a saved call’s audio into its meeting. Try again in a moment."
            case .afterSave: "Oatcake is running your script or Shortcut for a saved meeting. Install the update when it’s done."
            case .drafting: "Oatcake is writing a draft for sharing. Try again in a moment."
            case .answering: "Oatcake is answering a question. Try again in a moment."
            case .writingBrief: "Oatcake is writing a brief for a call. Try again in a moment."
            case .importing: "Oatcake is importing meetings. Install the update when it’s done."
            case .importingRecording: "Oatcake is importing a recording. Install the update when it’s done."
            case .partsOwed, .unrecordedNotes, .failedEdits, .namesTyped: nil
            }
        }.first
    }

    /// Why an update has to wait: first what it would lose, as none of that ends by itself, then
    /// busyReason. Not names typed in Who's who: the sidebar says before it starts that they'll go.
    public var whyUpdateWaits: String? {
        let lost = lazy.compactMap { work -> String? in
            switch work {
            case .failedEdits: "Oatcake couldn’t save some edits to a meeting or a person’s notes. Choose Try again where you typed them, then install the update."
            case .unrecordedNotes(let title):
                "Installing the update would delete the notes you’ve typed for “\(title)”, a call that wasn’t recorded. Copy them somewhere else and close the call first."
            default: nil
            }
        }.first
        return lost ?? busyReason
    }
}
