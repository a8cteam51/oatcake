import Foundation
import Darwin
import CoreFoundation

/**
 * Oatcake's MCP server: `Oatcake --mcp`, started by an app on this Mac that you've added it to, and
 * talking to that app alone over its standard input and output, one JSON-RPC message per line.
 * Nothing listens on the network, so there's no port another program could take and no token to
 * keep secret. It runs as you, and in the folders macOS guards (Documents, Desktop, iCloud Drive
 * and the like) it may read what macOS lets the app responsible for it read. Started by an MCP
 * client, as it's meant to be, that's the client, or for a command-line client such as Claude Code,
 * the terminal app it runs in. Started through `open` instead, it's an app in its own right, and has
 * the permissions you've given Oatcake.
 *
 * It reads the saved meeting documents (MeetingMCP), and only while Settings › Storage lets other
 * apps read them. While Settings lets them add to meetings too, it also ticks, unticks and adds
 * to-dos, adds a line to a meeting's notes and adds prep to an upcoming call (MCPAdditions); those
 * tools aren't even listed otherwise. The settings are read again for every tool call, so turning
 * either off, or choosing another Meetings folder, reaches a server that's already running.
 */
public final class MCPServer {
    /// Persisted with the user's opt-in, so a folder put in the Meetings folder's place isn't served.
    public struct RootIdentity: Codable, Equatable, Sendable {
        private let device: dev_t
        private let inode: ino_t
        private let birthSeconds: Int
        private let birthNanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            birthSeconds = info.st_birthtimespec.tv_sec
            birthNanoseconds = info.st_birthtimespec.tv_nsec
        }

