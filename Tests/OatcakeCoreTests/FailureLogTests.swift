import Foundation
@testable import OatcakeCore
import Testing

/// What the Mac's log is told of a failure: the kind of error, and nothing it says or holds.
@Suite struct FailureLogTests {
    private static let path = "/Users/janedoe/Meetings/Budget with Jane Doe/meeting.json"

    private func line(_ error: any Error, sourceLocation: SourceLocation = #_sourceLocation) -> String {
        let line = failureLine("Saving a file", error) ?? ""
        for word in ["Jane", "janedoe", "Budget", "meeting.json", "/", "secret", "example.com"] {
            #expect(!line.contains(word), sourceLocation: sourceLocation)
        }
        return line
    }

    /// A file error holds the path; the reason is the POSIX error under it.
    @Test func fileErrors() {
        let full = CocoaError(.fileWriteOutOfSpace, userInfo: [
            NSFilePathErrorKey: Self.path, NSLocalizedDescriptionKey: "Couldn’t save “Budget with Jane Doe”.",
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC), userInfo: [NSFilePathErrorKey: Self.path]),
        ])
        #expect(line(full) == "Saving a file: NSCocoaErrorDomain 640, from NSPOSIXErrorDomain 28")
    }

    /// Oatcake's own errors are written for the screen, so only what's behind them is logged.
    @Test func oatcakeErrors() throws {
        #expect(line(OatcakeError("Couldn’t save “Budget with Jane Doe”")) == "Saving a file: OatcakeCore.OatcakeError 1")
        // Refused by the system: its folder isn't there.
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("Budget with Jane Doe \(UUID().uuidString)/meeting.json")
        let error = #expect(throws: OatcakeError.self) { try writeAtomic(gone, "") }
        #expect(line(try #require(error)) == "Saving a file: OatcakeCore.OatcakeError 1, from NSPOSIXErrorDomain 2")
        // As it was: two errors that say the same are the same, whatever is behind them.
        #expect(OatcakeError("a", cause: URLError(.timedOut)) == OatcakeError("a"))
        let analysis = AnalysisError(failure: .other, underlying: OatcakeError("Budget with Jane Doe", cause: exitStatus(9)))
        #expect(line(analysis) == "Saving a file: OatcakeCore.AnalysisError 1, from OatcakeCore.OatcakeError 1, from exit status 9")
    }

    /// A DecodingError says where in the file it stopped, and can quote what was there.
    @Test func decodingErrors() throws {
        struct File: Decodable { var attendees: [String: Int] }
        let error = #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(File.self, from: Data(#"{"attendees": {"Jane Doe": "secret"}}"#.utf8))
        }
        #expect(line(try #require(error)) == "Saving a file: NSCocoaErrorDomain 4864 (typeMismatch)")
    }

    /// A calendar's address is a secret, and URLSession's errors hold it.
    @Test func addresses() throws {
        let url = try #require(URL(string: "https://calendar.example.com/secret/basic.ics"))
        let error = URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: url, NSURLErrorFailingURLStringErrorKey: url.absoluteString])
        #expect(line(error) == "Saving a file: NSURLErrorDomain -1001")
    }

    /// An enum's case is named without what's in it; one that says what it likes of itself isn't asked.
    @Test func cases() {
        enum Fault: Error { case missing(String), other }
        #expect(line(Fault.missing(Self.path)).hasSuffix(" (missing)"))
        #expect(line(Fault.other).hasSuffix("Fault 1"))
        enum Talkative: Error, CustomReflectable {
            case a(String)
            var customMirror: Mirror { Mirror(self, children: ["Jane Doe": 1], displayStyle: .enum) }
        }
        #expect(line(Talkative.a("Jane Doe")).hasSuffix("Talkative 0"))
    }

    /// What was stopped didn't fail, however far down that's said.
    @Test func stopped() {
        #expect(failureLine("Fetching a calendar", nil) == "Fetching a calendar")
        #expect(failureLine("Fetching a calendar", CancellationError()) == nil)
        #expect(failureLine("Fetching a calendar", URLError(.cancelled)) == nil)
        #expect(failureLine("Fetching a calendar", OatcakeError("Stopped", cause: URLError(.cancelled))) == nil)
    }

    /// `orLog` is `try?` in every other way.
    @Test func stillSwallowed() {
        #expect(orLog(.files, "Counting") { 3 } == 3)
        #expect(orLog(.files, "Counting") { () throws -> Int in throw OatcakeError("No") } == nil)
    }

    /// A program that crashed isn't told as one that gave its signal's number as its status.
    @Test func signalsAreTold() throws {
        func ended(_ script: String) throws -> Int {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            try process.run()
            process.waitUntilExit()
            return exitStatus(of: process).code
        }
        #expect(try ended("exit 9") == 9)
        #expect(try ended("kill -9 $$") == -9)
    }
}
