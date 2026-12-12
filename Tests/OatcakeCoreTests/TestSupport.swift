// What the tests share: the fixtures, a stand-in for the model's server, and a Meetings folder to work in.

import AVFoundation
import Foundation
import Network
@testable import OatcakeCore
import Testing

func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
}

/// A small HTTP server on this Mac's own address, standing in for the language model's server (and
/// for the site a model is downloaded from). It answers each request with what `handler` returns.
// Sendable by its lock: the requests it has seen are added from the listener's threads.
final class StandIn: @unchecked Sendable {
    struct Request: Sendable {
        var path: String
        var headers: [String: String]
        var body: Data
        var json: [String: Any] { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:] }
        /// The system and user messages of a chat request.
        var messages: (system: String, user: String) {
            let all = json["messages"] as? [[String: Any]] ?? []
            func content(_ role: String) -> String { all.last { $0["role"] as? String == role }?["content"] as? String ?? "" }
            return (content("system"), content("user"))
        }
        /// None of the sampling settings Oatcake's own Qwen gets: a server of your own keeps its own.
        var leavesSampling: Bool { ["temperature", "top_p", "top_k", "min_p", "presence_penalty"].allSatisfy { json[$0] == nil } }
    }
    struct Response: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// No answer at all: the connection is closed before anything is sent, as a server that has
        /// stopped leaves it.
        var hangsUp = false
        /// The body sent a byte at a time, this many seconds apart, as a server that sends a little
        /// now and then does.
        var trickle: TimeInterval?
        /// A chat completion whose message is `content`.
        static func chat(_ content: String) -> Response {
            let json: [String: Any] = ["choices": [["message": ["role": "assistant", "content": content], "finish_reason": "stop"]]]
            return Response(body: try! JSONSerialization.data(withJSONObject: json))
        }
    }

    private let listener: NWListener
    private let handler: @Sendable (Request) -> Response
    private let lock = NSLock()
    private var seen: [Request] = []
    var requests: [Request] { lock.withLock { seen } }
    var port: Int { Int(listener.port?.rawValue ?? 0) }
    var address: String { "http://127.0.0.1:\(port)" }

    init(_ handler: @escaping @Sendable (Request) -> Response) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        self.handler = handler
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        let listener = listener
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    ready.resume()
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    ready.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: .global())
        }
    }

    deinit { listener.cancel() }

    /// A model server that answers each chat request with what `reply` returns.
    static func model(_ reply: @escaping @Sendable (Request) -> String) async throws -> StandIn {
        try await StandIn { .chat(reply($0)) }
    }

    /// Settings that send every request for the model here. Without suggested tags, which TagsTests
    /// turns on: the summary's other tests count its requests as they were before tags were asked for.
    var config: Config {
        var config = Config.defaults()
        config.myName = "John Doe"
        config.llm = LlmConfig(model: LlmConfig.ownServer)
        config.llm.own.baseUrl = address + "/v1"
        config.llm.own.model = "stand-in"
        config.tagsEnabled = false
        return config
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .global())
        // What has arrived so far: added to from whichever thread the connection calls back on.
        let buffer = Locked(Data())
        @Sendable func read() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, done, error in
                if let data { buffer.value += data }
                if let request = Self.parse(buffer.value) {
                    self.lock.withLock { self.seen.append(request) }
                    let response = self.handler(request)
                    guard !response.hangsUp else { return connection.cancel() }
                    var head = "HTTP/1.1 \(response.status) OK\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n"
                    for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
                    guard let pause = response.trickle else {
                        return connection.send(content: Data((head + "\r\n").utf8) + response.body, completion: .contentProcessed { _ in connection.cancel() })
                    }
                    @Sendable func send(_ rest: Data) {
                        guard let byte = rest.first else { return connection.cancel() }
                        connection.send(content: Data([byte]), completion: .contentProcessed { error in
                            guard error == nil else { return connection.cancel() }
                            DispatchQueue.global().asyncAfter(deadline: .now() + pause) { send(rest.dropFirst()) }
                        })
                    }
                    connection.send(content: Data((head + "\r\n").utf8), completion: .contentProcessed { _ in send(response.body) })
                } else if done || error != nil {
                    connection.cancel()
                } else {
                    read()
                }
            }
        }
        read()
    }

    /// A whole request, once all of it has arrived.
    private static func parse(_ data: Data) -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = String(line[line.index(after: colon)...]).trimmed
        }
        let body = data[end.upperBound...]
        guard body.count >= Int(headers["content-length"] ?? "0") ?? 0 else { return nil }
        let first = lines.first?.split(separator: " ") ?? []
        return Request(path: first.count > 1 ? String(first[1]) : "", headers: headers, body: Data(body))
    }
}

