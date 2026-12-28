import OatcakeCore
import SwiftUI

extension SettingsView {
    @ViewBuilder var general: some View {
        let config = model.config
        Section("You") {
            TextField(text: bind(\.myName), prompt: Text("Your name")) {
                Text("Your name")
                Text("Labels your microphone track in every transcript.")
            }
        }

        Section("App") {
            Toggle(isOn: bind(\.runInBackground)) {
                Text("Run in the background")
                Text("Keeps Oatcake in the menu bar, but not running in the Dock, after you close its last window. Turn this off to quit when the last window closes and any work has finished.")
            }
        }

        Section("Recording") {
            LabeledContent {
                // At the right-hand edge, where the switches and After a call's pop-up end.
                MicPicker(devices: devices ?? []).frame(width: 270, alignment: .trailing)
            } label: {
                Text("Microphone")
                if let devices {
                    let hint = micHint(config.mic, devices)
                    Text(hint.text).foregroundStyle(hint.color)
                }
            }
            Toggle(isOn: bind(\.liveTranscript)) {
                Text("Live transcript")
                Text("Shows what’s being said beside your notes during the call, transcribed on your Mac.")
            }
            Toggle(isOn: bind(\.liveVoices)) {
                Text("Name voices during the call")
                Text("Names the people Oatcake knows by voice in the live transcript, and lets you click a line to say who said it. Who’s who starts from the names you give. Turned off, a call uses about 180 MB less memory and a little less CPU. Needs Live transcript.")
            }
            .disabled(!config.liveTranscript)
            relatedMeetingsSwitch
            Picker(selection: bind(\.afterCall)) {
                Text("Wait for me to check who’s who").tag(AfterCall.review)
                Text("Save with a summary").tag(AfterCall.saveWithSummary)
                Text("Save the transcript only").tag(AfterCall.saveTranscript)
            } label: {
                Text("After a call")
                Text(afterCallHint(config.afterCall))
            }
        }

        Section {
            Picker(selection: bind(\.callStart)) {
                Text("Do nothing").tag(CallStart.off)
                Text("Offer to record").tag(CallStart.offer)
                Text("Record unless I say no").tag(CallStart.record)
            } label: {
                Text("When a call starts")
                Text(callStartHint(config.callStart))
            }
            if config.callStart != .off { notificationsHint }
            Toggle(isOn: bind(\.autoStop)) {
                Text("Stop recording when the call ends")
                Text("Once the calling app has let go of your microphone and the call audio has been quiet for 15 seconds, Oatcake says the call seems to have ended. It stops recording 30 seconds later, unless you choose Keep recording or the call comes back.")
            }
            TextField(text: bind(\.recordingNotice), prompt: Text(Config.defaultRecordingNotice), axis: .vertical) {
                Text("Recording notice")
                Text("What Copy recording notice, on a call’s screen, puts on the clipboard for the call’s chat. Leave it empty for Oatcake’s own.")
            }
            .lineLimit(1...4)
        } header: {
            Text("Calls")
        } footer: {
            Text("Oatcake notices a call by which apps have the microphone open. It doesn’t listen until a recording starts.").settingsHint()
        }
    }

    /// Related meetings match the live transcript, so they need it, and search by meaning's model,
    /// which this switch never downloads: Settings › Models has it.
    @ViewBuilder private var relatedMeetingsSwitch: some View {
        let _ = model.downloads.modelsVersion
        let embedding = LocalModels.embedding
        let modelHere = LocalModels.isDownloaded(embedding) || model.meaning.available
        Toggle(isOn: bind(\.relatedMeetings)) {
            Text("Related meetings during the call")
            if modelHere {
                Text("When what’s being said matches an earlier meeting closely, shows it at the top of your notes with the part that matches: at most one every two minutes, and each meeting once a call. Found on your Mac. Needs Live transcript and search by meaning.")
            } else if model.downloads.chosenModel == nil {
                Text("Needs Live transcript and search by meaning, which comes with Oatcake’s own language models.")
            } else {
                Text("Needs Live transcript and \(embedding.title) (\(embedding.downloadSize)), search by meaning’s model. It downloads by itself once the language model is here, or you can download it now in Settings › Models.")
            }
        }
        .disabled(!model.config.liveTranscript || !modelHere)
    }

    private func callStartHint(_ choice: CallStart) -> String {
        switch choice {
        case .off: "You start each recording yourself, from Record a call or a reminder."
        case .offer: "A notification with a Start recording button when a calling app or browser starts using your microphone."
        case .record: "When a calling app or browser starts using your microphone, a notification says Oatcake will start recording in \(Int(NoticedCall.countdown)) seconds, with a Don’t record button, and the menu bar counts the seconds down with Don’t Record in its menu. If you choose neither, recording starts, and the call’s screen asks you to let everyone know. During a calendar event you’ve ignored or left out, it only offers. Without notifications nothing is recorded: the menu bar isn’t always on screen to say no."
        }
    }

    private func afterCallHint(_ choice: AfterCall) -> String {
        switch choice {
        case .review: "Each call waits under Who’s who until you’ve named its voices and saved it, unless Oatcake already knows the other voices in it: then it’s saved once it’s transcribed."
        case .saveWithSummary: "Each call is saved once it’s transcribed, and summarised. Voices Oatcake is sure it recognises keep their names; the rest are “Voice 1”, “Voice 2”… until you name them from the meeting."
        case .saveTranscript: "Each call is saved once it’s transcribed, with no summary or to-dos. Voices Oatcake is sure it recognises keep their names; the rest are “Voice 1”, “Voice 2”… until you name them from the meeting."
        }
    }
}
