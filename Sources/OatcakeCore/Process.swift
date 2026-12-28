// Running other programs: Oatcake's own helpers (ChildProcess), and the system's tools (runCapturing).

import Foundation

/// What Oatcake's own helper processes are started with: this process's environment, without the
/// calendar's private address, which is none of their business.
public enum ShellEnvironment {
    public static func childEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = env
        env.removeValue(forKey: CalendarSource.environmentVariable)
        return env
    }

    /**
     * What the helpers that fetch the speech models start with: `childEnvironment`, without an
     * `https_proxy` or `http_proxy` that FluidAudio would misread. It reads both itself and takes any
     * address's host and port for an HTTP proxy, so a SOCKS one (`socks5://localhost:8080`, from a
     * shell profile, which `open` passes on to the app) sends its downloads to a port that doesn't
     * speak HTTP, and they fail every time. Without them the downloads follow System Settings, as
     * everything else Oatcake fetches does (URLSession ignores these variables). http:// and https://
     * addresses stay: FluidAudio uses those as they're meant. Only for these helpers: the after-save
     * command keeps the variables, since someone's own script may want them.
     *
     * Without `REGISTRY_URL` and `MODEL_REGISTRY_URL` either, which FluidAudio would fetch the models
     * from in place of Hugging Face (SpeechModels.pinSources says so again in the helper itself).
     */
    public static func speechModelEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = childEnvironment(env)
        for name in ["REGISTRY_URL", "MODEL_REGISTRY_URL"] { env.removeValue(forKey: name) }
        for name in ["https_proxy", "http_proxy"] {
            guard let value = env[name] else { continue }
            let scheme = URL(string: value.trimmed)?.scheme?.lowercased()
            if scheme != "http", scheme != "https" { env.removeValue(forKey: name) }
        }
        return env
    }
}

/// How long one of the system's tools (ditto, unzip, sqlite3, codesign, open) gets before it's stopped.
public let toolTimeout: TimeInterval = 120

/// Runs a command and returns its standard output; throws with its error output when it fails, or
/// when it's still going after `timeout` seconds (it's stopped then, so nothing waits on it for ever).
@discardableResult
public func runCapturing(_ executable: String, _ arguments: [String], timeout: TimeInterval = toolTimeout) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let out = Pipe(), err = Pipe()
    process.standardOutput = out
    process.standardError = err
    process.standardInput = FileHandle.nullDevice
    try process.run()
    // This blocks the thread it's called on until the tool has finished, and what it waits for mustn't
    // need a thread from the pool that thread came from: called from as many tasks as the Mac has
    // cores, there would be none left and nothing would ever finish. So the time limit has a queue of
    // its own, and the pipes are read on Foundation's (PipeReader).
    let stopped = Locked(false)
    DispatchQueue(label: "oatcake.tool-time-limit").asyncAfter(deadline: .now() + timeout) {
        guard process.isRunning else { return }
        stopped.value = true
        stopWithWhatItStarted(process)
    }
    // Both pipes are read as they fill, so a full pipe can't stall the tool.
    let outData = PipeReader(out), errData = PipeReader(err)
    process.waitUntilExit()
    let output = outData.read(), errors = errData.read()
    let name = URL(fileURLWithPath: executable).lastPathComponent
    if stopped.value { throw OatcakeError("\(name) took too long and was stopped.") }
    guard process.terminationStatus == 0 else {
        let cause = exitStatus(process.terminationStatus)
        let message = String(decoding: errors, as: UTF8.self).trimmed
        throw OatcakeError(message.isEmpty ? "\(name) exited \(process.terminationStatus)" : message, cause: cause)
    }
    return String(decoding: output, as: UTF8.self)
}

/**
 * Stops a process Oatcake started, and what that started in turn: asked to stop, then, if anything
 * is still going 5 seconds later, made to. Foundation starts each process as the leader of a process
 * group of its own, which what it starts joins, so the group's ID is the process's. macOS doesn't
 * give a new process a number in use as a group's ID, so while any of the group is left, the group
 * is only what it started; once all of it has gone, the number would have to come round again,
 * through every process ID, within those 5 seconds. A process that has left the group (a background
 * job of a shell with job control, something that made itself a daemon) isn't reached.
 */
