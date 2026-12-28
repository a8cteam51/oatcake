// What went wrong, in the Mac's own log (Console, or `/usr/bin/log show`: docs/development.md), for the
// failures Oatcake carries on from without a word, and those it says on screen and then forgets.

import Foundation
import os
import Synchronization

/// The category a failure is logged under.
public enum FailureArea: String, Sendable {
    /// Reading, writing and deleting files.
    case files
    case calendar
    /// From the recorder to the saved meeting, and what's done with it then.
    case calls
    /// The language, speech and search models, and the servers that run them.
    case models
    /// Updates, notifications, Oatcake's own helpers and other apps.
    case app
}

/**
 * Logs that `doing` failed, and the kind of error it was (errorKind), if there was one. `doing` is a
 * StaticString so that no title, name or path can be put into it. Not when it was stopped, rather
 * than failed.
 *
 * `once`: only the first time in this run of the process, for what's tried again and again (a timer, a
 * look at every meeting). The same thing failing for another reason is logged as well.
 */
public func logFailure(_ area: FailureArea, _ doing: StaticString, _ error: (any Error)? = nil, once: Bool = false) {
    // Only Oatcake.app, whose helpers have its bundle too: tests and the benchmark leave the Mac's log alone.
    guard Bundle.main.bundleIdentifier == Update.bundleID, let line = failureLine(doing, error) else { return }
    if once, !loggedOnce.withLock({ $0.insert(line).inserted }) { return }
    // `.error`, as `.info` and `.debug` aren't kept on the disk. Public, or it would read "<private>".
    Logger(subsystem: Update.bundleID, category: area.rawValue).error("\(line, privacy: .public)")
}

private let loggedOnce = Mutex<Set<String>>([])

/// `try?` that says in the log what it swallowed. `missingIsFine`: a file that isn't there is no failure.
@discardableResult
public func orLog<T>(_ area: FailureArea, _ doing: StaticString, once: Bool = false, missingIsFine: Bool = false, _ work: () throws -> T) -> T? {
    do {
        return try work()
    } catch {
        let missing: [CocoaError.Code] = [.fileNoSuchFile, .fileReadNoSuchFile]
        if !missingIsFine || !missing.contains(where: { $0 == (error as? CocoaError)?.code }) { logFailure(area, doing, error, once: once) }
        return nil
    }
}

/// How a program ended, as an error to log: its exit status, or minus the signal that stopped it.
public func exitStatus(_ status: Int32) -> NSError { NSError(domain: "exit status", code: Int(status)) }

/// The same of a program that has ended: Process gives a signal's number with nothing to tell it from a status.
public func exitStatus(of process: Process) -> NSError {
    exitStatus(process.terminationReason == .uncaughtSignal ? -process.terminationStatus : process.terminationStatus)
}

/// A server's answer that wasn't the one wanted, as an error to log.
func httpStatus(_ status: Int) -> NSError { NSError(domain: "HTTP status", code: status) }

/// What the Mac's log is told of a failure; nil when it was stopped rather than failed.
func failureLine(_ doing: StaticString, _ error: (any Error)?) -> String? {
    guard let error else { return "\(doing)" }
    let errors = withCauses(error)
    return errors.contains(where: isCancellation) ? nil : "\(doing): \(errors.map(errorKind).joined(separator: ", from "))"
}

/// An error and what it came from, which is where the reason usually is (a POSIX error under Cocoa's).
private func withCauses(_ error: any Error) -> [any Error] {
    var errors = [error]
    while errors.count < 4, let last = errors.last,
          let cause = (last as? OatcakeError)?.cause ?? (last as? AnalysisError)?.underlying ?? (last as NSError).userInfo[NSUnderlyingErrorKey] as? any Error {
        errors.append(cause)
    }
    return errors
}

/**
 * The kind of an error: its domain (a Swift error's is its type's name) and code, and the name of its case
 * when it's an enum's with something in it. Never what it says or holds: an OatcakeError's message can have
 * a title or a path in it, a file error's userInfo has the path, and a DecodingError can quote the file.
 */
private func errorKind(_ error: any Error) -> String {
    let bridged = error as NSError
    let mirror = Mirror(reflecting: error)
    // The label of an enum's only child is its case's name, unless the type says otherwise.
    let name = mirror.displayStyle == .enum && !(error is any CustomReflectable) ? mirror.children.first?.label : nil
    return "\(bridged.domain) \(bridged.code)" + (name.map { " (\($0))" } ?? "")
}
