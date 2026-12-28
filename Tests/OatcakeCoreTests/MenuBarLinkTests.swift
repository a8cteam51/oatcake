import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct MenuBarLinkTests {
    /// What Oatcake tells the helper that draws its menu bar item, and what the helper says back,
    /// each survive the trip as one line.
    @Test func linesBothWays() throws {
        let events = try JSONDecoder().decode([CalendarEvent].self, from: Data(contentsOf: fixture("calendar-expected.json")))
        let event = try #require(events.first)
        let shown: [MenuBarContent] = [.recording(title: "Weekly sync", elapsed: nil, paused: false), .recording(title: "A “quoted”\nname", elapsed: 12.5, paused: false),
                                       .recording(title: "Weekly sync", elapsed: 754, paused: true),
                                       .recording(title: "Weekly sync", elapsed: 754, paused: false, asking: true),
                                       .countdown(endsAt: Date(timeIntervalSince1970: 1_800_000_010.25), app: "Zoom", event: "Weekly sync"),
                                       .countdown(endsAt: Date(timeIntervalSince1970: 1_800_000_010), app: "Google Chrome", event: nil),
                                       .upcoming(Array(events.prefix(3))), .upcoming([]), .idle]
        for content in shown {
            let line = String(decoding: MenuBarLink.line(content), as: UTF8.self)
            #expect(line.hasSuffix("\n") && !line.dropLast().contains("\n"))
            #expect(MenuBarLink.read(MenuBarContent.self, String(line.dropLast())) == content)
        }
        // A line without `asking`, as a helper of the version before writes and reads them, is no request.
        #expect(MenuBarLink.read(MenuBarContent.self, #"{"recording":{"title":"Weekly sync","elapsed":754,"paused":true}}"#)
                == .recording(title: "Weekly sync", elapsed: 754, paused: true))
        let chosen: [MenuBarAction] = [.stop, .pause, .resume, .dontRecord, .open, .record, .settings, .openEvent(event), .quit]
        for action in chosen {
            #expect(MenuBarLink.read(MenuBarAction.self, String(decoding: MenuBarLink.line(action).dropLast(), as: UTF8.self)) == action)
        }
        #expect(MenuBarLink.read(MenuBarAction.self, "not one of these") == nil)

        // A pipe hands lines over in pieces of any size.
        var buffer = LineBuffer()
        let both = MenuBarLink.line(MenuBarAction.stop) + MenuBarLink.line(MenuBarAction.openEvent(event))
        #expect(buffer.add(Data(both.prefix(5))) == [])
        let lines = buffer.add(Data(both.dropFirst(5).dropLast(1)))
        #expect(lines.compactMap { MenuBarLink.read(MenuBarAction.self, $0) } == [.stop])
        #expect(buffer.add(Data("\n".utf8)).compactMap { MenuBarLink.read(MenuBarAction.self, $0) } == [.openEvent(event)])
        // What's left when the pipe closes is a line too, even without its newline.
        #expect(buffer.finish() == nil)
        #expect(buffer.add(Data("one\ntwo".utf8)) == ["one"] && buffer.finish() == "two" && buffer.finish() == nil)
    }

    /// The item says a call is being recorded, with the red dot, only while its recorder says audio is
    /// arriving. Before that it's starting, as the call's own screen says it isn't recording yet.
    @Test func aCallIsRecordedOnceAudioArrives() {
        func shown(_ status: RecorderStatus) -> MenuBarContent.CallShown? {
            guard case .recording(let name, let elapsed, let paused, _) = MenuBarContent.call("Weekly sync", status, asking: false) else { return nil }
            return MenuBarContent.shown(call: name, elapsed: elapsed, paused: paused)
        }
        #expect(shown(RecorderStatus(state: .starting))
                == .init(symbol: "circle.dashed", title: " Starting…", help: "Oatcake is starting to record “Weekly sync”", spoken: "Oatcake, starting to record",
                         menu: "Starting to record “Weekly sync”"))
        #expect(shown(RecorderStatus(state: .recording))
                == .init(symbol: "record.circle.fill", title: " 00:00", help: "Oatcake is recording “Weekly sync”", spoken: "Oatcake, recording for 0 seconds",
                         menu: "Recording “Weekly sync” · 00:00"))
        #expect(shown(RecorderStatus(state: .recording, elapsed: 754))?.title == " 12:34")
        #expect(shown(RecorderStatus(state: .recording, elapsed: 754, paused: true))
                == .init(symbol: "pause.circle.fill", title: " Paused 12:34", help: "Oatcake has paused recording “Weekly sync”",
                         spoken: "Oatcake, recording paused after 12 minutes", menu: "Paused “Weekly sync” · 12:34"))
        // Just stopped, or failed: its status doesn't say whether it had recorded anything.
        #expect(MenuBarContent.call("Weekly sync", RecorderStatus(state: .stopped), asking: false) == nil)
        #expect(MenuBarContent.call("Weekly sync", RecorderStatus(state: .error, error: "The disk is full."), asking: false) == nil)
        #expect(MenuBarContent.call("Weekly sync", RecorderStatus(state: .recording, elapsed: 754), asking: true)
                == .recording(title: "Weekly sync", elapsed: 754, paused: false, asking: true))
    }

    /// The seconds the menu bar item counts down to recording: whole ones, rounded up, so it starts at
    /// the countdown's full length, shows 1 through its last second, and 0 once it's up, until
    /// Oatcake's next look at the microphone records the call.
    @Test func countdownSecondsLeft() {
        let ends = Date(timeIntervalSince1970: 1_800_000_010)
        func left(_ before: Double) -> Int { MenuBarContent.secondsLeft(until: ends, at: ends.addingTimeInterval(-before)) }
        #expect(left(NoticedCall.countdown) == Int(NoticedCall.countdown))
        #expect(left(9.75) == 10 && left(9) == 9 && left(1) == 1 && left(0.2) == 1)
        #expect(left(0) == 0 && left(-3) == 0)
        // An end that's no countdown's (a damaged line) still gives a number rather than a crash.
        #expect(left(1e300) > 0)
    }
}