func stopWithWhatItStarted(_ process: Process) {
    let group = process.processIdentifier
    // Never 0 or 1 as a group: a signal to group 0 goes to Oatcake's own group, and to -1 to every
    // process there is. A process that was never started has no number yet.
    guard group > 1 else { return }
    // No such group (it isn't the leader of one after all): the process alone, as before.
    if kill(-group, SIGTERM) != 0 { process.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + madeToStopAfter) {
        if kill(-group, SIGKILL) != 0, process.isRunning { kill(group, SIGKILL) }
    }
}

/// How long stopWithWhatItStarted gives what it asks to stop before it makes it.
let madeToStopAfter: TimeInterval = 5

/// Whether anything is left of the process group of a process Oatcake started (stopWithWhatItStarted
/// says why that's the process and what it started). Asked with signal 0, which delivers nothing;
/// never of group 0 or 1.
func groupIsRunning(_ group: pid_t) -> Bool { group > 1 && (kill(-group, 0) == 0 || errno == EPERM) }

/// What comes down a pipe, collected as it comes on Foundation's queues rather than read on a thread
/// that waits for it.
private final class PipeReader: @unchecked Sendable {
    private let handle: FileHandle
    private let lock = NSLock()
    private var data = Data()
    private let ended = DispatchSemaphore(value: 0)

    init(_ pipe: Pipe) {
        handle = pipe.fileHandleForReading
        handle.readabilityHandler = { [self] handle in
            let more = handle.availableData
            if more.isEmpty {
                handle.readabilityHandler = nil
                ended.signal()
            } else {
                lock.withLock { data.append(more) }
            }
        }
    }

    /// What came, once the process writing it has finished: all it wrote is in the pipe by then. Read
    /// to the pipe's end, or for a second at most when something it started still holds the pipe
    /// open (a program left running in the background), which could be for ever.
    func read() -> Data {
        if ended.wait(timeout: .now() + 1) == .timedOut { handle.readabilityHandler = nil }
        return lock.withLock { data }
    }
}

/// A value set on one thread and read on another, behind a lock.
final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    /// What was there, leaving nothing: of several that ask, one gets it.
    func take<Held>() -> Held? where Value == Held? {
        lock.withLock {
            defer { stored = nil }
            return stored
        }
    }
}

/// The process ID a file holds, when that process is still running and is `name` (isRunning, which
/// the recorder uses too, is RecorderContract's).
func runningPid(in file: URL, program name: String) -> pid_t? {
    guard let text = try? String(contentsOf: file, encoding: .utf8), let pid = pid_t(text.trimmed), isRunning(pid, program: name) else { return nil }
    return pid
}

/**
 * Looks every `interval` seconds at who this process's parent is, and calls `gone` once it isn't
 * `parent` any more: a helper whose Oatcake has quit or crashed is launchd's child from then on.
 * The look is made on a background queue, so it goes on while the helper works. It's here, and not
 * written out in the helper's main.swift, because a closure written at the top level there belongs
 * to the main thread, and Swift stops the process when one is run anywhere else: that ended every
 * analysis a second after it began. Keep what's returned for as long as the watch should last.
 */
public func whenParentChanges(from parent: pid_t = getppid(), every interval: TimeInterval = 1,
                              _ gone: @escaping @Sendable () -> Void) -> DispatchSourceTimer {
    let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    timer.schedule(deadline: .now() + interval, repeating: interval)
    timer.setEventHandler { if parentHasGone(from: parent, now: getppid()) { gone() } }
    timer.resume()
    return timer
}

/// Whether the Oatcake that started a helper has gone: the helper's parent is no longer the one it
/// started with, or that was launchd (process 1) already. A helper whose Oatcake went before the
/// helper first looked has launchd for a parent from the start, so its parent never changes after.
func parentHasGone(from parent: pid_t, now: pid_t) -> Bool { now != parent || parent == 1 }

