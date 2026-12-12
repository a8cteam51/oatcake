import Foundation
@testable import OatcakeCore
import Testing

/// What Oatcake is in the middle of, as quitting, closing the last window and an update each say it
/// (WorkUnderWay.swift): one list, worded three ways.
@Suite struct WorkUnderWayTests {
    @Test func nothingUnderWayAsksNothing() {
        let none: [WorkUnderWay] = []
        #expect(none.quitQuestion == nil && none.busyReason == nil && none.whyUpdateWaits == nil)
    }

    /// A call being recorded comes before everything: quitting asks only about that, and an update
    /// waits until it's stopped.
    @Test func recordingComesFirst() throws {
        let work: [WorkUnderWay] = [.recording("Weekly sync"), .saving, .failedEdits]
        let question = try #require(work.quitQuestion)
        #expect(question.title == "Stop recording and quit?" && question.ok == "Stop recording and quit")
        #expect(question.text.hasPrefix("Oatcake is recording “Weekly sync”. Quitting stops recording."))
        #expect(work.busyReason == "Oatcake is recording a call. Install the update after you stop.")
        // An update says first what it would lose, which doesn't end by itself.
        #expect(work.whyUpdateWaits == "Oatcake couldn’t save some edits to a meeting or a person’s notes. Choose Try again where you typed them, then install the update.")
    }

    /// Quitting lists all of it, in one order, and what each can do afterwards; closing the window and
    /// an update say the first, in the same order.
    @Test func quittingSaysAllOfIt() throws {
        let work: [WorkUnderWay] = [.transcribing, .summarising(ofAMeeting: true), .tidying, .importing(from: "Granola"),
                                    .unrecordedNotes(title: "Catch-up"), .failedEdits]
        let question = try #require(work.quitQuestion)
        #expect(question.title == "Quit Oatcake?" && question.ok == "Quit")
        #expect(question.text == "Oatcake is transcribing a call, writing a summary, putting a saved call’s audio into its meeting and importing from Granola. "
            + "Quitting loses the notes you’ve typed for “Catch-up”, a call that wasn’t recorded and edits that couldn’t be saved. "
            + "Transcribing starts again the next time you open Oatcake. "
            + "A summary that isn’t finished can be written later, with Write summary in its meeting. "
            + "Audio that isn’t in its meeting yet goes in the next time you open Oatcake. "
            + "Importing again carries on with the meetings that didn’t come in.")
        #expect(work.busyReason == "Oatcake is transcribing a call. Install the update when it’s done.")
        #expect(work.whyUpdateWaits?.hasPrefix("Installing the update would delete the notes you’ve typed for “Catch-up”") == true)
        // The first that ends by itself: what's only a note, or would be lost, isn't waited for.
        #expect(([.partsOwed, .namesTyped, .afterSave, .drafting] as [WorkUnderWay]).busyReason
            == "Oatcake is running your script or Shortcut for a saved meeting. Install the update when it’s done.")
    }

    /// Some of it is said only on quitting. A part's summary that's owed is taken up at the next
    /// launch, so it's only a note, and holds nothing up. Names typed in Who's who would be lost by
    /// quitting; an update doesn't wait for them (the sidebar says so before it starts).
    @Test func someIsSaidOnlyOnQuitting() throws {
        let owed: [WorkUnderWay] = [.partsOwed]
        #expect(owed.quitQuestion == nil && owed.busyReason == nil && owed.whyUpdateWaits == nil)
        let named: [WorkUnderWay] = [.namesTyped, .partsOwed]
        #expect(named.quitQuestion?.text == "Quitting loses the names you’ve typed in Who’s who. "
            + "A part carried on whose summary isn’t written yet has its summary and to-dos written the next time you open Oatcake.")
        #expect(named.busyReason == nil && named.whyUpdateWaits == nil)
        // Lost on quitting, and holding up an update, but not something closing the window waits for:
        // it doesn't end by itself.
        let lost: [WorkUnderWay] = [.unrecordedNotes(title: "Catch-up")]
        #expect(lost.quitQuestion != nil && lost.busyReason == nil && lost.whyUpdateWaits != nil)
        // A part's summary being written has nothing to write later with.
        #expect(([.summarising(ofAMeeting: false)] as [WorkUnderWay]).quitQuestion?.text == "Oatcake is writing a summary.")
    }
}