/// A Meetings folder for a test, with a way to put meetings in it.
struct TestMeetings {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-model-\(UUID().uuidString)")

    /// Made, as Oatcake makes a Meetings folder on a first run: it doesn't make one that isn't there.
    init() { try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }

    func write(_ rel: String, _ file: MeetingFile, _ text: String, meta: String = "{}") throws {
        let dir = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: dir.appendingPathComponent("meeting.json").path) {
            try meta.write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        }
        try text.write(to: dir.appendingPathComponent(file.rawValue), atomically: true, encoding: .utf8)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

/**
 * A made-up summary as long as one of a 35-minute call: `topics` headings, each with `points` bullet
 * points of about 30 words. Eight and three make about 720 words, the length docs/models.md gives
 * Qwen3.6 35B-A3B's (670–750); nine and four about 1,070, Qwen4's (939–1,134). `day` tells one
 * meeting's apart from another's.
 */
func longSummary(_ day: String, topics: Int = 8, points: Int = 3) -> String {
    let names = ["Jane Smith", "John Doe", "Joe Bloggs", "Richard Roe"]
    let subjects = ["Budget", "Hiring", "Launch date", "Supplier contract", "Office move", "Customer survey", "Training", "Website", "Pricing"]
    return (0..<topics).map { t in
        "## \(subjects[t])\n" + (0..<points).map { p in
            "- \(names[(t + p) % names.count]) said the \(subjects[t].lowercased()) work from \(day) needs step \(p + 1) settled before the review, with the figures checked and the notes shared with the team by Friday.\n"
        }.joined()
    }.joined(separator: "\n")
}

/// The words in a text, as a word count would have them.
func wordCount(_ text: String) -> Int { text.split { !$0.isLetter && !$0.isNumber }.count }

/**
 * Runs `body` while another writer changes `file` as the MCP server, another process, would: it takes
 * the lock on the Meetings folder `root` through its own handle (holdingFolderLock), reads the file,
 * and writes back what `change` makes of what it read once the change in `body` is seen waiting for
 * the lock, or is over, or has had a second. A change that waits its turn for the lock is still
 * waiting then, so it lands after the other writer's and keeps it. One that doesn't wait is over
 * first, which fails the test whatever the files say.
 * It's seen waiting by the folder being open twice in this process (openHandles): holdingFolderLock
 * keeps it open while it waits. Looked for every couple of milliseconds and needed for a fiftieth of
 * a second on end, so a quick look at the folder (listing it) isn't taken for it. On a quick machine a
 * change that waits is let go within a few hundredths of a second: it holds Meetings' own lock while
 * it waits, and every other test's change waits for that. The second only bounds a change that's
 * never seen waiting (well inside the two seconds after which holdingFolderLock goes ahead anyway),
 * and it's counted from when `body` starts, so a busy machine that's slow to start it doesn't let a
 * change that doesn't wait through.
 * On GCD's threads: the writers block, and Swift's own threads mustn't.
 */
func whileAnotherProcessChanges(_ file: URL, in root: URL, _ change: @escaping @Sendable (String) -> String,
                                sourceLocation: SourceLocation = #_sourceLocation,
                                _ body: @escaping @Sendable () throws -> Void) async throws {
    let (result, wentAhead) = await withCheckedContinuation { (done: CheckedContinuation<(Result<Void, any Error>, Bool), Never>) in
        DispatchQueue.global().async {
            let holding = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
            let wentAhead = Locked(false)
            let other = DispatchGroup()
            DispatchQueue.global().async(group: other) {
                holdingFolderLock(root) {
                    let read = readText(file)
                    holding.signal()
                    started.wait()
                    let giveUp = DispatchTime.now() + 1
                    var over = false, seenWaiting = 0
                    while !over, seenWaiting < 10, DispatchTime.now() < giveUp {
                        over = finished.wait(timeout: .now() + .milliseconds(2)) == .success
                        // Its own handle on the folder, and one more while the change waits for the lock.
                        seenWaiting = openHandles(on: root) > 1 ? seenWaiting + 1 : 0
                    }
                    try? writeAtomic(file, change(read))
                    // Over at any time while the lock was held.
                    wentAhead.value = over || finished.wait(timeout: .now()) == .success
                }
            }
            holding.wait()
            started.signal()
            let result = Result { try body() }
            finished.signal()
            other.wait()
            done.resume(returning: (result, wentAhead.value))
        }
    }
    #expect(!wentAhead, "It was done while another process held the lock on the Meetings folder.", sourceLocation: sourceLocation)
    try result.get()
}

/// How many handles this process has open on `folder`, known by its device and inode.
func openHandles(on folder: URL) -> Int {
    var wanted = stat(), info = stat()
    guard stat(folder.path, &wanted) == 0 else { return 0 }
    let size = MemoryLayout<proc_fdinfo>.stride
    let needed = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0)
    guard needed > 0 else { return 0 }
    // With room for a few opened since.
    var open = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / size + 16)
    let listed = Int(proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, &open, Int32(open.count * size))) / size
    return open.prefix(max(listed, 0)).filter {
        $0.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) && fstat($0.proc_fd, &info) == 0 && info.st_dev == wanted.st_dev && info.st_ino == wanted.st_ino
    }.count
}