/// What Oatcake's own program is run with to be one of its helpers rather than the app (the menu
/// bar's is MenuBarLink.flag). Each is followed by the recording's folder.
public enum HelperMode {
    /// Analyses one recording.
    public static let analyse = "--analyse"
    /// Transcribes a call while it's being recorded.
    public static let live = "--live"
    /// Lets the app that started it read the saved meetings over MCP (MCPServer).
    public static let mcp = "--mcp"
    /// Fetches a transcription model's speech models, for Settings › Models' Download now.
    public static let speechModels = "--speech-models"
}

/// A helper process with its output collected, line by line if wanted, without blocking a thread.
public enum ChildProcess {
    public struct Result: Sendable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
    }

    /// A helper that's running, for whoever started it to stop. Only stopping is offered, which is
    /// safe from any thread (it sends the process a signal, and does nothing once it has gone).
    public struct Handle: @unchecked Sendable {
        let process: Process
        public func terminate() { process.terminate() }
    }

    /**
     * Runs a helper to the end. It's over when the process has exited and both its pipes have said
     * end-of-file to their own readers: reading what was left from the termination handler instead
     * raced a reader that had the helper's last piece of output in hand, and lost its last line (an
     * analysis helper's reason for failing, say).
     */
    public static func run(_ executable: URL, _ arguments: [String], environment: [String: String] = ShellEnvironment.childEnvironment(),
                           onStart: (@Sendable (Handle) -> Void)? = nil, onLine: (@Sendable (String) -> Void)? = nil) async throws -> Result {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        let stdout = Pipe(), stderr = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr

        return try await withCheckedThrowingContinuation { continuation in
            let collected = Collected(onLine: onLine, continuation: continuation)
            stdout.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    collected.ended(.out)
                } else {
                    collected.appendOut(data)
                }
            }
            stderr.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    collected.ended(.err)
                } else {
                    collected.appendErr(data)
                }
            }
            process.terminationHandler = { p in
                collected.exited(p.terminationReason == .uncaughtSignal ? -p.terminationStatus : p.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                logFailure(.app, "Starting one of Oatcake's helpers", error)
                collected.failed(error)
                return
            }
            onStart?(Handle(process: process))
        }
    }

    // Sendable by its lock: output arrives on each pipe's own thread, and the exit on another.
    private final class Collected: @unchecked Sendable {
        enum Stream { case out, err }
        private let lock = NSLock()
        private let onLine: (@Sendable (String) -> Void)?
        private var continuation: CheckedContinuation<Result, Error>?
        private var outData = Data()
        private var errData = Data()
        private var lines = LineBuffer()
        private var open: Set<Stream> = [.out, .err]
        private var status: Int32?

        init(onLine: (@Sendable (String) -> Void)?, continuation: CheckedContinuation<Result, Error>) {
            self.onLine = onLine
            self.continuation = continuation
        }

        func appendOut(_ data: Data) {
            let complete = lock.withLock { () -> [String] in
                outData.append(data)
                return onLine == nil ? [] : lines.add(data)
            }
            complete.forEach { onLine?($0) }
        }

        func appendErr(_ data: Data) { lock.withLock { errData.append(data) } }

        /// A pipe has reached its end. Standard output's last line may have had no newline.
        func ended(_ pipe: Stream) {
            let last = lock.withLock { pipe == .out && onLine != nil ? lines.finish() : nil }
            if let last { onLine?(last) }
            finishIfDone { $0.open.remove(pipe) }
        }

        func exited(_ status: Int32) { finishIfDone { $0.status = status } }

        func failed(_ error: Error) {
            lock.withLock { () -> CheckedContinuation<Result, Error>? in
                defer { continuation = nil }
                return continuation
            }?.resume(throwing: error)
        }

        private func finishIfDone(_ change: (Collected) -> Void) {
            let done = lock.withLock { () -> (CheckedContinuation<Result, Error>, Result)? in
                change(self)
                guard open.isEmpty, let status, let continuation else { return nil }
                self.continuation = nil
                return (continuation, Result(status: status, stdout: String(decoding: outData, as: UTF8.self), stderr: String(decoding: errData, as: UTF8.self)))
            }
            done.map { $0.0.resume(returning: $0.1) }
        }
    }
}