        public static func approve(_ root: URL) throws -> Self {
            try MeetingMCP(root: root, approved: nil).identity
        }
    }

    static let versions = ["2025-11-25", "2025-06-18"]

    /// What a tool's argument has to be.
    private enum Kind: String {
        case string, boolean

        func holds(_ value: Any?) -> Bool {
            guard let value else { return false }
            switch self {
            case .string: return value is String
            // JSON's true and false, not a number that would also pass as one.
            case .boolean: return (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } == true
            }
        }
    }

    /// Each tool's arguments, in order, every one of them required but those in `optional`.
    private static let arguments: [String: [(String, Kind)]] = [
        "browse_meetings": [], "search_meetings": [("query", .string)], "read_meeting": [("path", .string)], "list_todos": [],
        "tick_todo": [("path", .string), ("text", .string), ("owner", .string), ("done", .boolean)], "add_todo": [("path", .string), ("text", .string)],
        "add_note": [("path", .string), ("text", .string)], "list_upcoming_calls": [], "add_prep_notes": [("event", .string), ("notes", .string)],
    ]
    private static let optional: [String: Set<String>] = ["tick_todo": ["owner"]]
    /// The tools that come with "Let other apps add to my meetings", listed and answered only while it's
    /// on. Listing upcoming calls is one: it's there to choose a call to add prep to, and the calendar
    /// isn't part of what reading meetings lets an app see.
    static let adding: Set<String> = ["tick_todo", "add_todo", "add_note", "list_upcoming_calls", "add_prep_notes"]
    /// The longest message read. A longer one is answered with an error and skipped.
    static let lineLimit = 1_048_576

    private let loadConfig: () -> Config?
    /// Oatcake's data folder, where prep notes and the calendars' caches are.
    private let data: URL
    /// For tests: runs after a tool has read (or added to) the folder and before its reply is made.
    private let beforeReply: () -> Void
    private var library: MeetingMCP?

    init(loadConfig: @escaping () -> Config?, data: URL = Paths.data, beforeReply: @escaping () -> Void = {}) {
        self.loadConfig = loadConfig
        self.data = data
        self.beforeReply = beforeReply
    }

    /// What to add to an app's MCP settings: Oatcake's own executable, run with --mcp.
    public static func configuration(executable: String) -> String {
        // Written out rather than serialised, so "command" comes before "args" as in clients' own examples.
        let quoted = { (text: String) in
            String(decoding: (try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
        }
        return """
            {
              "mcpServers": {
                "oatcake": {
                  "command": \(quoted(executable)),
                  "args": [\(quoted(HelperMode.mcp))]
                }
              }
            }
            """
    }

    /// Serves the app that started it until that app closes its end. Returns the exit status.
    public static func run() -> Int32 {
        // An app that goes away mid-reply ends the server through a failed write, not a signal.
        signal(SIGPIPE, SIG_IGN)
        MCPServer(loadConfig: { savedConfig() }).serve(input: FileHandle.standardInput.fileDescriptor,
                                                       output: FileHandle.standardOutput.fileDescriptor)
        return 0
    }

    /**
     * The settings as they're saved. Not Config.load: that repairs a file it can't read and writes
     * the defaults when there's none, and a server only reads.
     */
    static func savedConfig(_ file: URL = Paths.config) -> Config? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Config.self, from: data)
    }

    /// Reads messages a line at a time and answers each that asks for an answer, until end of input.
    func serve(input: Int32, output: Int32) {
        var buffer = Data()
        // The rest of a message that was too long, up to its newline.
        var skipping = false
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let tooLarge = Self.encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32600, "message": "Message too large"]])
        func send(_ reply: Data) -> Bool {
            let line = reply + Data([10])
            return line.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let n = Darwin.write(output, bytes.baseAddress! + sent, bytes.count - sent)
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { return false }
                    sent += n
                }
                return true
            }
        }
        while true {
            let count = read(input, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            buffer.append(contentsOf: chunk[0..<count])
            while let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[(newline + 1)...])
                if skipping { skipping = false; continue }
                let reply = line.count > Self.lineLimit ? tooLarge : respond(line)
                if let reply, !send(reply) { return }
            }
            if skipping {
                buffer.removeAll()
            } else if buffer.count > Self.lineLimit {
                buffer.removeAll()
                skipping = true
                if !send(tooLarge) { return }
            }
        }
        // A last message without its newline is still answered.
        if !skipping, let reply = respond(buffer) { _ = send(reply) }
    }

    /// One line of JSON. Paths keep their slashes as they are ("Projects/Launch", not "Projects\/Launch").
    private static func encode(_ value: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes)) ?? Data()
    }

    /// A tool as tools/list gives it, its arguments from `arguments`, each with what it's for (if said).
    /// One that changes a file says so, and that it never takes anything away.
    private static func tool(_ name: String, _ description: String, _ said: [String: String] = [:], changes: Bool = false, idempotent: Bool = false) -> [String: Any] {
        let args = arguments[name] ?? []
        var properties: [String: Any] = [:]
        for (key, kind) in args {
            properties[key] = said[key].map { ["type": kind.rawValue, "description": $0] } ?? ["type": kind.rawValue]
        }
        var schema: [String: Any] = ["type": "object", "additionalProperties": false, "properties": properties]
        let required = args.map(\.0).filter { optional[name]?.contains($0) != true }
        if !required.isEmpty { schema["required"] = required }
        let annotations: [String: Any] = changes
            ? ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": idempotent, "openWorldHint": false]
            : ["readOnlyHint": true, "openWorldHint": false]
        return ["name": name, "description": description, "inputSchema": schema, "annotations": annotations]
    }

    private static var tools: [[String: Any]] {
        let list = "The meeting's library-relative path, or \"\" for Oatcake's own list, as list_todos gives it."
        return [
            tool("browse_meetings", "List all folders and saved meetings, with their library-relative paths, titles, start times and any tags and category."),
            tool("search_meetings", "Find meetings containing all words in the query, across titles and meeting documents. Each has its path, title, start time and any tags and category."),
            tool("read_meeting", "Read a saved meeting's summary, transcript, notes and to-dos by its library-relative path."),
            tool("list_todos", "List open and completed to-dos, including Oatcake's standalone list."),
            tool("tick_todo", "Tick a to-do off, or untick it, in a meeting's to-dos or Oatcake's own list. If more than one to-do matches, nothing is changed and the error lists them: ask the user which one they mean. Only when the user asks.",
                 ["path": list, "text": "The to-do's text, exactly as list_todos gives it.",
                  "owner": "Whose to-do it is, as list_todos gives it (\"\" for one with no owner). Only needed when several to-dos there have the same text.",
                  "done": "true to tick it off, false to untick it."],
                 changes: true, idempotent: true),
            tool("add_todo", "Add an open to-do at the end of a meeting's to-dos or Oatcake's own list. Only when the user asks.",
                 ["path": list, "text": "One line. An owner and a due date can follow after dashes: Send the deck - Jane Doe - due Friday. A day's name counts from the day of the meeting (on Oatcake's own list, it's always the next one), so give any other day as its day and month. On Oatcake's own list, a to-do that names nobody is the user's."],
                 changes: true),
            tool("add_note", "Add a line at the end of a saved meeting's notes (the user's own notes, not the transcript), marked as added after the call. Only when the user asks.",
                 ["path": "The meeting's library-relative path.", "text": "One line."], changes: true),
            tool("list_upcoming_calls", "List the calendar's calls that haven't started or been recorded yet, through the end of tomorrow, with any prep notes they have. Only calendars connected by a private iCal address are read: calls on the Mac's own calendars aren't listed."),
            tool("add_prep_notes", "Add points to an upcoming call's prep notes, after any already there. They become the first lines of the call's notes when it's recorded. Only when the user asks.",
                 ["event": "The call's event, as list_upcoming_calls gives it.", "notes": "One point per line; bullets and numbers are dropped."],
                 changes: true),
        ]
    }

    /// The answer to one message, or nil for a notification (or a blank line), which gets none.
    func respond(_ line: Data) -> Data? {
        guard line.contains(where: { ![32, 9, 13].contains($0) }) else { return nil }
        guard let parsed = try? JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed) else {
            return Self.encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        let request = parsed as? [String: Any]
        let id = request?["id"]
        let validID = id == nil || id is String || (id as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() } == true
        func reply(_ key: String, _ value: [String: Any]) -> Data {
            Self.encode(["jsonrpc": "2.0", "id": (validID ? id : nil) ?? NSNull(), key: value])
        }
        guard validID, request?["jsonrpc"] as? String == "2.0", let method = request?["method"] as? String else {
            return reply("error", ["code": -32600, "message": "Invalid request"])
        }
        guard id != nil else { return nil }
        let params = request?["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            return reply("result", ["protocolVersion": Self.versions.contains(requested) ? requested : Self.versions[0],
                                    "serverInfo": ["name": "oatcake", "version": "1.0.0"], "capabilities": ["tools": [:]]])
        case "ping": return reply("result", [:])
        case "tools/list":
            // An app that may only read isn't shown how to add: the settings are read for this too.
            let adds = loadConfig().map { $0.mcpEnabled && $0.mcpWritesEnabled } == true
            return reply("result", ["tools": Self.tools.filter { adds || !Self.adding.contains($0["name"] as? String ?? "") }])
        case "tools/call":
            guard let name = params["name"] as? String, let spec = Self.arguments[name] else {
                return reply("error", ["code": -32602, "message": "Unknown or missing tool name"])
            }
            if let args = params["arguments"], !(args is [String: Any]) {
                return reply("error", ["code": -32602, "message": "Tool arguments must be an object"])
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            guard Set(args.keys).isSubset(of: spec.map(\.0)),
                  spec.allSatisfy({ key, kind in kind.holds(args[key]) || (args[key] == nil && Self.optional[name]?.contains(key) == true) }) else {
                return reply("error", ["code": -32602, "message": "Invalid tool arguments"])
            }
            return reply("result", toolResult(name, args))
        default: return reply("error", ["code": -32601, "message": "Method not found"])
        }
    }

    /// A tool's result, or why it can't be had, which the app shows to whoever asked.
    private func toolResult(_ name: String, _ args: [String: Any]) -> [String: Any] {
        func failure(_ text: String) -> [String: Any] { ["isError": true, "content": [["type": "text", "text": text]]] }
        let changed = "The Meetings folder has changed or can’t be read. Check it in Oatcake’s Settings › Storage, then turn “Let other apps read my meetings” off and on again."
        guard let config = loadConfig() else {
            return failure("Oatcake’s settings couldn’t be read. Open Oatcake and check Settings › Storage.")
        }
        guard config.mcpEnabled else {
            return failure("Reading meetings is turned off in Oatcake’s Settings › Storage (“Let other apps read my meetings”).")
        }
        // Asked for every call, not only when the tools are listed: an app that listed them before
        // this was turned off can't still use them.
        let adds = Self.adding.contains(name)
        if adds, !config.mcpWritesEnabled {
            return failure("Adding to meetings is turned off in Oatcake’s Settings › Storage (“Let other apps add to my meetings”).")
        }
        guard let approved = config.mcpApprovedRoot else { return failure(changed) }
        // Said, not answered with an empty list: "no to-dos" would read as nothing left to do.
        if ["list_todos", "tick_todo", "add_todo"].contains(name), !config.todosEnabled { return failure(MeetingMCP.todosOff) }
        let library: MeetingMCP
        if let open = self.library, open.serves(config.meetingsRoot, approved: approved) {
            library = open
        } else {
            self.library = nil
            guard let opened = try? MeetingMCP(root: config.meetingsRoot, approved: approved) else { return failure(changed) }
            self.library = opened
            library = opened
        }
        var outcome: Result<[String: Any], OatcakeError>?
        if library.rootStillSelected() {
            if adds {
                // Written by path, as the window writes, once the folder has been found to be the one approved.
                let additions = MCPAdditions(library: library, meetings: Meetings(root: config.meetingsRoot), config: config, data: data, now: Date())
                outcome = additions.call(name, args)
            } else {
                outcome = library.call(name, args, todos: config.todosEnabled).map { .success($0) }
            }
        }
        beforeReply()
        // Checked again after reading: a folder swapped in meanwhile mustn't have been read from.
        guard library.rootStillSelected() else {
            self.library = nil
            return failure(changed)
        }
        switch outcome {
        case .success(let result)?:
            return ["content": [["type": "text", "text": String(decoding: Self.encode(result), as: UTF8.self)]], "structuredContent": result]
        case .failure(let error)?: return failure(error.message)
        case nil: return failure("Invalid input or meeting unavailable.")
        }
    }
}
