// Sharing Oatcake's own model server: one job at a time, Ask's first. The server is a stand-in
// (StandIn) behind a program that stands in for llama.cpp's, never llama.cpp itself.

import Foundation
@testable import OatcakeCore
import Testing

@Suite struct ModelServerTests {
    /// Jobs that ask while another has the model have it in the order they asked, one at a time:
    /// only one request is ever sent at once.
    @Test func jobsTakeTurns() async throws {
        let desk = try await Desk()
        defer { desk.tidy() }
        let server = desk.server()
        let holding = Task { try await desk.ask(server, "A", ["hold"]) }
        try await desk.until { desk.seen == ["hold"] }
        var waiting: [Task<Void, Error>] = []
        for name in ["B", "C", "D"] {
            waiting.append(Task { try await desk.ask(server, name, [name]) })
            try await desk.until { desk.waits(name) }
        }
        desk.letGo()
        try await holding.value
        for each in waiting { try await each.value }
        #expect(desk.seen == ["hold", "B", "C", "D"])
        #expect(desk.mostAtOnce == 1)
        // Each was told what had the model while it waited, and when its turn came.
        #expect(desk.told("B") == [.behind("A"), .over])
        #expect(desk.told("D") == [.behind("A"), .behind("B"), .behind("C"), .over])
        await server.stop()
    }

    /// A question goes before the background work that's waiting, but doesn't cut into the job that
    /// has the model, and says what it's waiting for.
    @Test func askGoesFirst() async throws {
        let desk = try await Desk()
        defer { desk.tidy() }
        let server = desk.server()
        let holding = Task { try await desk.ask(server, "A", ["hold"]) }
        try await desk.until { desk.seen == ["hold"] }
        let b = Task { try await desk.ask(server, "B", ["B"]) }
        try await desk.until { desk.waits("B") }
        let c = Task { try await desk.ask(server, "C", ["C"]) }
        try await desk.until { desk.waits("C") }
        let question = Task { try await desk.ask(server, "Q", ["Q"], first: true) }
        try await desk.until { desk.waits("Q") }
        desk.letGo()
        for each in [holding, b, c, question] { try await each.value }
        #expect(desk.seen == ["hold", "Q", "B", "C"])
        #expect(desk.mostAtOnce == 1)
        #expect(desk.told("Q") == [.behind("A"), .over])
        await server.stop()
    }

