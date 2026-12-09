import Foundation
@testable import OatcakeCore
import Testing

/// The microphone pickers' choices, and what Settings and Record a call say of the microphone that will record.
@Suite struct MicrophonesTests {
    let builtIn = InputDevice(uid: "built-in", name: "MacBook Pro Microphone", isDefault: true)
    let headset = InputDevice(uid: "usb-1", name: "USB Headset", isDefault: false)
    let chosenHeadset = MicChoice(uid: "usb-1", name: "USB Headset")
    let goneMic = MicChoice(uid: "usb-9", name: "Desk Microphone")

    private func values(_ choices: [(value: String, label: String, missing: Bool)]) -> [String] {
        choices.map { "\($0.value)|\($0.label)|\($0.missing)" }
    }

    /// "Same as Mac" first, then each microphone there is, then the one chosen if it isn't there.
    @Test func choices() {
        #expect(values(micChoices(nil, [builtIn, headset])) == ["|Same as Mac|false", "built-in|MacBook Pro Microphone|false", "usb-1|USB Headset|false"])
        #expect(values(micChoices(chosenHeadset, [builtIn, headset])) == ["|Same as Mac|false", "built-in|MacBook Pro Microphone|false", "usb-1|USB Headset|false"])
        // The one chosen has gone: it stays, marked, or (Settings' picker) by its name alone.
        #expect(values(micChoices(goneMic, [builtIn])) == ["|Same as Mac|false", "built-in|MacBook Pro Microphone|false", "usb-9|Desk Microphone (not connected)|true"])
        #expect(values(micChoices(goneMic, [builtIn], markMissing: false)) == ["|Same as Mac|false", "built-in|MacBook Pro Microphone|false", "usb-9|Desk Microphone|true"])
        // No microphones at all.
        #expect(values(micChoices(nil, [])) == ["|Same as Mac|false"])
        #expect(values(micChoices(goneMic, [])) == ["|Same as Mac|false", "usb-9|Desk Microphone (not connected)|true"])
    }

    /// Choosing "Same as Mac" follows the Mac; one that's there is kept with its name; one that
    /// isn't (the one chosen before, gone) leaves the choice as it was.
    @Test func choosing() {
        #expect(chooseMic(sameAsMac, [builtIn, headset], current: chosenHeadset) == nil)
        #expect(chooseMic("usb-1", [builtIn, headset], current: nil) == chosenHeadset)
        #expect(chooseMic("usb-9", [builtIn], current: goneMic) == goneMic)
        #expect(chooseMic("usb-9", [builtIn], current: nil) == nil)
    }

    /// What's said under Settings' picker: what records, a warning when the one chosen isn't
    /// connected (naming the one that will be used), and a failure when there's none.
    @Test func hints() {
        #expect(micHint(nil, [builtIn, headset]) == MicHint(text: "Records from MacBook Pro Microphone.", tone: .plain))
        #expect(micHint(chosenHeadset, [builtIn, headset]) == MicHint(text: "Records from USB Headset.", tone: .plain))
        #expect(micHint(goneMic, [builtIn, headset]) == MicHint(text: "Desk Microphone isn’t connected, so Oatcake will use MacBook Pro Microphone.", tone: .warning))
        #expect(micHint(nil, []) == MicHint(text: "No microphone found. Connect one to record your side of the call.", tone: .failure))
        #expect(micHint(goneMic, []) == MicHint(text: "No microphone found. Connect one to record your side of the call.", tone: .failure))
        // The Mac's own has gone, and none is marked as the Mac's: the first there is.
        #expect(micHint(nil, [headset]) == MicHint(text: "Records from USB Headset.", tone: .plain))
        #expect(micHint(MicChoice(uid: "built-in", name: "MacBook Pro Microphone"), [headset])
                == MicHint(text: "MacBook Pro Microphone isn’t connected, so Oatcake will use USB Headset.", tone: .warning))
    }

    /// Before the call: the microphone named on Record a call, and whether what's said of it is a warning.
    @Test func beforeTheCall() {
        // Not looked for yet: the one chosen by name, or "Same as Mac", and nothing said.
        #expect(upcomingMic(nil, nil) == UpcomingMic(name: "Same as Mac", text: "", tone: .plain, warn: false))
        #expect(upcomingMic(goneMic, nil) == UpcomingMic(name: "Desk Microphone", text: "", tone: .plain, warn: false))
        // "Same as Mac": the Mac's own, by its name.
        #expect(upcomingMic(nil, [headset, builtIn]) == UpcomingMic(name: "MacBook Pro Microphone", text: "Records from MacBook Pro Microphone.", tone: .plain, warn: false))
        #expect(upcomingMic(chosenHeadset, [builtIn, headset]) == UpcomingMic(name: "USB Headset", text: "Records from USB Headset.", tone: .plain, warn: false))
        // The one chosen has gone: the Mac's own records, with a warning.
        #expect(upcomingMic(goneMic, [builtIn, headset])
                == UpcomingMic(name: "MacBook Pro Microphone", text: "Desk Microphone isn’t connected, so Oatcake will use MacBook Pro Microphone.", tone: .warning, warn: true))
        // The Mac's own has gone, with none marked as the Mac's: the first there is.
        #expect(upcomingMic(nil, [headset]) == UpcomingMic(name: "USB Headset", text: "Records from USB Headset.", tone: .plain, warn: false))
        // None at all.
        #expect(upcomingMic(nil, []) == UpcomingMic(name: "Same as Mac", text: "No microphone found. Connect one to record your side of the call.", tone: .failure, warn: true))
        #expect(upcomingMic(goneMic, [])
                == UpcomingMic(name: "Desk Microphone", text: "No microphone found. Connect one to record your side of the call.", tone: .failure, warn: true))
    }
}