/// For whileAnotherProcessChanges: meeting.json with `change` made to it, its other keys kept.
func changingJSON(_ change: @escaping @Sendable (inout [String: Any]) -> Void) -> @Sendable (String) -> String {
    { text in
        var json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
        change(&json)
        return String(decoding: (try? JSONSerialization.data(withJSONObject: json)) ?? Data(), as: UTF8.self)
    }
}

/// saveMeeting with the files it keeps besides the meeting (voiceprints.json, and the meetings waiting
/// for Reminders or a script) in `data`, the test's own folder. Left to its defaults, they'd be the
/// Mac's own data folder's.
@discardableResult
func saveMeeting(_ config: Config, _ rec: Recording, decisions: [String: Decision], folder: String, title: String? = nil,
                 unchecked: Bool = false, into existing: String? = nil, data: URL) throws -> String {
    try OatcakeCore.saveMeeting(config, rec, decisions: decisions, folder: folder, title: title, unchecked: unchecked, into: existing,
                                voiceprints: data.appendingPathComponent("voiceprints.json"),
                                todoReminders: data.appendingPathComponent("todo-reminders.json"),
                                afterSave: data.appendingPathComponent("after-save.json"))
}

/// meeting.json's time for `wallClock` ("2026-11-09 10:00") in the Mac's own time zone, which the
/// windows, Ask and the to-dos read a meeting's day in. A made-up meeting whose day is checked starts
/// there: the same hour in UTC is another day in a zone ten or more hours away.
func localISO(_ wallClock: String) -> String {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.calendar = gregorian
    format.timeZone = gregorian.timeZone
    format.dateFormat = "yyyy-MM-dd HH:mm"
    return isoString(format.date(from: wallClock)!)
}

func with<T>(_ value: T, _ change: (inout T) -> Void) -> T {
    var copy = value
    change(&copy)
    return copy
}
