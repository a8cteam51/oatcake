import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct ProcessTests {
    /// Oatcake's helpers (and the language model's server) don't get the calendar's private address.
    /// Given an environment rather than set in this process's own: setenv while other tests start
    /// processes and read it races in libc.
    @Test func childEnvironments() {
        let name = CalendarSource.environmentVariable
        let env = ShellEnvironment.childEnvironment([name: "https://calendar.example.com/private.ics", "PATH": "/usr/bin:/bin"])
        #expect(env == ["PATH": "/usr/bin:/bin"])
        #expect(ShellEnvironment.childEnvironment()["PATH"] == ProcessInfo.processInfo.environment["PATH"])
    }

    /// The helpers that fetch the speech models don't get a SOCKS proxy, which FluidAudio would use as
    /// an HTTP one (#391); an http:// or https:// one is theirs as it's meant. Everything else is as
    /// every helper has it, the calendar's address left out.
    @Test func speechModelEnvironments() {
        let calendar = CalendarSource.environmentVariable
        let socks = ShellEnvironment.speechModelEnvironment([
            "https_proxy": "socks5://localhost:8080", "http_proxy": "socks5h://127.0.0.1:1080",
            "HTTPS_PROXY": "socks5://localhost:8080", "PATH": "/usr/bin:/bin", calendar: "https://calendar.example.com/private.ics",
        ])
        // FluidAudio reads only the lower-case names, so the upper-case one is left for anything else.
        #expect(socks == ["HTTPS_PROXY": "socks5://localhost:8080", "PATH": "/usr/bin:/bin"])

        let http = ["https_proxy": "http://proxy.example:3128", "http_proxy": "HTTPS://proxy.example:3129"]
        #expect(ShellEnvironment.speechModelEnvironment(http) == http)
        // Another place to fetch the models from, which FluidAudio would take in place of Hugging Face, is left out.
        #expect(ShellEnvironment.speechModelEnvironment(["REGISTRY_URL": "https://registry.example.com", "MODEL_REGISTRY_URL": "https://models.example.com", "PATH": "/usr/bin"]) == ["PATH": "/usr/bin"])
        // No scheme, or not an address: FluidAudio can't use it either way.
        #expect(ShellEnvironment.speechModelEnvironment(["https_proxy": "proxy.example:3128", "http_proxy": ""]).isEmpty)
    }

    /// A helper notices that its Oatcake has gone, from a background queue, and isn't stopped for
    /// looking from there. While its parent is still its parent, nothing is said.
    @Test func helperNoticesItsParentGoing() async {
        let said = Locked(false)
        let same = whenParentChanges(every: 0.02) { said.value = true }
        // No process has this parent, so every look finds it changed.
        let looks = Locked(0)
        let gone = whenParentChanges(from: -1, every: 0.02) { looks.value += 1 }
        // Several looks, so the watch on the real parent has looked several times too. A watch that
        // never looks fails this, where waiting on it for ever would hang the whole run. A minute, not
        // a few seconds: on a build machine with three cores, tests beside this one have kept every
        // thread Swift's tasks run on busy for a quarter of a minute, and nothing here moved meanwhile.
        let giveUp = Date().addingTimeInterval(60)
        while looks.value < 5, Date() < giveUp { try? await Task.sleep(for: .milliseconds(20)) }
        gone.cancel()
        same.cancel()
        #expect(looks.value >= 5)
        #expect(!said.value)
    }

    /// A helper started just as Oatcake went is launchd's (process 1) from its first look, so its
    /// parent never changes: Oatcake has gone all the same.
    @Test func helperStartedAfterItsParentWent() {
        #expect(parentHasGone(from: 1, now: 1))
        #expect(parentHasGone(from: 4_321, now: 1))
        #expect(!parentHasGone(from: 4_321, now: 4_321))
    }

    /**
     * runCapturing, and how long it took, on a thread of its own: it holds the thread it's called on
     * until the tool has finished, and in a test that would be one of the few Swift's tasks share, which
     * the tests running beside it are waiting for. Timed there, so a busy machine that's slow to give
     * the test back a thread doesn't count.
     */
    private func timedRun(_ executable: String, _ arguments: [String], timeout: TimeInterval = toolTimeout) async -> (output: Result<String, any Error>, took: TimeInterval) {
        await offTaskThreads {
            let started = Date()
            let output = Result { try runCapturing(executable, arguments, timeout: timeout) }
            return (output, Date().timeIntervalSince(started))
        }
    }

    /// The system's tools are run with their output read, their failures said, and a limit on how long they get.
    @Test func runsTools() async throws {
        #expect(try await timedRun("/bin/echo", ["hello"]).output.get() == "hello\n")
        let failed = await timedRun("/usr/bin/false", [])
        #expect(throws: OatcakeError("false exited 1")) { try failed.output.get() }
        // What the tool said on its way out is the message.
        let missing = await timedRun("/bin/ls", ["/no/such/folder"])
        #expect(throws: OatcakeError.self) { try missing.output.get() }
        let slept = await timedRun("/bin/sleep", ["30"], timeout: 0.3)
        #expect(throws: OatcakeError("sleep took too long and was stopped.")) { try slept.output.get() }
        // Before the sleep would have ended by itself, with room for a busy build machine.
        #expect(slept.took < 25)
    }

    /// A tool that won't stop when it's asked to is stopped outright a few seconds later, and the wait
    /// for it ends even when something it started still holds its output open: here a `sleep` it
    /// left behind, which would hold it for 20 seconds. Without the outright stop the tool would go on
    /// for ever. What the tests start is stopped by its process ID.
    @Test func aToolThatWontStopIsStopped() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-tool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pids = dir.appendingPathComponent("pids")
        defer {
            stopStarted(pids)
            try? FileManager.default.removeItem(at: dir)
        }
        let stubborn = "trap '' TERM; echo $$ >> '\(pids.path)'; sleep 20 & echo $! >> '\(pids.path)'; while true; do wait; done"
        let stopped = await timedRun("/bin/sh", ["-c", stubborn], timeout: 0.3)
        #expect(throws: OatcakeError("sh took too long and was stopped.")) { try stopped.output.get() }
        #expect(stopped.took < 15)

        // Finished, with what it started still holding its output: what it printed is what it gives.
        let finished = await timedRun("/bin/sh", ["-c", "sleep 20 & echo $! >> '\(pids.path)'; echo started"])
        #expect(try finished.output.get() == "started\n")
        #expect(finished.took < 15)
    }

    /// Twice as many at once as there are processor cores, each from a task. Every thread Swift's tasks
    /// run on is then inside runCapturing, so nothing it waits for may need another of them: on a
    /// machine with few cores (a build machine has three) that used to stop the tests for good.
    @Test func manyAtOnce() async throws {
        let count = ProcessInfo.processInfo.activeProcessorCount * 2
        let outputs = try await withThrowingTaskGroup(of: String.self) { group in
            for i in 0..<count { group.addTask { try runCapturing("/bin/echo", ["\(i)"]) } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(outputs.count == count)
    }

    /// Lines a helper prints, as ChildProcess hands them over (from the pipe's own thread).
    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String] = []
        var lines: [String] { lock.withLock { all } }
        func add(_ line: String) { lock.withLock { all.append(line) } }
    }

    /// A helper's output arrives whole, its last line included, however close to its exit that line
    /// is printed: the analysis helper's reason for failing is its last line before it exits.
    @Test func helperOutputArrivesWhole() async throws {
        let sh = URL(fileURLWithPath: "/bin/sh")
        let script = #"i=0; while [ $i -lt 300 ]; do echo "line $i"; i=$((i+1)); done; echo "went wrong" >&2; printf '{"error":"x"}'; exit 3"#
        let expected = (0..<300).map { "line \($0)" } + [#"{"error":"x"}"#]
        for _ in 0..<150 {
            let heard = Heard()
            let result = try await ChildProcess.run(sh, ["-c", script], onLine: { heard.add($0) })
            #expect(result.status == 3 && result.stderr == "went wrong\n")
            #expect(heard.lines == expected)
            #expect(result.stdout == expected.joined(separator: "\n"))
        }
        // Without onLine, the output is still collected.
        let quiet = try await ChildProcess.run(sh, ["-c", "echo one; echo two"])
        #expect(quiet.status == 0 && quiet.stdout == "one\ntwo\n" && quiet.stderr.isEmpty)
    }

    /// A helper that's stopped, or ends on a signal, says so with the signal's number below zero; one
    /// that can't be started throws.
    @Test func helperStoppedOrMissing() async throws {
        let sh = URL(fileURLWithPath: "/bin/sh")
        let started = Date()
        // exec: the shell becomes sleep, so nothing else is left holding its output open.
        let stopped = try await ChildProcess.run(sh, ["-c", "exec sleep 30"], onStart: { $0.terminate() })
        // Before the sleep would have ended by itself, with room for a busy build machine.
        #expect(stopped.status == -SIGTERM && Date().timeIntervalSince(started) < 25)
        #expect(try await ChildProcess.run(sh, ["-c", "kill -KILL $$"]).status == -SIGKILL)
        await #expect(throws: (any Error).self) { try await ChildProcess.run(URL(fileURLWithPath: "/no/such/helper"), []) }
    }

    /// A pid file is only believed when the process is running and is the program it should be.
    @Test func whoseProcess() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-pid-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        var path = [CChar](repeating: 0, count: 4096)
        proc_pidpath(getpid(), &path, UInt32(path.count))
        let mine = URL(fileURLWithPath: path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }).lastPathComponent
        #expect(isRunning(getpid(), program: mine) && !isRunning(getpid(), program: "oatcake-recorder") && !isRunning(1, program: mine) && !isRunning(-5, program: mine))
        #expect(runningPid(in: file, program: mine) == nil)
        try "\(getpid())\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(runningPid(in: file, program: mine) == getpid() && runningPid(in: file, program: "llama-server") == nil)
        try "not a number".write(to: file, atomically: true, encoding: .utf8)
        #expect(runningPid(in: file, program: mine) == nil)
    }
}

/// Stops what a test's scripts started, by the process IDs they noted in `file`, one a line: those
/// still running and still `sh` or `sleep`, as a process ID can be given out again.
func stopStarted(_ file: URL) {
    let pids = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).compactMap { pid_t(String($0).trimmed) }
    for pid in pids where isRunning(pid, program: "sh") || isRunning(pid, program: "sleep") { kill(pid, SIGKILL) }
}

/// Whether a process the test started has gone, waiting up to `seconds` for it to.
func hasGone(_ pid: pid_t, within seconds: TimeInterval = 5) async -> Bool {
    let giveUp = Date().addingTimeInterval(seconds)
    while kill(pid, 0) == 0 || errno != ESRCH {
        if Date() > giveUp { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}