    /// A question that waits says so in place of what it will do next ("Writing the answer"), with
    /// what the job that has the model is doing when it says; and goes ahead of the background work.
    @Test func aQuestionSaysWhatItWaitsFor() async throws {
        let desk = try await Desk()
        defer { desk.tidy() }
        let server = desk.server()
        let holding = Task { try await desk.ask(server, "writing the summary of “Weekly sync”", ["hold"]) }
        try await desk.until { desk.seen == ["hold"] }
        let names = Task { try await desk.ask(server, "B", ["B"]) }
        try await desk.until { desk.waits("B") }
        let steps = Locked<[String]>([])
        let question = Task {
            try await withModel(standInModel, context: 8_192, server: server, job: askJob { step in steps.value.append(step) }) { chat, _ in
                steps.value.append("Writing the answer")
                _ = try await chat.complete([ChatMessage("user", "Q")])
            }
        }
        try await desk.until { !steps.value.isEmpty }
        #expect(steps.value == ["Waiting for the language model, which is writing the summary of “Weekly sync”"])
        desk.letGo()
        for each in [holding, names, question] { try await each.value }
        // Its turn: no longer behind the summary, though a model to be started again would still be waited for.
        #expect(steps.value == ["Waiting for the language model, which is writing the summary of “Weekly sync”", "Waiting for the language model",
                                "Writing the answer"])
        #expect(desk.seen == ["hold", "Q", "B"])
        // Behind a job that doesn't say what it is, it says it's waiting.
        let said = Locked<[String]>([])
        askJob { step in said.value.append(step) }.waiting(.behind(nil))
        #expect(said.value == ["Waiting for the language model"])
        await server.stop()
    }

    /// A job keeps the model for all its requests: a question asked meanwhile comes after the last
    /// of them, not between them, so they're about the transcript the server has just read.
    @Test func aJobKeepsTheModelForItsRequests() async throws {
        let desk = try await Desk()
        defer { desk.tidy() }
        let server = desk.server()
        let summary = Task { try await desk.ask(server, "summary", ["hold", "to-dos", "chapters", "tags"]) }
        try await desk.until { desk.seen == ["hold"] }
        let question = Task { try await desk.ask(server, "Q", ["Q"], first: true) }
        try await desk.until { desk.waits("Q") }
        desk.letGo()
        try await summary.value
        try await question.value
        #expect(desk.seen == ["hold", "to-dos", "chapters", "tags", "Q"])
        await server.stop()
    }

    /// A job that stops waiting (its task is cancelled) leaves the queue: it's told so, sends
    /// nothing, and the one behind it has its turn.
    @Test func aWaiterThatGoesLeavesTheQueue() async throws {
        let desk = try await Desk()
        defer { desk.tidy() }
        let server = desk.server()
        let holding = Task { try await desk.ask(server, "A", ["hold"]) }
        try await desk.until { desk.seen == ["hold"] }
        let gone = Task { try await desk.ask(server, "B", ["B"]) }
        try await desk.until { desk.waits("B") }
        let c = Task { try await desk.ask(server, "C", ["C"]) }
        try await desk.until { desk.waits("C") }
        gone.cancel()
        await #expect(throws: CancellationError.self) { try await gone.value }
        #expect(desk.told("B") == [.behind("A"), .over])
        desk.letGo()
        try await holding.value
        try await c.value
        #expect(desk.seen == ["hold", "C"])
        await server.stop()
    }

    /// A job whose work fails gives the model back, and so does one whose server couldn't be started:
    /// the next job has its turn.
    @Test func aJobThatFailsGivesTheModelBack() async throws {
        let desk = try await Desk()
        defer { desk.tidy() }
        let server = desk.server()
        let failing = Task {
            try await withModel(standInModel, context: 8_192, server: server, job: desk.job("A")) { chat, _ in
                _ = try await chat.complete([ChatMessage("user", "hold")])
                throw OatcakeError("Something went wrong.")
            }
        }
        try await desk.until { desk.seen == ["hold"] }
        let next = Task { try await desk.ask(server, "B", ["B"]) }
        try await desk.until { desk.waits("B") }
        desk.letGo()
        await #expect(throws: OatcakeError("Something went wrong.")) { try await failing.value }
        try await next.value
        #expect(desk.seen == ["hold", "B"])
        await server.stop()

        // The first start fails (there's no such program); the job after it starts it.
        let starts = Locked(0)
        let unlucky = desk.server { model, context in
            starts.value += 1
            return starts.value == 1 ? (URL(fileURLWithPath: "/no/such/program"), []) : nil
        }
        await #expect(throws: (any Error).self) { try await desk.ask(unlucky, "C", ["C"]) }
        try await desk.ask(unlucky, "D", ["D"])
        #expect(desk.seen == ["hold", "B", "D"] && starts.value == 2)
        await unlucky.stop()
    }

    /// A job that needs a bigger window restarts the server when its turn comes, and the jobs waiting
    /// behind it go on: the one after it fits the bigger window, so it isn't restarted again.
    @Test func restartingForAnotherWindowWhileJobsWait() async throws {
        let desk = try await Desk()
        defer { desk.tidy() }
        let windows = Locked<[Int]>([])
        let server = desk.server { _, context in
            windows.value.append(context)
            return nil
        }
        let holding = Task { try await desk.ask(server, "A", ["hold"]) }
        try await desk.until { desk.seen == ["hold"] }
        let bigger = Task { try await desk.ask(server, "B", ["B"], context: 16_384) }
        try await desk.until { desk.waits("B") }
        let smaller = Task { try await desk.ask(server, "C", ["C"]) }
        try await desk.until { desk.waits("C") }
        desk.letGo()
        for each in [holding, bigger, smaller] { try await each.value }
        #expect(desk.seen == ["hold", "B", "C"])
        #expect(windows.value == [8_192, 16_384])
        #expect(desk.mostAtOnce == 1)
        await server.stop()
    }

    /// Started again for another window, or after it was stopped, the server that was running has
    /// gone before the next is started, so two models are never in memory at once: here each takes
    /// a third of a second to stop once it's asked to.
    @Test func theOldServerHasGoneBeforeTheNextStarts() async throws {
        let desk = try await Desk()
        let pids = desk.data.appendingPathComponent("pids")
        defer {
            stopStarted(pids)
            desk.tidy()
        }
        let slow = "echo $$ >> '\(pids.path)'; trap 'sleep 0.3; exit 0' TERM; while :; do sleep 0.05; done"
        // As each is started, whether those before it are still there.
        let stillThere = Locked<[Bool]>([])
        let server = desk.server { _, _ in
            stillThere.value += notedPids(pids).map { kill($0, 0) == 0 }
            return (URL(fileURLWithPath: "/bin/sh"), ["-c", slow])
        }
        try await desk.ask(server, "A", ["A"])
        try await desk.until { notedPids(pids).count == 1 }
        try await desk.ask(server, "B", ["B"], context: 16_384)
        try await desk.until { notedPids(pids).count == 2 }
        await server.stop()
        try await desk.ask(server, "C", ["C"])
        #expect(stillThere.value == [false, false, false])
        await server.stop()
    }

    /// The log keeps what the servers before said when one is started, cut to its end when it's long,
    /// and what a server said is read from where its own words begin.
    @Test func theLogKeepsWhatWasSaidBefore() async throws {
        let desk = try await Desk()
        let pids = desk.data.appendingPathComponent("pids")
        defer {
            stopStarted(pids)
            desk.tidy()
        }
        let log = desk.data.appendingPathComponent("model-server.log")
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        // Nothing before: nothing kept, and no line about starting again.
        #expect(ModelServer.keepLog(log, now: now) == 0)
        #expect(try Data(contentsOf: log).isEmpty)
        // Something short: all of it, then the line, then this server's own.
        try Data("the first said this\nand stopped without a new line".utf8).write(to: log)
        var from = ModelServer.keepLog(log, now: now)
        var text = try String(contentsOf: log, encoding: .utf8)
        #expect(text == "the first said this\nand stopped without a new line\n--- Oatcake started the server again, \(isoString(now)) ---\n")
        #expect(from == UInt64(text.utf8.count))
        // More than is kept: its end, from the start of a line.
        let lines = (1...200).map { "line \($0) of what an earlier server said" }.joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: log)
        from = ModelServer.keepLog(log, atMost: 1_000, now: now)
        text = try String(contentsOf: log, encoding: .utf8)
        #expect(text.hasPrefix("line ") && text.contains("line 200 of") && !text.contains("line 100 of") && from <= 1_100 && from == UInt64(text.utf8.count))

        // A server started twice: the first one's words are still in the log, before the second's.
        let server = desk.server { _, context in
            (URL(fileURLWithPath: "/bin/sh"), ["-c", "echo $$ >> '\(pids.path)'; echo 'window of \(context)'; exec /bin/sleep 600"])
        }
        try FileManager.default.removeItem(at: log)
        // Each stand-in is given until its line is in the log: a busy build machine can take a while
        // to start a shell, and the first would otherwise be stopped before it had said anything.
        func logged() -> String { (try? String(contentsOf: log, encoding: .utf8)) ?? "" }
        try await desk.ask(server, "A", ["A"])
        try await desk.until { logged().contains("window of 8192\n") }
        try await desk.ask(server, "B", ["B"], context: 16_384)
        try await desk.until { logged().contains("window of 16384\n") }
        let said = logged().components(separatedBy: "\n").filter { $0.hasPrefix("window of") || $0.hasPrefix("---") }
        #expect(said.count == 3 && said[0].hasPrefix("window of") && said[1].hasPrefix("--- Oatcake started the server again") && said[2] == "window of 16384")
        await server.stop()
    }

    /// A copy with no llama.cpp to start (one straight from `swift build`, or the benchmark started by
    /// hand) says so and leaves the server another copy has running, and its note, alone. The test
    /// runner is such a copy (ModelServer.binary finds it none).
    @Test func aCopyWithNoServerLeavesAnothersAlone() async throws {
        let desk = try await Desk()
        // Another copy's server: known by its program's name, which this copy of /bin/sleep has.
        let program = desk.data.appendingPathComponent("llama-server"), note = desk.data.appendingPathComponent("model-server.pid")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: program)
        // Signed again, ad hoc: macOS won't run a copy of its own program under Apple's signature.
        try runCapturing("/usr/bin/codesign", ["--force", "--sign", "-", program.path])
        let anothers = Process()
        anothers.executableURL = program
        anothers.arguments = ["120"]
        try anothers.run()
        defer {
            if anothers.isRunning { anothers.terminate() }
            desk.tidy()
        }
        try writeAtomic(note, "\(anothers.processIdentifier)\n")
        let server = ModelServer(data: desk.data, models: desk.data, standIn: nil)
        try #require(ModelServer.binary == nil && runningPid(in: note, program: "llama-server") == anothers.processIdentifier)
        await #expect { _ = try await server.lease(standInModel, context: 8_192) } throws: { error in
            error.localizedDescription.hasPrefix("This copy of Oatcake was built without llama.cpp")
        }
        // Asked to stop, it goes within moments.
        try await Task.sleep(for: .milliseconds(200))
        #expect(anothers.isRunning && FileManager.default.fileExists(atPath: note.path))
        // This is what stops it: the clean-up at launch, or by a copy that has a server to start.
        ModelServer.stopLeftover(in: desk.data)
        #expect(await hasGone(anothers.processIdentifier))
    }

    /// However Oatcake ends, the server goes with it: here a stand-in for Oatcake starts the watcher
    /// as ModelServer does, holding the only other end of its pipe, and is stopped outright (as by
    /// Force Quit or a crash, with no chance to tidy up).
    @Test func theServerGoesWhenOatcakeDoes() async throws {
        let desk = try await Desk()
        let pidFile = desk.data.appendingPathComponent("model-server.pid")
        let watcherPid = desk.data.appendingPathComponent("watcher.pid")
        let pipe = desk.data.appendingPathComponent("pipe")
        let oatcake = Process()
        defer {
            if oatcake.isRunning { kill(oatcake.processIdentifier, SIGKILL) }
            stopStarted(pidFile)
            stopStarted(watcherPid)
            desk.tidy()
        }
        #expect(mkfifo(pipe.path, 0o600) == 0)
        oatcake.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The watcher reads the pipe; the stand-in opens the other end only once it has started it,
        // so the watcher hasn't a copy, and keeps it while it waits.
        oatcake.arguments = ["-c", #"/bin/sh -c "$1" model-server "$2" /bin/sleep 120 < "$3" & echo $! > "$4"; exec 4> "$3"; exec /bin/sleep 120"#,
                             "oatcake", ModelServer.watcher, pidFile.path, pipe.path, watcherPid.path]
        try oatcake.run()
        try await desk.until { notedPids(pidFile).count == 1 && notedPids(watcherPid).count == 1 }
        let (server, watcher) = (notedPids(pidFile)[0], notedPids(watcherPid)[0])
        // The watcher notes the server's process ID as it starts it, a moment before that is /bin/sleep.
        try await desk.until { isRunning(server, program: "sleep") }
        #expect(kill(oatcake.processIdentifier, SIGKILL) == 0)
        #expect(await hasGone(server))
        #expect(await hasGone(watcher))
    }

    /// ModelServer starts its server under the watcher, holding the other end of its pipe: when that
    /// closes, as it does when Oatcake ends, the server and the watcher go. The note of its process
    /// ID, for the clean-up at the next launch, is the server's own. Stopped, both go too.
    @Test func theServerRunsUnderTheWatcher() async throws {
        let desk = try await Desk()
        let pidFile = desk.data.appendingPathComponent("model-server.pid")
        // Each stand-in notes what it runs under (the watcher) and becomes /bin/sleep.
        let watchers = desk.data.appendingPathComponent("watchers")
        defer {
            stopStarted(pidFile)
            stopStarted(watchers)
            desk.tidy()
        }
        let server = desk.server { _, _ in
            (URL(fileURLWithPath: "/bin/sh"), ["-c", "echo $PPID >> '\(watchers.path)'; exec /bin/sleep 120"])
        }
        try await desk.ask(server, "A", ["A"])
        try await desk.until { notedPids(pidFile).count == 1 && notedPids(watchers).count == 1 }
        let (first, firstWatcher) = (notedPids(pidFile)[0], notedPids(watchers)[0])
        try await desk.until { isRunning(first, program: "sleep") }
        #expect(first != firstWatcher)
        await server.closeOatcakesEnd()
        #expect(await hasGone(first))
        #expect(await hasGone(firstWatcher))
        #expect(await !server.isRunning)

        try await desk.ask(server, "B", ["B"])
        try await desk.until { notedPids(pidFile).count == 1 && notedPids(pidFile) != [first] && notedPids(watchers).count == 2 }
        let (second, secondWatcher) = (notedPids(pidFile)[0], notedPids(watchers)[1])
        await server.stop()
        #expect(await hasGone(second))
        #expect(await hasGone(secondWatcher))
    }

    /// A server that has ended by itself isn't sent anything when it's stopped later, and leaves no
    /// note of its process ID for stopLeftover: once it has gone, the system may give its number to
    /// another program. Here a process the stand-in leaves behind in its group stands in for that
    /// program, holding the group's number. A server still running is stopped as before, with what
    /// it started.
    @Test func aServerThatHasEndedIsNotSignalled() async throws {
        let desk = try await Desk()
        let pidFile = desk.data.appendingPathComponent("model-server.pid")
        let left = desk.data.appendingPathComponent("left")
        defer {
            stopStarted(left)
            stopStarted(pidFile)
            desk.tidy()
        }
        let ends = Locked(true)
        let server = desk.server { _, _ in
            (URL(fileURLWithPath: "/bin/sh"), ["-c", "/bin/sleep 120 & echo $! >> '\(left.path)'; " + (ends.value ? "exit 0" : "exec /bin/sleep 120")])
        }
        try await desk.ask(server, "A", ["A"])
        try await desk.until { notedPids(left).count == 1 }
        let other = notedPids(left)[0]
        let giveUp = Date().addingTimeInterval(60)
        while await server.isRunning, Date() < giveUp { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await !server.isRunning)
        #expect(!FileManager.default.fileExists(atPath: pidFile.path))
        await server.stop()
        #expect(await !hasGone(other, within: 1))
        if isRunning(other, program: "sleep") { kill(other, SIGKILL) }
        #expect(await hasGone(other))

        ends.value = false
        try await desk.ask(server, "B", ["B"])
        try await desk.until { notedPids(left).count == 2 && notedPids(pidFile).count == 1 }
        let (running, started) = (notedPids(pidFile)[0], notedPids(left)[1])
        try await desk.until { isRunning(running, program: "sleep") }
        await server.stop()
        #expect(await hasGone(running))
        #expect(await hasGone(started))
    }
}

