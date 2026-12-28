import Foundation
import Testing
@testable import OatcakeCore

struct MCPTests {
    @Test func settingDefaultsOffAndRoundTrips() throws {
        var config = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        #expect(!config.mcpEnabled && !config.mcpWritesEnabled && !Config.defaults().mcpWritesEnabled)
        config.mcpEnabled = true
        config.mcpWritesEnabled = true
        let restored = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config))
        #expect(restored.mcpEnabled && restored.mcpWritesEnabled)
    }

    @Test func configurationNamesTheExecutableAndFlag() throws {
        let json = MCPServer.configuration(executable: "/Applications/Oatcake.app/Contents/MacOS/Oatcake")
        let parsed = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let server = try #require((parsed["mcpServers"] as? [String: Any])?["oatcake"] as? [String: Any])
        #expect(server["command"] as? String == "/Applications/Oatcake.app/Contents/MacOS/Oatcake")
        #expect(server["args"] as? [String] == ["--mcp"])
        #expect(server.count == 2)
        #expect(try #require(json.range(of: "\"command\"")).lowerBound < (try #require(json.range(of: "\"args\""))).lowerBound)
        // A path that needs escaping still makes valid JSON.
        let odd = MCPServer.configuration(executable: #"/Users/jane "doe"/Oatcake.app/Contents/MacOS/Oatcake"#)
        let oddServer = (try #require(JSONSerialization.jsonObject(with: Data(odd.utf8)) as? [String: Any]))["mcpServers"] as? [String: Any]
        #expect((oddServer?["oatcake"] as? [String: Any])?["command"] as? String == #"/Users/jane "doe"/Oatcake.app/Contents/MacOS/Oatcake"#)
    }

    /// A Meetings folder with one meeting, a nested folder, and the things that mustn't be read:
    /// a draft, a backup inside a meeting, a symlinked folder and a symlinked file pointing outside.
    private struct Library {
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var root: URL { fixture.appendingPathComponent("Meetings") }
        var outside: URL { fixture.appendingPathComponent("Private") }
        /// Oatcake's data folder: prep notes and the calendars' caches.
        var data: URL { fixture.appendingPathComponent("Data") }

        init() throws {
            let fm = FileManager.default
            let meeting = root.appendingPathComponent("Projects/Launch")
            try fm.createDirectory(at: meeting, withIntermediateDirectories: true)
            try fm.createDirectory(at: outside, withIntermediateDirectories: true)
            try write("meeting.json", #"{"title":"Launch review","startedAt":"2026-11-20T14:00:00Z"}"#, in: meeting)
            try write("summary.md", "Launch approved\n\n## Your notes\n\nBudget approved\n", in: meeting)
            try (Data("Jane Doe: Schedule the launch".utf8) + Data([255])).write(to: meeting.appendingPathComponent("transcript.md"))
            try write("notes.md", "Budget approved", in: meeting)
            try write("todo.md", "- [ ] Send agenda\n- [x] Close review", in: meeting)
            try write("todo.md", "- [x] Read notes", in: root)
            try write("draft.md", "PRIVATE DRAFT", in: meeting)
            let backup = meeting.appendingPathComponent("Backup")
            try fm.createDirectory(at: backup, withIntermediateDirectories: false)
            try write("meeting.json", "{}", in: backup)
            try fm.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: false)
            try write("meeting.json", "{}", in: root.appendingPathComponent(".hidden"))
            try write("meeting.json", "{}", in: outside)
            try write("summary.md", "PRIVATE EXTERNAL", in: outside)
            try fm.createSymbolicLink(at: root.appendingPathComponent("Outside"), withDestinationURL: outside)
            try fm.createDirectory(at: root.appendingPathComponent("Linked"), withIntermediateDirectories: false)
            try write("meeting.json", "{}", in: root.appendingPathComponent("Linked"))
            try fm.createSymbolicLink(at: root.appendingPathComponent("Linked/notes.md"), withDestinationURL: outside.appendingPathComponent("summary.md"))
        }

        func write(_ file: String, _ text: String, in dir: URL) throws {
            try text.write(to: dir.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }

        func remove() { try? FileManager.default.removeItem(at: fixture) }

        func config(enabled: Bool = true, writes: Bool = false, approved: MCPServer.RootIdentity?) -> Config {
            var config = Config.defaults()
            config.myName = "Joe Bloggs"
            config.outputDir = root.path
            config.mcpEnabled = enabled
            config.mcpWritesEnabled = writes
            config.mcpApprovedRoot = approved
            return config
        }

        func read(_ file: String, in dir: URL) -> String? { try? String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8) }
        var meeting: URL { root.appendingPathComponent("Projects/Launch") }
    }

    /// Runs the server over the real line transport: each request on its own line, end of input after
    /// the last. Returns the lines it wrote.
    private func session(_ server: MCPServer, _ requests: [String], raw: Data? = nil) throws -> [String] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("in"), output = dir.appendingPathComponent("out")
        try (raw ?? Data(requests.map { $0 + "\n" }.joined().utf8)).write(to: input)
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let reading = try FileHandle(forReadingFrom: input), writing = try FileHandle(forWritingTo: output)
        server.serve(input: reading.fileDescriptor, output: writing.fileDescriptor)
        try reading.close()
        try writing.close()
        let text = try String(contentsOf: output, encoding: .utf8)
        #expect(text.isEmpty || text.hasSuffix("\n"))
        return text.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init)
    }

    private func call(_ id: Int, _ name: String, _ arguments: String = "{}") -> String {
        #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#
    }

    private func result(_ line: String) throws -> [String: Any] {
        let rpc = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        return try #require(rpc["result"] as? [String: Any])
    }

    private func text(_ line: String) throws -> String {
        let content = try #require(try result(line)["content"] as? [[String: Any]])
        return try #require(content.first?["text"] as? String)
    }

    private func failed(_ line: String) throws -> Bool { try result(line)["isError"] as? Bool == true }

    private let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#

    @Test func stdioSessionAndLibraryBoundary() throws {
        let library = try Library()
        defer { library.remove() }
        let config = library.config(approved: try MCPServer.RootIdentity.approve(library.root))
        let server = MCPServer(loadConfig: { config })
        let lines = try session(server, [
            initialize,
            initialize.replacingOccurrences(of: "2025-11-25", with: "2025-06-18").replacingOccurrences(of: #""id":1"#, with: #""id":2"#),
            initialize.replacingOccurrences(of: "2025-11-25", with: "2025-03-26").replacingOccurrences(of: #""id":1"#, with: #""id":3"#),
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            "",
            #"{"jsonrpc":"2.0","id":"list","method":"tools/list"}"#,
            call(5, "browse_meetings"),
            call(6, "search_meetings", #"{"query":"budget agenda"}"#),
            call(7, "search_meetings", #"{"query":"PRIVATE"}"#),
            call(8, "read_meeting", #"{"path":"Projects/Launch"}"#),
            call(9, "list_todos"),
            "{not json",
            #"{"jsonrpc":"2.0","id":true,"method":"tools/list"}"#,
            #"{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"list_todos","arguments":[]}}"#,
            call(11, "write_meeting"),
            call(12, "list_todos", #"{"filter":"open"}"#),
            #"{"jsonrpc":"2.0","id":13,"method":"resources/list"}"#,
            #"{"jsonrpc":"2.0","id":14,"method":"ping"}"#,
        ])
        // One line for every message with an id, none for the notification or the blank line.
        #expect(lines.count == 16)
        guard lines.count == 16 else { return }
        #expect(lines[0].contains(#""protocolVersion":"2025-11-25""#))
        #expect(lines[1].contains(#""protocolVersion":"2025-06-18""#))
        #expect(lines[2].contains(#""protocolVersion":"2025-11-25""#))
        #expect(["browse_meetings", "search_meetings", "read_meeting", "list_todos"].allSatisfy { lines[3].contains($0) })
        #expect(lines[3].contains(#""id":"list""#))
        let tree = try text(lines[4])
        #expect(tree.contains("Projects/Launch") && !tree.contains("Outside") && !tree.contains("Backup") && !tree.contains(".hidden"))
        #expect(try text(lines[5]).contains("Projects/Launch"))
        #expect(try !text(lines[6]).contains("Linked"))
        let read = try text(lines[7])
        #expect(["Launch approved", "Schedule the launch", "Budget approved", "Send agenda"].allSatisfy { read.contains($0) })
        #expect(!read.contains("PRIVATE DRAFT"))
        // Your notes are given once, as the notes: the summary comes without its copy of them.
        #expect(read.components(separatedBy: "Budget approved").count == 2 && !read.contains("Your notes"))
        let structured = try #require(try result(lines[8])["structuredContent"] as? [String: Any])
        let items = try #require(structured["todos"] as? [[String: Any]])
        #expect(items.count == 3)
        for (text, done, path) in [("Send agenda", false, "Projects/Launch"), ("Close review", true, "Projects/Launch"), ("Read notes", true, "")] {
            #expect(items.contains { $0["text"] as? String == text && $0["done"] as? Bool == done && $0["path"] as? String == path })
        }
        #expect(lines[9].contains("-32700") && lines[9].contains(#""id":null"#))
        #expect(lines[10].contains("-32600"))
        #expect(lines[11].contains("-32602"))
        #expect(lines[12].contains("-32602"))
        #expect(lines[13].contains("-32602"))
        #expect(lines[14].contains("-32601"))
        #expect(lines[15].contains(#""id":14"#) && lines[15].contains(#""result":{}"#))
        // The last message is answered even without its newline.
        #expect(try session(server, [], raw: Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8)).count == 1)

        // Nothing outside the folder, nothing hidden, nothing past a meeting, nothing through a link.
        let refused = try session(server, [
            #"{"path":"../Private"}"#, #"{"path":"/etc"}"#, #"{"path":"Outside"}"#, #"{"path":".hidden"}"#,
            #"{"path":"Projects/Launch/Backup"}"#, #"{"path":"Projects/́Launch"}"#, #"{"path":""}"#, #"{"path":"Projects//Launch"}"#,
        ].enumerated().map { call($0.offset, "read_meeting", $0.element) })
        #expect(refused.count == 8)
        #expect(try refused.allSatisfy(failed))
        let linked = try session(server, [call(1, "read_meeting", #"{"path":"Linked"}"#)])
        #expect(try !failed(linked[0]) && !text(linked[0]).contains("PRIVATE EXTERNAL"))
    }

    /// With Collect to-dos off, an app is shown no more of them than the window shows: they're left out
    /// of what's read and searched, and the list says they're turned off. Back on, they're back.
    @Test func followsCollectTodos() throws {
        let library = try Library()
        defer { library.remove() }
        var current = library.config(approved: try MCPServer.RootIdentity.approve(library.root))
        current.todosEnabled = false
        let server = MCPServer(loadConfig: { current })
        let requests = [call(1, "read_meeting", #"{"path":"Projects/Launch"}"#), call(2, "search_meetings", #"{"query":"agenda"}"#),
                        call(3, "search_meetings", #"{"query":"budget"}"#), call(4, "list_todos")]
        let off = try session(server, requests)
        #expect(off.count == 4)
        guard off.count == 4 else { return }
        #expect(try text(off[0]).contains("Launch approved") && !text(off[0]).contains("Send agenda"))
        #expect(try !text(off[1]).contains("Projects/Launch") && text(off[2]).contains("Projects/Launch"))
        #expect(try failed(off[3]) && text(off[3]).contains("Collect to-dos") && !off[3].contains("Send agenda"))

        current.todosEnabled = true
        let on = try session(server, requests)
        #expect(try text(on[0]).contains("Send agenda") && text(on[1]).contains("Projects/Launch") && !failed(on[3]))
    }

    /// The settings are read for every call: off, unreadable, or not approved, nothing is read.
    @Test func offOrUnapprovedReadsNothing() throws {
        let library = try Library()
        defer { library.remove() }
        let approved = try MCPServer.RootIdentity.approve(library.root)
        var current: Config? = library.config(enabled: false, approved: approved)
        let server = MCPServer(loadConfig: { current })
        let browse = call(1, "browse_meetings")

        let off = try session(server, [initialize, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#, browse])
        #expect(off.count == 3 && off[0].contains("protocolVersion") && off[1].contains("browse_meetings"))
        #expect(try failed(off[2]) && text(off[2]).contains("turned off") && !off[2].contains("Projects"))

        current = nil
        #expect(try text(session(server, [browse])[0]).contains("settings couldn’t be read"))

        current = library.config(approved: nil)
        let unapproved = try session(server, [browse])[0]
        #expect(try failed(unapproved) && !unapproved.contains("Projects"))

        current = library.config(approved: approved)
        #expect(try !failed(session(server, [browse])[0]))

        // Turned off while a session is running: the next call is refused.
        current = library.config(enabled: false, approved: approved)
        #expect(try failed(session(server, [browse])[0]))
    }

    /// A folder put in the Meetings folder's place isn't read, before or during a call, until it's approved.
    @Test func replacedFolderIsRefusedUntilApproved() throws {
        let library = try Library()
        defer { library.remove() }
        let fm = FileManager.default
        let approved = try MCPServer.RootIdentity.approve(library.root)
        var current = library.config(approved: approved)
        let swapDuringCall = Mutex(false)
        let moved = library.fixture.appendingPathComponent("Original")
        let server = MCPServer(loadConfig: { current }, beforeReply: {
            guard swapDuringCall.value else { return }
            do {
                try fm.moveItem(at: library.root, to: moved)
                try fm.createSymbolicLink(at: library.root, withDestinationURL: moved)
            } catch { Issue.record("Could not replace the folder: \(error)") }
        })
        let browse = call(1, "browse_meetings")
        #expect(try !failed(session(server, [browse])[0]))

        // Swapped for a link to itself after the folder was read and before the reply.
        swapDuringCall.value = true
        let during = try session(server, [browse])[0]
        #expect(try failed(during) && !during.contains("Projects"))
        swapDuringCall.value = false
        #expect(try failed(session(server, [browse])[0]))

        // Another folder in its place.
        try fm.removeItem(at: library.root)
        try fm.createDirectory(at: library.root.appendingPathComponent("Replacement"), withIntermediateDirectories: true)
        try library.write("meeting.json", "{}", in: library.root.appendingPathComponent("Replacement"))
        #expect(try failed(session(server, [browse])[0]))

        // Approved again (turned off and on in Settings): the new folder is read, and the old one isn't.
        current.mcpApprovedRoot = try MCPServer.RootIdentity.approve(library.root)
        let switched = try text(session(server, [browse])[0])
        #expect(switched.contains("Replacement") && !switched.contains("Projects/Launch"))

        // Another Meetings folder chosen in Settings: followed without restarting the server.
        current.outputDir = moved.path
        current.mcpApprovedRoot = try MCPServer.RootIdentity.approve(moved)
        let chosen = try text(session(server, [browse])[0])
        #expect(chosen.contains("Projects/Launch") && !chosen.contains("Replacement"))
    }

    private func listed(_ line: String) throws -> [String] {
        try #require(try result(line)["tools"] as? [[String: Any]]).compactMap { $0["name"] as? String }
    }

    /// The tools that add are only listed while both switches are on, and refused whenever adding is
    /// off, however the app came to know of them. Nothing is written while they're refused.
    @Test func addingIsListedAndAnsweredOnlyWhileOn() throws {
        let library = try Library()
        defer { library.remove() }
        let approved = try MCPServer.RootIdentity.approve(library.root)
        var current = library.config(approved: approved)
        let server = MCPServer(loadConfig: { current }, data: library.data)
        let list = #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#
        let reading = ["browse_meetings", "search_meetings", "read_meeting", "list_todos"]
        let adding = ["tick_todo", "add_todo", "add_note", "list_upcoming_calls", "add_prep_notes"]
        let calls = [call(2, "tick_todo", #"{"path":"Projects/Launch","text":"Send agenda","done":true}"#),
                     call(3, "add_todo", #"{"path":"","text":"Call the venue"}"#),
                     call(4, "add_note", #"{"path":"Projects/Launch","text":"Ask about the rota"}"#),
                     call(5, "list_upcoming_calls"),
                     call(6, "add_prep_notes", #"{"event":"weekly@example.com@2026-12-03T10:00:00.000Z","notes":"Pricing"}"#)]
        let untouched = { (library.read("todo.md", in: library.meeting), library.read("notes.md", in: library.meeting), library.read("todo.md", in: library.root)) }
        let before = untouched()

        let readOnly = try session(server, [list] + calls)
        #expect(try listed(readOnly[0]) == reading)
        for line in readOnly.dropFirst() {
            #expect(try failed(line) && text(line).contains("Let other apps add to my meetings"))
        }
        // Adding on with reading off (a hand-edited file): nothing is listed for it, and nothing goes through.
        current = library.config(enabled: false, writes: true, approved: approved)
        let readingOff = try session(server, [list] + calls)
        #expect(try listed(readingOff[0]) == reading)
        #expect(try readingOff.dropFirst().allSatisfy { try failed($0) && text($0).contains("Let other apps read my meetings") })
        #expect(untouched() == before && !FileManager.default.fileExists(atPath: library.data.appendingPathComponent("prep.json").path))

        current = library.config(writes: true, approved: approved)
        let on = try session(server, [list])
        #expect(try listed(on[0]) == reading + adding)
        let tools = try #require(try result(on[0])["tools"] as? [[String: Any]])
        let tick = try #require(tools.first { $0["name"] as? String == "tick_todo" })
        #expect((tick["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == false)
        #expect((tick["annotations"] as? [String: Any])?["destructiveHint"] as? Bool == false)
        let schema = try #require(tick["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["path", "text", "done"])
        #expect((schema["properties"] as? [String: Any])?.keys.sorted() == ["done", "owner", "path", "text"])
        let upcoming = try #require(tools.first { $0["name"] as? String == "list_upcoming_calls" })
        #expect((upcoming["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true)

        // Turned off while the app still has the list: the next call is refused.
        current = library.config(approved: approved)
        #expect(try failed(session(server, [calls[0]])[0]) && untouched() == before)

        // A folder put in the Meetings folder's place isn't written to.
        current = library.config(writes: true, approved: approved)
        try FileManager.default.moveItem(at: library.root, to: library.fixture.appendingPathComponent("Original"))
        try FileManager.default.createDirectory(at: library.root, withIntermediateDirectories: true)
        #expect(try failed(session(server, [calls[1]])[0]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.root.path).isEmpty)
    }

    /// Ticks, unticks and additions land in the files the window reads, written as the window writes
    /// them, and only in saved meetings (or your own list) inside the approved folder.
    @Test func addsToMeetingsAsTheWindowDoes() throws {
        let library = try Library()
        defer { library.remove() }
        var current = library.config(writes: true, approved: try MCPServer.RootIdentity.approve(library.root))
        let server = MCPServer(loadConfig: { current }, data: library.data)
        let transcript = try Data(contentsOf: library.meeting.appendingPathComponent("transcript.md"))
        let lines = try session(server, [
            call(1, "tick_todo", #"{"path":"Projects/Launch","text":"Send agenda","done":true}"#),
            call(2, "tick_todo", #"{"path":"Projects/Launch","text":"Send agenda","done":true}"#),
            call(3, "tick_todo", #"{"path":"","text":"Read notes","done":false}"#),
            call(4, "add_todo", #"{"path":"Projects/Launch","text":"Book the room - Jane Doe - due Fri, Nov 6"}"#),
            call(5, "add_todo", #"{"path":"","text":"Call the venue"}"#),
            call(6, "add_note", #"{"path":"Projects/Launch","text":"  Ask about the rota "}"#),
            call(7, "add_note", #"{"path":"Linked","text":"Not through the link"}"#),
        ])
        #expect(lines.count == 7)
        #expect(try lines.allSatisfy { try !failed($0) })
        #expect(library.read("todo.md", in: library.meeting) == "- [x] Send agenda\n- [x] Close review\n- [ ] Book the room — Jane Doe — due Fri, Nov 6\n")
        // Your own list's to-dos are yours unless they name someone, as on the To-dos page.
        #expect(library.read("todo.md", in: library.root) == "- [ ] Read notes\n- [ ] Call the venue — Joe Bloggs\n")
        #expect(library.read("notes.md", in: library.meeting) == "Budget approved\n- [added] Ask about the rota\n")
        // A notes file that's a link out of the folder is replaced, not written through.
        #expect(library.read("notes.md", in: library.root.appendingPathComponent("Linked")) == "- [added] Not through the link\n")
        #expect(library.read("summary.md", in: library.outside) == "PRIVATE EXTERNAL")
        #expect(try Data(contentsOf: library.meeting.appendingPathComponent("transcript.md")) == transcript)

        let refused = try session(server, [
            call(1, "add_note", #"{"path":"","text":"Nowhere"}"#),
            call(2, "add_note", #"{"path":"Projects","text":"A folder"}"#),
            call(3, "add_note", #"{"path":"../Private","text":"Outside"}"#),
            call(4, "add_note", #"{"path":"Outside","text":"Through a link"}"#),
            call(5, "add_todo", #"{"path":".hidden","text":"Hidden"}"#),
            call(6, "add_todo", #"{"path":"Projects/Launch/Backup","text":"Past a meeting"}"#),
            call(7, "tick_todo", #"{"path":"Projects/Launch","text":"Never there","done":true}"#),
            call(8, "add_todo", #"{"path":"Projects/Launch","text":"One\n- [x] Two"}"#),
            call(9, "add_note", #"{"path":"Projects/Launch","text":"  "}"#),
        ])
        #expect(refused.count == 9)
        #expect(try refused.allSatisfy(failed))
        #expect(try text(refused[6]).contains("list_todos"))
        #expect(!FileManager.default.fileExists(atPath: library.root.appendingPathComponent("notes.md").path))
        #expect(!FileManager.default.fileExists(atPath: library.root.appendingPathComponent("Projects/notes.md").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.outside.path).sorted() == ["meeting.json", "summary.md"])
        #expect(library.read("todo.md", in: library.root.appendingPathComponent(".hidden")) == nil)
        #expect(library.read("todo.md", in: library.meeting.appendingPathComponent("Backup")) == nil)
        #expect(library.read("todo.md", in: library.meeting) == "- [x] Send agenda\n- [x] Close review\n- [ ] Book the room — Jane Doe — due Fri, Nov 6\n")

        // Only JSON's true and false will do for done, and nothing beyond the arguments named.
        let malformed = try session(server, [
            call(1, "tick_todo", #"{"path":"","text":"Read notes","done":"true"}"#),
            call(2, "tick_todo", #"{"path":"","text":"Read notes","done":1}"#),
            call(3, "add_todo", #"{"path":"","text":"Call the venue","owner":"Jane Doe"}"#),
            call(4, "tick_todo", #"{"path":"","text":"Read notes","done":true,"owner":1}"#),
            call(5, "tick_todo", #"{"path":"","done":true,"owner":"Jane Doe"}"#),
        ])
        #expect(malformed.count == 5)
        #expect(malformed.allSatisfy { $0.contains("-32602") })

        // With Collect to-dos off, to-dos can't be added or ticked either; notes still can.
        current.todosEnabled = false
        let off = try session(server, [call(1, "add_todo", #"{"path":"","text":"Hidden away"}"#),
                                       call(2, "tick_todo", #"{"path":"","text":"Read notes","done":true}"#),
                                       call(3, "add_note", #"{"path":"Projects/Launch","text":"Still a note"}"#)])
        #expect(try failed(off[0]) && text(off[0]).contains("Collect to-dos") && failed(off[1]) && !failed(off[2]))
        #expect(library.read("todo.md", in: library.root) == "- [ ] Read notes\n- [ ] Call the venue — Joe Bloggs\n")
    }

    /// Two people's to-dos with the same words: tick_todo ticks neither and lists them, and with the
    /// owner it ticks that one, once however often it's asked.
    @Test func ticksTheOneWithTheOwner() throws {
        let library = try Library()
        defer { library.remove() }
        let config = library.config(writes: true, approved: try MCPServer.RootIdentity.approve(library.root))
        let server = MCPServer(loadConfig: { config }, data: library.data)
        let before = "- [ ] Send the deck — Jane Smith — due Friday\n- [ ] Send the deck — John Doe\n"
        try library.write("todo.md", before, in: library.meeting)
        let asked = try session(server, [call(1, "tick_todo", #"{"path":"Projects/Launch","text":"Send the deck","done":true}"#)])[0]
        #expect(try failed(asked) && text(asked).contains("owner: Jane Smith; due: Friday") && text(asked).contains("owner: John Doe"))
        #expect(library.read("todo.md", in: library.meeting) == before)

        let johns = call(2, "tick_todo", #"{"path":"Projects/Launch","text":"Send the deck","done":true,"owner":"John Doe"}"#)
        let nobodys = call(3, "tick_todo", #"{"path":"Projects/Launch","text":"Send the deck","done":true,"owner":"Joe Bloggs"}"#)
        let lines = try session(server, [johns, johns, nobodys])
        #expect(try !failed(lines[0]) && !failed(lines[1]) && failed(lines[2]) && text(lines[2]).contains("Joe Bloggs"))
        #expect(library.read("todo.md", in: library.meeting) == before.replacingOccurrences(of: "[ ] Send the deck — John", with: "[x] Send the deck — John"))
    }

    /// A meeting's file that's there and can't be read isn't taken for an empty one: an app's to-do,
    /// tick or note fails, saying why, and the file is left byte for byte as it was.
    @Test func addsNothingOverAFileThatCannotBeRead() throws {
        let library = try Library()
        defer { library.remove() }
        let server = MCPServer(loadConfig: { library.config(writes: true, approved: try? MCPServer.RootIdentity.approve(library.root)) }, data: library.data)
        let files = ["todo.md", "notes.md"].map { library.meeting.appendingPathComponent($0) }
        let before = try files.map { try Data(contentsOf: $0) }
        func permissions(_ mode: Int) throws { for file in files { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path) } }
        try permissions(0o000)
        defer { try? permissions(0o644) }
        let lines = try session(server, [
            call(1, "add_todo", #"{"path":"Projects/Launch","text":"Book the room"}"#),
            call(2, "tick_todo", #"{"path":"Projects/Launch","text":"Send agenda","done":true}"#),
            call(3, "add_note", #"{"path":"Projects/Launch","text":"Ask about the rota"}"#),
        ])
        #expect(try lines.allSatisfy(failed))
        #expect(try text(lines[0]).contains("Couldn’t read todo.md, so Oatcake stopped rather than write without it.") && text(lines[2]).contains("Couldn’t read notes.md"))
        try permissions(0o644)
        #expect(try files.map { try Data(contentsOf: $0) } == before)
    }

    /// Typing in the window that's still waiting to be saved when an app adds a note isn't written
    /// over the app's line: it goes beside it, as it does when anything else changed the file.
    @Test func typingWaitingInTheWindowGoesBeside() throws {
        let library = try Library()
        defer { library.remove() }
        let config = library.config(writes: true, approved: try MCPServer.RootIdentity.approve(library.root))
        let server = MCPServer(loadConfig: { config }, data: library.data)
        var edits = MeetingEdits()
        edits.typed("Budget approved\nTyped in the window", in: "Projects/Launch", .notes, before: "Budget approved")
        #expect(try !failed(session(server, [call(1, "add_note", #"{"path":"Projects/Launch","text":"From the app"}"#)])[0]))
        let key = MeetingEdits.Key(meeting: "Projects/Launch", file: .notes)
        #expect(edits.save(to: Meetings(root: library.root)) == [.setAside(key, "notes (your version).md")])
        #expect(library.read("notes.md", in: library.meeting) == "Budget approved\n- [added] From the app\n")
        #expect(library.read("notes (your version).md", in: library.meeting) == "Budget approved\nTyped in the window")
    }

    /// Prep goes to calls that haven't started, as Upcoming lists them, read from the calendars' caches;
    /// it's added after what's there, never put in its place.
    @Test func prepForUpcomingCalls() throws {
        let library = try Library()
        defer { library.remove() }
        var config = library.config(writes: true, approved: try MCPServer.RootIdentity.approve(library.root))
        config.ignoredEvents = ["Lunch"]
        let now = Date()
        func event(_ uid: String, _ title: String, in hours: Double, allDay: Bool = false) -> CalendarEvent {
            let start = isoString(now.addingTimeInterval(hours * 3600))
            return CalendarEvent(id: "\(uid)@\(start)", title: title, start: start, end: isoString(now.addingTimeInterval((hours + 1) * 3600)),
                                 allDay: allDay, attendees: [CalendarEvent.Attendee(name: "Jane Doe", email: "jane.doe@example.com")])
        }
        let weekly = event("weekly@example.com", "Weekly sync", in: 2), started = event("started@example.com", "Kickoff", in: -0.2)
        let ignored = event("ignored@example.com", "Design review", in: 3)
        config.ignoredCalendarEvents = [.occurrence(ignored)]
        try CalendarCache(events: [weekly, started, ignored, event("lunch@example.com", "Lunch with John Smith", in: 1),
                                   event("later@example.com", "Planning", in: 96), event("day@example.com", "Offsite", in: 4, allDay: true)])
            .save(to: library.data.appendingPathComponent("calendar-\(UUID().uuidString).json"))
        let legacy = event("legacy@example.com", "One-to-one", in: 5)
        // Recorded before its start, from a reminder: its prep went into the call when it started.
        let early = event("early@example.com", "Standup", in: 0.5)
        try CalendarCache(events: [legacy, weekly, early]).save(to: library.data.appendingPathComponent("calendar.json"))
        let recording = library.data.appendingPathComponent("recordings/2026-12-03T09-00-00-000Z", isDirectory: true)
        try FileManager.default.createDirectory(at: recording, withIntermediateDirectories: true)
        try #"{"title":"Standup","folder":"","startedAt":"2026-12-03T09:00:00.000Z","eventId":"\#(early.id)"}"#
            .write(to: recording.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        try CalendarCache(events: [event("stray@example.com", "Not a cache", in: 2)]).save(to: library.data.appendingPathComponent("calendar-old.json"))
        let prep = library.data.appendingPathComponent("prep.json")
        try PrepNotes.save(weekly.id, ["Pricing"], to: prep)
        let server = MCPServer(loadConfig: { config }, data: library.data)

        let lines = try session(server, [
            call(1, "list_upcoming_calls"),
            call(2, "add_prep_notes", #"{"event":"\#(weekly.id)","notes":"- Renewal terms\n\n2. Who signs?\n"}"#),
            call(3, "add_prep_notes", #"{"event":"\#(started.id)","notes":"Too late"}"#),
            call(4, "add_prep_notes", #"{"event":"\#(ignored.id)","notes":"Ignored"}"#),
            call(5, "add_prep_notes", #"{"event":"nobody@example.com@2026-12-03T10:00:00.000Z","notes":"Unknown"}"#),
            call(6, "add_prep_notes", #"{"event":"\#(legacy.id)","notes":" \n- "}"#),
            call(7, "add_prep_notes", #"{"event":"\#(early.id)","notes":"Too late as well"}"#),
        ])
        #expect(lines.count == 7)
        let calls = try #require((try result(lines[0])["structuredContent"] as? [String: Any])?["calls"] as? [[String: Any]])
        #expect(calls.compactMap { $0["event"] as? String } == [weekly.id, legacy.id])
        #expect(calls.first?["prep"] as? [String] == ["Pricing"] && calls.first?["title"] as? String == "Weekly sync")
        // Who's invited isn't part of it: it's there to choose a call.
        #expect(!lines[0].contains("jane.doe@example.com"))
        #expect(try !failed(lines[1]))
        #expect(try PrepNotes.load(weekly.id, from: prep) == ["Pricing", "Renewal terms", "Who signs?"])
        #expect(try lines[2...].allSatisfy(failed))
        // The call recorded early isn't listed, and prep for it is refused with why.
        #expect(try text(lines[6]).contains("recorded already") && PrepNotes.load(early.id, from: prep).isEmpty)
        #expect(try PrepNotes.load(started.id, from: prep).isEmpty && PrepNotes.load(legacy.id, from: prep).isEmpty)
        #expect(try readJSON([String: PrepNotes.Entry].self, prep).keys.sorted() == [PrepNotes.key(weekly.id)])

        // A prep.json that can't be read doesn't hide the calls: they're listed without prep, with
        // why, and nothing is added over it.
        let damaged = #"{"weekly@example.com": {"notes": ["#
        try damaged.write(to: prep, atomically: true, encoding: .utf8)
        let after = try session(server, [call(1, "list_upcoming_calls"), call(2, "add_prep_notes", #"{"event":"\#(weekly.id)","notes":"Budget"}"#)])
        let listed = try #require(try result(after[0])["structuredContent"] as? [String: Any])
        #expect((listed["calls"] as? [[String: Any]])?.compactMap { $0["event"] as? String } == [weekly.id, legacy.id])
        #expect((listed["calls"] as? [[String: Any]])?.allSatisfy { $0["prep"] == nil } == true)
        #expect((listed["prepProblem"] as? String)?.contains("couldn’t read prep.json") == true)
        #expect(try failed(after[1]) && text(after[1]).contains("couldn’t read prep.json"))
        #expect(readText(prep) == damaged)
    }

    /**
     * search_meetings keeps each document folded between searches, until its file changes. It finds
     * what it did when it read and folded every file for every search (`readAsBefore` and `before`,
     * below: the path, the title and the documents joined and folded, every word in them): over many
     * made-up searches of a made-up library, with to-dos on and off, searched again from what's kept,
     * and again after changes by another program within the same second, in place or written whole
     * and renamed into place, and after files are removed, made unreadable or replaced by a link.
     */
    @Test func searchFindsAsBeforeAndWhatChanged() async throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        var seed: UInt64 = 322
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % n
        }
        let vocabulary = ["budget", "launch", "café", "CAFE", "Zoë", "naïve", "deck", "zeppelin", "Lumière", "plan", "explain",
                          "John Doe", "Jane Smith", "Acme", "lease", "rota", "Müller", "invoice", "agenda", "draft"]
        let words = { (n: Int) in (0..<n).map { _ in vocabulary[next(vocabulary.count)] }.joined(separator: " ") }
        let folders = ["Team", "Team/Leads", "Clients/Acme", "Design", ""]
        var paths: [String] = []
        for i in 0..<40 {
            let folderName = folders[next(folders.count)]
            let rel = (folderName.isEmpty ? "" : folderName + "/") + "2026-11-\(String(format: "%02d", 1 + i % 28)) 10\(i) \(words(1))"
            paths.append(rel)
            let meta = next(4) == 0 ? "{}" : #"{"title":"\#(words(2))"}"#
            try folder.write(rel, .transcript, "**[00:01] Jane Doe:** \(words(8)).\n", meta: meta)
            // Your notes in the summary aren't searched there: they're searched as the notes.
            if next(4) > 0 { try folder.write(rel, .summary, "- \(words(5)).\n" + (next(2) == 0 ? "\n## Your notes\n\n- \(words(3))\n" : "")) }
            if next(2) == 0 { try folder.write(rel, .notes, "- \(words(3))\n") }
            if next(2) == 0 { try folder.write(rel, .todo, "- [ ] \(words(3)) — Jane Doe\n") }
        }
        let mcp = try MeetingMCP(root: folder.root, approved: nil)
        let queries = vocabulary + (0..<40).map { _ in words(1 + next(3)) } + ["Team", "Leads 2026-11", "10 2026", "zzqxv"]
        @Sendable func found(_ query: String, todos: Bool) -> [String] {
            ((mcp.call("search_meetings", ["query": query], todos: todos)?["meetings"] as? [[String: Any]]) ?? []).compactMap { $0["path"] as? String }
        }
        // Every meeting, in the order searches give them, with its title.
        let listed = ((mcp.call("browse_meetings", [:])?["meetings"] as? [[String: Any]]) ?? []).map { ($0["path"] as? String ?? "", $0["title"] as? String ?? "") }
        #expect(listed.count == 40)
        // Every meeting as the search before saw it, with to-dos or without. Read once for each pass
        // below, not for each search as that search did: the library changes between passes, never
        // during one, so what it would have read is the same.
        @Sendable func readAsBefore(todos: Bool) -> [(path: String, haystack: String)] {
            listed.map { path, title in
                let dir = folder.root.appendingPathComponent(path)
                let documents = ["summary", "transcript", "notes", "todo"].filter { todos || $0 != "todo" }.compactMap { name -> String? in
                    let file = dir.appendingPathComponent(name + ".md")
                    guard (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) == nil,
                          let data = try? Data(contentsOf: file) else { return nil }
                    let text = String(decoding: data, as: UTF8.self)
                    return name == "summary" ? withoutYourNotes(text) : text
                }
                return (path, ([path, title] + documents).joined(separator: "\n").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
            }
        }
        @Sendable func before(_ query: String, in library: [(path: String, haystack: String)]) -> [String] {
            let words = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: \.isWhitespace)
            return library.filter { _, haystack in words.allSatisfy { haystack.contains($0) } }.map(\.path)
        }
        func compare(_ when: String) async {
            // Hundreds of searches of the whole made-up library, each made again the old way: on a
            // thread of their own, not one of the few Swift's tasks share.
            let searched = await offTaskThreads {
                let withTodos = readAsBefore(todos: true), withoutTodos = readAsBefore(todos: false)
                return queries.flatMap { query in
                    [true, false].map { todos in (query, todos, found(query, todos: todos), before(query, in: todos ? withTodos : withoutTodos)) }
                }
            }
            var hits = 0
            for (query, todos, now, before) in searched {
                #expect(now == before, "\(when): \(query), to-dos \(todos)")
                hits += now.count
            }
            #expect(hits > 100, "\(when)")
        }
        // Read, then from what's kept.
        await compare("first")
        await compare("kept")

        // Changed by another program within the same second, as on a disk that keeps the time to the second.
        let second = timespec(tv_sec: 1_793_000_000, tv_nsec: 0)
        func sameSecond(_ file: URL) {
            var times = [second, second]
            #expect(utimensat(AT_FDCWD, file.path, &times, 0) == 0)
        }
        for rel in paths {
            for name in ["summary.md", "transcript.md", "notes.md", "todo.md"] {
                let file = folder.root.appendingPathComponent(rel).appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: file.path) { sameSecond(file) }
            }
        }
        await compare("same second")
        let outside = folder.root.deletingLastPathComponent().appendingPathComponent("oatcake-outside-\(UUID().uuidString).md")
        try "zeppelin outside".write(to: outside, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: outside) }
        for (i, rel) in paths.enumerated() {
            let dir = folder.root.appendingPathComponent(rel)
            let name = ["summary.md", "transcript.md", "notes.md", "todo.md"][i % 4]
            let file = dir.appendingPathComponent(name)
            switch i % 5 {
            case 0:
                // In place: the same file, another size.
                let handle = try FileHandle(forWritingTo: dir.appendingPathComponent("transcript.md"))
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: Data("**[00:01] John Doe:** \(words(9)) zebra.\n".utf8))
                try handle.close()
                sameSecond(dir.appendingPathComponent("transcript.md"))
            case 1:
                // Written whole and renamed into place: another file, the same size.
                let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                try writeAtomic(file, String(repeating: "y", count: max(0, old.utf8.count - 4)) + " gnu")
                sameSecond(file)
            case 2:
                try? FileManager.default.removeItem(at: file)
            case 3:
                // Unreadable: blank to a search, as it was.
                if FileManager.default.fileExists(atPath: file.path) {
                    #expect(chmod(file.path, 0) == 0)
                }
            default:
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
            }
        }
        await compare("changed")
        #expect(!found("zebra", todos: true).isEmpty && !found("gnu", todos: true).isEmpty)
        // A meeting moved elsewhere is found there.
        let moved = paths[0], to = "Design/2026-12-01 1000 Moved"
        try FileManager.default.createDirectory(at: folder.root.appendingPathComponent("Design"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folder.root.appendingPathComponent(moved), to: folder.root.appendingPathComponent(to))
        #expect(found("zebra", todos: true).contains(to) && !found("zebra", todos: true).contains(moved))
        for rel in paths + [to] {
            for name in ["summary.md", "transcript.md", "notes.md", "todo.md"] { chmod(folder.root.appendingPathComponent(rel).appendingPathComponent(name).path, 0o644) }
        }
    }

    @Test func oversizedMessageIsSkipped() throws {
        let server = MCPServer(loadConfig: { nil })
        let huge = #"{"jsonrpc":"2.0","id":1,"method":"ping","params":{"pad":""# + String(repeating: "x", count: MCPServer.lineLimit + 10) + "\"}}"
        let lines = try session(server, [huge, #"{"jsonrpc":"2.0","id":2,"method":"ping"}"#])
        #expect(lines.count == 2)
        #expect(lines.first?.contains("Message too large") == true)
        #expect(lines.last?.contains(#""id":2"#) == true)
    }

    @Test func savedConfigOnlyReads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("config.json")
        #expect(MCPServer.savedConfig(file) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try Data("not json".utf8).write(to: file)
        #expect(MCPServer.savedConfig(file) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["config.json"])
    }
}

/// A value the test and the server's hook share.
private final class Mutex<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
