import AVFoundation
import FluidAudio
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct ConfigTests {
    @Test func jargon() {
        var config = Config.defaults()
        #expect(config.jargonLine.isEmpty)
        config.jargon = ["Automattic", " ", "WooCommerce"]
        #expect(config.jargonLine.hasSuffix("Automattic, WooCommerce."))
        // Typed in Settings as one line, separated by commas or new lines.
        #expect(commaList(" Focus time,Out of office ,\n, Task\n") == ["Focus time", "Out of office", "Task"] && commaList(" , ").isEmpty)
    }

    /// The sentence for the call's chat: Oatcake's own until you've written one.
    @Test func recordingNotice() {
        var config = Config.defaults()
        #expect(config.recordingNotice.isEmpty && config.recordingNoticeText == Config.defaultRecordingNotice)
        config.recordingNotice = " \n"
        #expect(config.recordingNoticeText == Config.defaultRecordingNotice)
        config.recordingNotice = "  This call is recorded for my notes.\n"
        #expect(config.recordingNoticeText == "This call is recorded for my notes.")
    }

    /// The templates offered for a meeting: those with a name and instructions.
    @Test func summaryTemplateChoices() {
        var config = Config.defaults()
        config.summaryTemplates = [SummaryTemplate(name: "1:1", instructions: "Wins."), SummaryTemplate(name: " ", instructions: "Unnamed."),
                                   SummaryTemplate(name: "Empty", instructions: "  ")]
        #expect(config.summaryTemplateChoices.map(\.name) == ["1:1"])
        // Record a call offers them once there's one to choose: the unnamed and empty ones don't count.
        #expect(config.offersSummaryTemplates)
        config.summaryTemplates.removeFirst()
        #expect(!config.offersSummaryTemplates && !Config.defaults().offersSummaryTemplates)
    }

    /// Saved questions: none to start with, they read back, and Ask offers those with a name and a
    /// question. A name in one of Settings' lists can't be blank or another's, and a new one starts
    /// with a name that isn't taken.
    @Test func savedQuestions() throws {
        var config = Config.defaults()
        #expect(config.askQuestions.isEmpty && config.askQuestionChoices.isEmpty)
        config.askQuestions = [SavedQuestion(name: "After a 1:1", question: "What did we agree to do before next time?"),
                               SavedQuestion(name: " ", question: "Unnamed?"), SavedQuestion(name: "Empty", question: " \n")]
        #expect(config.askQuestionChoices.map(\.name) == ["After a 1:1"])
        #expect(try JSONDecoder().decode(Config.self, from: Data(encodeJSON(config).utf8)).askQuestions == config.askQuestions)
        #expect(try JSONDecoder().decode(Config.self, from: Data(#"{"myName":"John","askQuestions":"none"}"#.utf8)).askQuestions.isEmpty)
        let names = ["After a 1:1", "New question"]
        #expect(nameProblem(" \n", among: names) == .empty && nameProblem(" after a 1:1 ", among: names) == .taken && nameProblem("Weekly", among: names) == nil)
        #expect(unusedName("New question", among: names) == "New question 2" && unusedName("New question", among: names + ["new question 2 "]) == "New question 3")
        #expect(unusedName("New template", among: names) == "New template")
    }

    /// A server of your own's context, as you've told Oatcake: none to start with (Qwen3's native
    /// window is planned for, as before), saved with the rest, read on its own, and never planned for
    /// below the minimum. Oatcake's own models are sized as before.
    @Test func ownServerContext() throws {
        var llm = LlmConfig(model: LlmConfig.ownServer)
        #expect(llm.own.context == nil && llm.own.contextBudget == 32_768 && largestContext(llm) == 32_768)
        llm.own.context = 131_072
        let saved = try JSONDecoder().decode(LlmConfig.self, from: JSONEncoder().encode(llm))
        #expect(saved.own.context == 131_072 && largestContext(saved) == 131_072)
        llm.own.context = 4_096
        #expect(largestContext(llm) == LlmConfig.Own.minimumContext)
        let unreadable = try JSONDecoder().decode(LlmConfig.self, from: Data(#"{"model":"own","own":{"baseUrl":"http://localhost:11434/v1","model":"llama3.1","context":"big"}}"#.utf8))
        #expect(unreadable.own.context == nil && unreadable.own.model == "llama3.1" && largestContext(unreadable) == 32_768)
        let qwen = LocalModels.all[0]
        #expect(largestContext(with(llm) { $0.model = qwen.id }) == LocalModels.maxContext(qwen))
    }

    /// Settings from when the choice was a provider: a model server of your own carries over, and
    /// anything that sent transcripts elsewhere becomes the model Oatcake runs itself.
    @Test func olderModelSettings() throws {
        func read(_ json: String) throws -> LlmConfig { try JSONDecoder().decode(LlmConfig.self, from: Data(json.utf8)) }
        let own = LocalModels.recommended().id
        #expect(try read(#"{"provider":"claude-code","claudeCode":{"model":"opus","effort":"high"}}"#) == LlmConfig(model: own))
        #expect(try read(#"{"provider":"anthropic","anthropic":{"model":"claude-opus-4-5"}}"#) == LlmConfig(model: own))
        #expect(try read(#"{"provider":"openai-compatible","openai":{"baseUrl":"https://api.openai.com/v1","model":"gpt"}}"#).model == own)
        for json in [#"{"provider":"local","local":{"baseUrl":"http://localhost:11434/v1","model":"llama3.1","effort":"low"}}"#,
                     #"{"provider":"openai-compatible","openai":{"baseUrl":"http://localhost:11434/v1","model":"llama3.1"}}"#] {
            let llm = try read(json)
            #expect(llm.model == LlmConfig.ownServer && llm.own.baseUrl == "http://localhost:11434/v1" && llm.own.model == "llama3.1")
            // Saved again, it's in today's shape, which reads back the same.
            let saved = try JSONEncoder().encode(llm)
            #expect(!String(decoding: saved, as: UTF8.self).contains("provider"))
            #expect(try JSONDecoder().decode(LlmConfig.self, from: saved) == llm)
        }
        // Today's shape: one of Oatcake's models by name. A name it doesn't know is the recommended one.
        #expect(try read(#"{"model":"qwen3-4b"}"#).model == "qwen3-4b")
        #expect(try read(#"{"model":"gpt-9"}"#).model == own)
        // Reasoning starts where each task did best, and a switch that's been set is kept.
        let start = try read(#"{"model":"qwen3-8b"}"#).reasoning
        #expect(start.summary && !start.todos && start.names && start.ask)
        let set = try read(#"{"model":"qwen3-8b","reasoning":{"todos":true,"ask":false}}"#)
        #expect(set.reasoning.summary && set.reasoning.todos && set.reasoning.names && !set.reasoning.ask)
        #expect(try JSONDecoder().decode(LlmConfig.self, from: JSONEncoder().encode(set)) == set)
        // Each of Oatcake's models starts with its own switches; a server of your own with Qwen3's.
        let off = LlmConfig.Reasoning(summary: false, todos: false, names: false, ask: false, sharing: false)
        #expect(try read(#"{"model":"qwen3.6-35b-a3b"}"#).reasoning == off && LlmConfig(model: "qwen3.5-4b").reasoning == off)
        #expect(LlmConfig(model: "qwen3-4b").reasoning == LlmConfig.Reasoning() && LlmConfig(model: LlmConfig.ownServer).reasoning == LlmConfig.Reasoning())
        #expect(try read(#"{"model":"qwen3.6-35b-a3b","reasoning":{"summary":true}}"#).reasoning.summary)
        // What Settings says changed when a model brings its own switches.
        #expect(LlmConfig.Reasoning().change(to: off) == "off for summaries, drafts for sharing, name suggestions and Ask")
        #expect(off.change(to: LlmConfig.Reasoning()) == "on for summaries, drafts for sharing, name suggestions and Ask")
        #expect(set.reasoning.change(to: off) == "off for summaries, to-dos, drafts for sharing and name suggestions")
        #expect(with(off) { $0.todos = true }.change(to: with(off) { $0.ask = true }) == "on for Ask, and off for to-dos")
        #expect(off.change(to: off) == nil)
        // The summary's instructions are Oatcake's own until you write yours.
        var config = Config.defaults()
        #expect(config.summaryTask == defaultSummaryInstructions)
        config.summaryInstructions = "  Three bullet points, in French.\n"
        #expect(config.summaryTask == "Three bullet points, in French.")
        #expect(try JSONDecoder().decode(Config.self, from: Data(encodeJSON(config).utf8)).summaryInstructions == config.summaryInstructions)
        // The same for what counts as a to-do. The shape they come back in isn't yours to change.
        #expect(config.todosTask == defaultTodoInstructions + "\n" + todosFormat)
        config.todoInstructions = "  Only my own action items.\n"
        #expect(config.todosTask == "Only my own action items.\n" + todosFormat)
        #expect(try JSONDecoder().decode(Config.self, from: Data(encodeJSON(config).utf8)).todoInstructions == config.todoInstructions)
        #expect(try JSONDecoder().decode(Config.self, from: Data(#"{"myName":"John"}"#.utf8)).todoInstructions == "")
    }

    /// Qwen4 has summary instructions of its own, sent when it's chosen and you haven't written yours:
    /// Oatcake's with the two lines on topics and bullet points changed, as they were measured. Every
    /// other model, and a server of your own, has everyone's.
    @Test func summaryInstructionsByModel() throws {
        let qwen4 = try #require(LocalModels.find("qwen4-35b-a3b"))
        #expect(qwen4.summaryInstructions == qwen4SummaryInstructions)
        #expect(LocalModels.all.allSatisfy { $0 == qwen4 || $0.summaryInstructions == nil })
        let everyone = defaultSummaryInstructions.components(separatedBy: "\n"), its = qwen4SummaryInstructions.components(separatedBy: "\n")
        #expect(everyone.count == its.count && zip(everyone, its).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset) == [1, 2])
        #expect(its[1] == "- Group the discussion into its main topics, at most about eight, each under its own '## ' heading, in the order they came up. Leave out small talk.")
        #expect(its[2] == "- Under each heading, two to five bullet points of one short sentence each: what was said, decided or left open, and by whom. Decisions, numbers and dates matter most.")
        var config = Config.defaults()
        config.llm = LlmConfig(model: qwen4.id)
        #expect(config.summaryTask == qwen4SummaryInstructions && config.summaryTask(template: nil) == qwen4SummaryInstructions)
        // Yours, and a template's, whichever model is chosen.
        config.summaryInstructions = "Three bullet points."
        config.summaryTemplates = [SummaryTemplate(name: "Team", instructions: "Decisions.")]
        #expect(config.summaryTask == "Three bullet points." && config.summaryTask(template: "Team") == "Decisions.")
        config.summaryInstructions = ""
        for id in LocalModels.all.map(\.id).filter({ $0 != qwen4.id }) + [LlmConfig.ownServer] {
            config.llm = LlmConfig(model: id)
            #expect(config.summaryTask == defaultSummaryInstructions && config.defaultSummaryTask == defaultSummaryInstructions, "\(id)")
        }
    }

    @Test func backgroundPreference() throws {
        #expect(Config.defaults().runInBackground)
        let existing = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        #expect(existing.runInBackground)
        let disabled = with(existing) { $0.runInBackground = false }
        let saved = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(disabled))
        #expect(!saved.runInBackground)
    }

    /// When a call starts was a switch for the offer: settings saved then mean what they meant, and
    /// nobody's calls are recorded without asking unless they've chosen it.
    @Test func callStartFromTheOfferSwitch() throws {
        let callStart = { (json: String) in try JSONDecoder().decode(Config.self, from: Data(json.utf8)).callStart }
        #expect(Config.defaults().callStart == .offer)
        #expect(try callStart("{}") == .offer && callStart(#"{"callNotice":true}"#) == .offer && callStart(#"{"callNotice":false}"#) == .off)
        #expect(try callStart(#"{"callStart":"record","callNotice":false}"#) == .record && callStart(#"{"callStart":"off","callNotice":true}"#) == .off)
        // A choice this version doesn't know falls back to the switch, then to the offer.
        #expect(try callStart(#"{"callStart":"somethingNew","callNotice":false}"#) == .off && callStart(#"{"callStart":"somethingNew"}"#) == .offer)
        for choice in CallStart.allCases {
            #expect(try callStart(encodeJSON(with(Config.defaults()) { $0.callStart = choice })) == choice)
        }
    }

    @Test func olderConfig() throws {
        let old = #"{"myName":"John","outputDir":"/tmp/m","asrModel":"parakeet-unified-en","keepAudio":false,"mic":null,"callReminders":false,"updateCheck":true}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(old.utf8))
        #expect(config.callStart == .offer && config.autoStop && config.liveTranscript && config.liveVoices && config.menuBarNextCall && config.jargon.isEmpty)
        #expect(try !JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(config) { $0.liveVoices = false }).utf8)).liveVoices)
        // Related meetings during the call are on unless they've been turned off.
        #expect(config.relatedMeetings && Config.defaults().relatedMeetings)
        #expect(try !JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(config) { $0.relatedMeetings = false }).utf8)).relatedMeetings)
        #expect(!config.callReminders && config.myName == "John")
        let again = try JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(config) { $0.autoStop = false; $0.jargon = ["Jetpack"] }).utf8))
        #expect(!again.autoStop && again.jargon == ["Jetpack"])
        // Calls wait for who's who unless you've chosen otherwise, and the choice reads back.
        #expect(config.afterCall == .review)
        let saving = try JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(config) { $0.afterCall = .saveTranscript }).utf8))
        #expect(saving.afterCall == .saveTranscript)
        let unknown = try JSONDecoder().decode(Config.self, from: Data(#"{"afterCall":"somethingNew"}"#.utf8))
        #expect(unknown.afterCall == .review)
        // Summary templates: none to begin with, and they read back.
        #expect(config.summaryTemplates.isEmpty)
        let templates = [SummaryTemplate(name: "1:1 I lead", instructions: "Wins and blockers."), SummaryTemplate(name: "Team", instructions: "Decisions.")]
        let withTemplates = try JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(config) { $0.summaryTemplates = templates }).utf8))
        #expect(withTemplates.summaryTemplates == templates)
        #expect(withTemplates.summaryTask(template: " Team ") == "Decisions." && withTemplates.summaryTask(template: "team") == withTemplates.summaryTask)
        #expect(withTemplates.summaryTask(template: nil) == defaultSummaryInstructions)
        // To-dos are collected unless you've turned them off, and that reads back.
        #expect(config.todosEnabled)
        let noTodos = try JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(config) { $0.todosEnabled = false }).utf8))
        #expect(!noTodos.todosEnabled)
        // Chapters too: on unless you've turned them off, which reads back.
        #expect(config.chaptersEnabled)
        let noChapters = try JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(config) { $0.chaptersEnabled = false }).utf8))
        #expect(!noChapters.chaptersEnabled)
        // And tags.
        #expect(config.tagsEnabled)
        let noTags = try JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(config) { $0.tagsEnabled = false }).utf8))
        #expect(!noTags.tagsEnabled)
        // And the times in what's copied or shared.
        #expect(config.timesWhenSharing)
        let noTimes = try JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(config) { $0.timesWhenSharing = false }).utf8))
        #expect(!noTimes.timesWhenSharing)
    }

    /// Every setting is saved and read back: a Config with each one changed from what Oatcake comes
    /// with, encoded and decoded, comes back the same. A setting left out of `encode` would never be
    /// saved, and nothing else would say so. Each property is checked to have been changed here, so
    /// a new setting fails this test until it's added to it.
    @Test func everySettingIsSavedAndReadBack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-every-setting-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var changed = Config.defaults()
        changed.myName = "Jane Doe"
        changed.outputDir = "/tmp/Somewhere else"
        changed.asrModel = "sensevoice"
        changed.llm = with(LlmConfig(model: LlmConfig.ownServer)) {
            $0.own.baseUrl = "http://localhost:11434/v1"
            $0.own.model = "llama3.1"
            $0.own.context = 65_536
            $0.own.reasoningControl = .ollama
            $0.reasoning.todos = true
            $0.reasoning.sharing = false
        }
        changed.keepAudio = true
        changed.mic = MicChoice(uid: "usb-1", name: "Desk microphone")
        changed.callReminders = false
        changed.updateCheck = false
        changed.runInBackground = false
        changed.callStart = .record
        changed.autoStop = false
        changed.liveTranscript = false
        changed.liveVoices = false
        changed.relatedMeetings = false
        changed.afterCall = .saveTranscript
        changed.jargon = ["Oatcake"]
        changed.asrLanguage = "hi"
        changed.menuBarNextCall = false
        changed.summaryInstructions = "Three bullet points."
        changed.todoInstructions = "Only my own action items."
        changed.summaryTemplates = [SummaryTemplate(name: "1:1", instructions: "Wins and blockers.")]
        changed.sharingInstructions = "Write it in French."
        changed.askQuestions = [SavedQuestion(name: "After a 1:1", question: "What did we agree to do before next time?")]
        changed.recordingNotice = "This call is recorded for my notes."
        changed.ignoredEvents = ["Lunch"]
        changed.todosEnabled = false
        changed.chaptersEnabled = false
        changed.tagsEnabled = false
        changed.timesWhenSharing = false
        changed.todosToReminders = true
        changed.remindersList = "list-1"
        changed.afterSave = .shortcut
        changed.afterSaveScript = "/tmp/export.sh"
        changed.afterSaveShortcut = "Add to Notes"
        changed.mcpEnabled = true
        changed.mcpApprovedRoot = try MCPServer.RootIdentity.approve(dir)
        changed.mcpWritesEnabled = true
        changed.ignoredCalendarEvents = [IgnoredEvent(id: "e", series: true, title: "Weekly sync", start: nil, end: nil)]
        changed.dismissedIgnoreSuggestions = [DismissedIgnoreSuggestion(series: "series-demo-b", title: "Weekly sync")]
        changed.reminderMinutes = [10, 1]
        changed.gravatarPhotos = false

        let defaults = Mirror(reflecting: Config.defaults()).children.map { "\($0.value)" }
        for (setting, value) in zip(Mirror(reflecting: changed).children, defaults) {
            #expect("\(setting.value)" != value, "\(setting.label ?? "A setting") isn't changed from its default here: add it to this test")
        }
        #expect(try JSONDecoder().decode(Config.self, from: Data(encodeJSON(changed).utf8)) == changed)
        // Gravatar is on to start with. Settings saved while it was off to start with always say
        // false, touched or not: it's switched on once for them, and turned off after that, it stays off.
        let gravatar = { (json: String) in try JSONDecoder().decode(Config.self, from: Data(json.utf8)).gravatarPhotos }
        #expect(Config.defaults().gravatarPhotos)
        #expect(try gravatar("{}") && gravatar(#"{"gravatarPhotos":false}"#) && gravatar(#"{"gravatarPhotos":true}"#))
        #expect(try !gravatar(#"{"gravatarPhotos":false,"gravatarOnByDefault":true}"#) && gravatar(#"{"gravatarPhotos":true,"gravatarOnByDefault":true}"#))
        let switchedOn = try JSONDecoder().decode(Config.self, from: Data(#"{"gravatarPhotos":false}"#.utf8))
        #expect(try encodeJSON(switchedOn).contains(#""gravatarOnByDefault" : true"#))
        #expect(try !JSONDecoder().decode(Config.self, from: Data(encodeJSON(with(switchedOn) { $0.gravatarPhotos = false }).utf8)).gravatarPhotos)
        // Reminder times as Settings offers them: one at least, each from a minute to an hour before, each once.
        let reminders = { (json: String) in try JSONDecoder().decode(Config.self, from: Data(json.utf8)).reminderMinutes }
        #expect(try reminders(#"{"reminderMinutes":[]}"#) == [5] && reminders(#"{"reminderMinutes":"soon"}"#) == [5])
        #expect(try reminders(#"{"reminderMinutes":[0,90,5,-3,5,60]}"#) == [1, 60, 5])
    }

    /// Settings that can't be read aren't quietly replaced by the first change made after them.
    @Test func settingsThatCannotBeRead() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-config-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("config.json"), kept = dir.appendingPathComponent("config.unreadable.json")
        // None yet: the ones Oatcake comes with are written, and there's nothing to say.
        #expect(Config.loadWithProblem(file: file).problem == nil && FileManager.default.fileExists(atPath: file.path))
        try with(Config.defaults()) { $0.myName = "John"; $0.outputDir = "/tmp/m" }.save(to: file)
        let read = Config.loadWithProblem(file: file)
        #expect(read.config.myName == "John" && read.problem == nil && !FileManager.default.fileExists(atPath: kept.path))
        // A hand edit that went wrong.
        try #"{"myName": "John", "outputDir": }"#.write(to: file, atomically: true, encoding: .utf8)
        let broken = Config.loadWithProblem(file: file)
        #expect(broken.config.outputDir == Config.defaults().outputDir && broken.problem?.contains("config.unreadable.json") == true)
        #expect(readText(kept) == #"{"myName": "John", "outputDir": }"#)
    }

    /// A file that can't be read at all (its permissions, say) can't be copied either, and nor can one
    /// in a folder nothing can be added to: the notice doesn't say it was kept, and says that changes
    /// to settings aren't saved over it.
    @Test func settingsThatCannotBeCopied() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-config-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("config.json"), kept = dir.appendingPathComponent("config.unreadable.json")
        try with(Config.defaults()) { $0.myName = "John Doe" }.save(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let locked = Config.loadWithProblem(file: file)
        #expect(locked.config.myName == Config.defaults().myName && !FileManager.default.fileExists(atPath: kept.path))
        #expect(locked.problem == "Oatcake couldn’t read its settings (config.json), so it has started with the ones it comes with. It couldn’t keep a copy of the file, so it has left it as it is and won’t save changes to settings over it, and your Meetings folder may need choosing again in Settings › Storage.")

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try #"{"myName":"John Doe","keepAudio":"yes"}"#.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        let some = Config.loadWithProblem(file: file)
        #expect(some.config.myName == "John Doe" && !FileManager.default.fileExists(atPath: kept.path))
        #expect(some.problem == "Oatcake couldn’t read some of its settings in config.json (keepAudio), so it has started without what it couldn’t read. It couldn’t keep a copy of the file, so it has left it as it is and won’t save changes to settings over it.")
    }

    /// Settings that can't be read or copied aren't saved over, whoever saves: the change is refused,
    /// saying why. Nor are they once they can be read, by a copy of Oatcake that opened without them:
    /// what it would write is the settings it comes with. Opened again, or with the file moved away, it saves.
    @Test func settingsThatCannotBeReadAreNotSavedOver() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-config-\(UUID().uuidString)")
        let file = dir.appendingPathComponent("config.json")
        func permissions(_ mode: Int, _ url: URL) throws { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
        defer { try? permissions(0o755, dir); try? FileManager.default.removeItem(at: dir) }
        #expect(!Config.isUnreadable(file))
        try with(Config.defaults()) { $0.myName = "John Doe"; $0.jargon = ["Akismet"] }.save(to: file)
        let before = try Data(contentsOf: file)
        #expect(!Config.isUnreadable(file))
        try permissions(0o000, file)
        #expect(Config.isUnreadable(file))
        let opened = Config.loadWithProblem(file: file).config
        let changed = with(opened) { $0.keepAudio.toggle() }
        let refused = OatcakeError("Oatcake couldn’t read config.json, in its data folder, so it has left it as it is. Fix the file, or move it out of that folder to start afresh.")
        #expect(throws: refused) { try changed.save(to: file, openedWithout: true) }
        #expect(throws: refused) { try changed.save(to: file) }

        try permissions(0o644, file)
        #expect(try Data(contentsOf: file) == before && FileManager.default.contentsOfDirectory(atPath: dir.path) == ["config.json"])
        #expect(throws: OatcakeError("Oatcake can read config.json now, but opened without the settings in it, so it has left it as it is. Quit Oatcake and open it again to use them.")) {
            try changed.save(to: file, openedWithout: true)
        }
        #expect(try Data(contentsOf: file) == before)
        // Opened again.
        try with(Config.loadWithProblem(file: file).config) { $0.keepAudio = true }.save(to: file)
        let saved = Config.loadWithProblem(file: file)
        #expect(saved.problem == nil && saved.config.jargon == ["Akismet"] && saved.config.keepAudio)
        // Moved away, to start afresh.
        try FileManager.default.removeItem(at: file)
        try changed.save(to: file, openedWithout: true)
        #expect(Config.loadWithProblem(file: file).config == changed)

        // One that reads but isn't settings is kept beside the new one; one with nowhere to be kept isn't replaced.
        let kept = dir.appendingPathComponent("config.unreadable.json")
        try "{ not settings".write(to: file, atomically: true, encoding: .utf8)
        try changed.save(to: file)
        #expect(readText(kept) == "{ not settings" && Config.loadWithProblem(file: file).config == changed)
        try FileManager.default.removeItem(at: kept)
        for text in ["{ not settings", #"{"myName":"John Doe","keepAudio":"yes"}"#] {
            try text.write(to: file, atomically: true, encoding: .utf8)
            try permissions(0o555, dir)
            #expect(throws: refused) { try changed.save(to: file) }
            try permissions(0o755, dir)
            #expect(readText(file) == text)
        }
    }

    /// A setting that's there and can't be read (a value of the wrong kind, or null where there has to
    /// be one) is said as a file that can't be read is, and the file is kept beside it; the others
    /// are read. A list keeps the items that can be read. A setting that isn't there (added since the
    /// file was saved), null where none is a choice, a choice from a newer version, and the older
    /// forms Oatcake reads on purpose say nothing.
    @Test func aSettingThatCannotBeRead() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-config-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("config.json"), kept = dir.appendingPathComponent("config.unreadable.json")
        func load(_ json: String) throws -> (config: Config, problem: String?) {
            try? FileManager.default.removeItem(at: kept)
            try json.write(to: file, atomically: true, encoding: .utf8)
            return Config.loadWithProblem(file: file)
        }

        let quiet = try load(#"{"myName":"John Doe","mic":null,"remindersList":null,"callNotice":false,"afterCall":"somethingNew","llm":{"model":42},"jargon":["Akismet"]}"#)
        #expect(quiet.problem == nil && !FileManager.default.fileExists(atPath: kept.path))
        #expect(quiet.config.myName == "John Doe" && quiet.config.callStart == .off && quiet.config.afterCall == .review && quiet.config.jargon == ["Akismet"])

        let json = #"{"myName":"John Doe","outputDir":null,"keepAudio":"yes","jargon":["Akismet",3,"P2"],"summaryTemplates":[{"name":"Team","instructions":"Decisions."},{"name":"No instructions"}]}"#
        let some = try load(json)
        #expect(some.config.myName == "John Doe" && some.config.outputDir == Config.defaults().outputDir && some.config.keepAudio == Config.defaults().keepAudio)
        #expect(some.config.jargon == ["Akismet", "P2"] && some.config.summaryTemplates == [SummaryTemplate(name: "Team", instructions: "Decisions.")])
        #expect(some.problem == "Oatcake couldn’t read some of its settings in config.json (outputDir, keepAudio, jargon, summaryTemplates), so it has started without what it couldn’t read. The file is kept beside it as config.unreadable.json. Your Meetings folder may need choosing again in Settings › Storage.")
        #expect(readText(kept) == json)
        // A list that isn't one is said too; the Meetings folder is only mentioned when it's that setting.
        let notAList = try load(#"{"askQuestions":"Who decided?"}"#)
        #expect(notAList.problem == "Oatcake couldn’t read some of its settings in config.json (askQuestions), so it has started without what it couldn’t read. The file is kept beside it as config.unreadable.json.")
        #expect(notAList.config.askQuestions == Config.defaults().askQuestions)
    }

    /// The speech-to-text setting: each choice, the Electron version's name for one, and a name this
    /// version doesn't know (from a newer one), which is the default.
    @Test func speechModels() {
        #expect(SpeechModels.asr.map(\.key) == ["parakeet-en", "bark-en", "parakeet-multilingual", "sensevoice", "nemotron"])
        #expect(SpeechModels.asrChoice("nemotron").decoder == .nemotron)
        #expect(SpeechModels.asrChoice("bark-en").decoder == .parakeet(.bark3Clean))
        #expect(SpeechModels.asrChoice("sensevoice").decoder == .senseVoice)
        #expect(SpeechModels.asrChoice("parakeet-tdt-v3").key == "parakeet-multilingual")
        #expect(SpeechModels.asrChoice("whisper-large").key == SpeechModels.defaultAsr)
    }

    /// Nemotron is told its language, one of the two offered and never "auto", whatever the settings hold.
    @Test func speechModelLanguage() throws {
        // Only Nemotron asks for one.
        #expect(SpeechModels.asr.filter { !$0.languages.isEmpty }.map(\.key) == ["nemotron"])
        #expect(SpeechModels.asrChoice("nemotron").languages.map(\.title) == ["Arabic", "Hindi"])
        #expect(SpeechModels.language("ar").code == "ar-AR" && SpeechModels.language("hi").code == "hi-IN")
        // A value this version doesn't know, "auto" among them, is the first language: the model is never left to guess.
        for unknown in ["", "auto", "AUTO", "ur", "hi-IN", "Hindi"] { #expect(SpeechModels.language(unknown).key == "ar") }
        #expect(SpeechModels.languages.allSatisfy { $0.code.lowercased() != "auto" && $0.key.lowercased() != "auto" })

        // The settings: Arabic until one is chosen, anything that isn't text read as that, and a
        // value from a newer version kept as it is (and used as Arabic here).
        let language = { (json: String) in try JSONDecoder().decode(Config.self, from: Data(json.utf8)).asrLanguage }
        #expect(Config.defaults().asrLanguage == "ar")
        #expect(try language("{}") == "ar" && language(#"{"asrLanguage":"hi"}"#) == "hi" && language(#"{"asrLanguage":7}"#) == "ar" && language(#"{"asrLanguage":null}"#) == "ar")
        #expect(try language(#"{"asrModel":"nemotron","asrLanguage":"ur"}"#) == "ur")
        let chosen = try JSONDecoder().decode(Config.self, from: Data(#"{"asrModel":"nemotron","asrLanguage":"hi","myName":"Jane Doe"}"#.utf8))
        #expect(SpeechModels.asrChoice(chosen.asrModel).decoder == .nemotron && SpeechModels.language(chosen.asrLanguage).code == "hi-IN")
        #expect(try encodeJSON(chosen).contains(#""asrLanguage" : "hi""#))

        // The model that was loaded has to list the language as one of its own: FluidAudio would
        // quietly use "auto" for one it doesn't, so that's refused. Here, the model's metadata as
        // it's published (its two languages, and "auto"), then one without Hindi, then one where
        // Hindi is only another name for "auto".
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-nemotron-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let metadata = { (prompts: String) -> NemotronMultilingualStreamingConfig in
            let file = dir.appendingPathComponent("metadata.json")
            try Data(#"{"default_prompt_id":101,"num_prompts":128,"prompt_dictionary":\#(prompts)}"#.utf8).write(to: file)
            return try NemotronMultilingualStreamingConfig(from: file)
        }
        let published = try metadata(#"{"auto":101,"ar-AR":7,"ar":7,"hi-IN":6,"hi":6}"#)
        #expect(SpeechModels.languages.allSatisfy { SpeechModels.nemotronKnows($0, published) })
        #expect(published.promptId(forLanguage: "hi-IN") == 6 && published.promptId(forLanguage: "ar-AR") == 7)
        let withoutHindi = try metadata(#"{"auto":101,"ar-AR":7}"#)
        #expect(SpeechModels.nemotronKnows(SpeechModels.language("ar"), withoutHindi) && !SpeechModels.nemotronKnows(SpeechModels.language("hi"), withoutHindi))
        #expect(!SpeechModels.nemotronKnows(SpeechModels.language("hi"), try metadata(#"{"auto":101,"hi-IN":101}"#)))
        #expect(!SpeechModels.nemotronKnows(SpeechModels.language("hi"), NemotronMultilingualStreamingConfig()))
    }

    /// The models every call needs, for finding speech and telling voices apart, count as downloaded
    /// only with every file that's opened: a load that fails leaves their folders with nothing in
    /// them, and a download that stopped part-way leaves some of the files.
    @Test func sharedModelFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-speech-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!SpeechModels.sharedModelsExist(in: root))
        let voices = "speaker-diarization-coreml/speaker-diarization"
        for folder in ["Models/silero-vad", voices] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        #expect(!SpeechModels.sharedModelsExist(in: root))
        let models = ["Models/silero-vad/silero-vad-unified-256ms-v6.2.1"] + ["Segmentation", "FBank", "Embedding", "PldaRho"].map { "\(voices)/\($0)" }
        let files = models.flatMap { model in ["coremldata.bin", "model.mil", "weights/weight.bin"].map { "\(model).mlmodelc/\($0)" } } + ["\(voices)/plda-parameters.json"]
        for file in files {
            #expect(!SpeechModels.sharedModelsExist(in: root))
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        #expect(SpeechModels.sharedModelsExist(in: root))
        for file in files {
            let url = root.appendingPathComponent(file), aside = root.appendingPathComponent("aside")
            try FileManager.default.moveItem(at: url, to: aside)
            #expect(!SpeechModels.sharedModelsExist(in: root), "Without \(file)")
            try FileManager.default.moveItem(at: aside, to: url)
        }
    }

    /// Nemotron counts as downloaded only with every file it opens: a download that stopped
    /// part-way is carried on, not taken for the whole.
    @Test func nemotronFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-nemotron-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!SpeechModels.nemotronModelsExist(at: dir))
        for file in SpeechModels.nemotronFiles {
            #expect(!SpeechModels.nemotronModelsExist(at: dir))
            let url = dir.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        #expect(SpeechModels.nemotronModelsExist(at: dir))
        #expect(SpeechModels.nemotronFiles.contains("metadata.json") && SpeechModels.nemotronFiles.contains("encoder_v2.mlmodelc/weights/weight.bin") && SpeechModels.nemotronFiles.count == 14)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("decoder_joint.mlmodelc/weights/weight.bin"))
        #expect(!SpeechModels.nemotronModelsExist(at: dir))
        // Where it's kept and which published copy it is: Oatcake's own folder, a fixed commit.
        #expect(SpeechModels.nemotronBuild.path.hasSuffix("/FluidAudio/nemotron-multilingual/multilingual/2240ms"))
        #expect(SpeechModels.pinnedRevisions["FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML"]?.count == 40)
    }

    /// Jargon reaches the transcript with the Parakeet-family models only, each term once, and only
    /// when there's some: with none, the model that listens for it is never loaded or downloaded.
    @Test func jargonForTheTranscript() {
        #expect(SpeechModels.spokenJargon([" Akismet ", "akismet", "", "Jane Doe", "  ", "P2", "VIP"]) == ["Akismet", "Jane Doe", "VIP"])
        for key in ["parakeet-en", "bark-en", "parakeet-multilingual", "parakeet-tdt-v3", "whisper-large"] {
            #expect(SpeechModels.hearsJargon(key, ["Akismet"]) && !SpeechModels.hearsJargon(key, []) && !SpeechModels.hearsJargon(key, [" ", "P2"]))
        }
        #expect(!SpeechModels.hearsJargon("sensevoice", ["Akismet"]) && !SpeechModels.hearsJargon("nemotron", ["Akismet"]))
        #expect(SpeechModels.pinnedRevisions["FluidInference/\(SpeechModels.jargonDirectory.lastPathComponent)"]?.count == 40)
    }
}