/// The process IDs a test's stand-ins noted in `file`, one a line.
func notedPids(_ file: URL) -> [pid_t] {
    ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).compactMap { pid_t(String($0)) }
}

/// A model like Qwen3 4B, for a server whose program is a stand-in: windows up to 32,768 aren't stretched.
let standInModel: LocalModel = {
    let like = LocalModels.find("qwen3-4b")!
    return LocalModel(id: "stand-in", title: "Stand-in model", detail: "", file: "stand-in.gguf", url: "https://example.com/stand-in.gguf",
                      sha256: "", bytes: 0, baseMemory: 1, memoryPerThousandTokens: 0.1, nativeContext: like.nativeContext,
                      thinking: like.thinking, direct: like.direct, replyTokens: like.replyTokens, legacy: false, reasoning: like.reasoning)
}()

/**
 * A stand-in for the model that notes each request's message, in the order they come, and how many
 * it had at once; and holds a request whose message is "hold" until it's let go (or a minute has
 * passed, so a test that fails can't hang the run). The jobs that ask it note what they're told
 * while they wait.
 */
final class Desk: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = []
    private var atOnce = 0
    private var most = 0
    private var notes: [String: [ModelWait]] = [:]
    private let held = DispatchSemaphore(value: 0)
    private var standIn: StandIn!
    /// The server's notes (its process ID and log), in a folder of the test's own, with a space in
    /// its name as Oatcake's own has (Application Support).
    let data = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake server \(UUID().uuidString)")

    var seen: [String] { lock.withLock { messages } }
    var mostAtOnce: Int { lock.withLock { most } }
    func told(_ job: String) -> [ModelWait] { lock.withLock { notes[job] ?? [] } }
    /// Whether the job is waiting its turn: it has been told so, and not yet that it's over.
    func waits(_ job: String) -> Bool { lock.withLock { notes[job]?.last.map { $0 != .over } ?? false } }

    init() async throws {
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        standIn = try await StandIn { [weak self] request in
            guard let self else { return .chat("") }
            let message = request.messages.user
            lock.withLock {
                messages.append(message)
                atOnce += 1
                most = max(most, atOnce)
            }
            if message == "hold" { _ = held.wait(timeout: .now() + 60) }
            lock.withLock { atOnce -= 1 }
            return .chat("Done: \(message)")
        }
    }

    func letGo() { held.signal() }

    func tidy() { try? FileManager.default.removeItem(at: data) }

    /// A model server whose program is `/bin/sleep`, left running until it's stopped (or for two
    /// minutes, should a test fail before it stops it), answering here. `starting` is told each time
    /// it's started, and may give another program to start instead, with its arguments.
    func server(starting: @escaping @Sendable (LocalModel, Int) -> (URL, [String])? = { _, _ in nil }) -> ModelServer {
        let chat = LocalChat(baseUrl: standIn.address + "/v1", model: "stand-in")
        return ModelServer(data: data, standIn: { model, context in
            let (program, arguments) = starting(model, context) ?? (URL(fileURLWithPath: "/bin/sleep"), ["120"])
            return (program, arguments, chat)
        })
    }

    /// The job a test's `name` stands for: it notes what it's told while it waits.
    func job(_ name: String, first: Bool = false) -> ModelJob {
        ModelJob(doing: name, first: first) { [self] wait in lock.withLock { notes[name, default: []].append(wait) } }
    }

    /// Has the model for job `name`, and sends it each of `messages` in turn.
    func ask(_ server: ModelServer, _ name: String, _ messages: [String], first: Bool = false, context: Int = 8_192) async throws {
        try await withModel(standInModel, context: context, server: server, job: job(name, first: first)) { chat, _ in
            for message in messages { _ = try await chat.complete([ChatMessage("user", message)]) }
        }
    }

    /// Waits until `done` is true, for a minute at most: on a build machine with three cores, other
    /// tests can keep every thread busy for a while. Throws if it never is.
    func until(_ done: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let giveUp = Date().addingTimeInterval(60)
        while !done() {
            guard Date() < giveUp else {
                Issue.record("It never happened.", sourceLocation: sourceLocation)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
