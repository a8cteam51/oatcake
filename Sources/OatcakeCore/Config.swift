import Foundation

/**
 * Which model writes summaries, suggests names and answers questions. It's always on your own
 * hardware: one of the models Oatcake downloads and runs itself (LocalModels), or a server of your
 * own on this Mac or your network.
 */
public struct LlmConfig: Codable, Equatable, Sendable {
    /// What `model` is when the model is on a server of your own.
    public static let ownServer = "own"

    /**
     * The switch a server of your own takes for whether its model reasons before it replies. Servers
     * don't share one, so it's sent only once you've said which: then each task's Reasoning switch
     * goes with its requests. Ollama's OpenAI-compatible API takes `reasoning_effort` ("none" turns
     * reasoning off; any other level turns it on for a model that only has on and off); llama.cpp's
     * server takes `enable_thinking` for a model whose chat template reads it, as Qwen3's does.
     */
    public enum ReasoningControl: String, Codable, Sendable {
        case ollama
        case llamaCpp = "llama.cpp"
    }

    /// A model server of yours, such as Ollama or LM Studio: its chat API's address
    /// (http://localhost:11434/v1 for Ollama) and the model's name there.
    public struct Own: Codable, Equatable, Sendable {
        /// Which reasoning switch the server takes, if you've said. None: it decides for itself.
        public var reasoningControl: ReasoningControl?
        public var baseUrl = ""
        public var model = ""
        /// How many tokens the server is set to hold at once (Ollama's num_ctx, llama.cpp's -c), if
        /// you've said: Oatcake plans each request to fit. It doesn't change the server's own setting.
        public var context: Int?
        public init() {}
        // Read one by one, like Config: a key that's missing leaves the other alone.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            reasoningControl = try? c.decodeIfPresent(ReasoningControl.self, forKey: .reasoningControl)
            baseUrl = (try? c.decodeIfPresent(String.self, forKey: .baseUrl)) ?? ""
            model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? ""
            context = try? c.decodeIfPresent(Int.self, forKey: .context)
        }

        /// The window Oatcake plans for: yours (never less than `minimumContext`), or else Qwen3's native one.
        public var contextBudget: Int { context.map { max($0, Self.minimumContext) } ?? LocalModels.nativeContext }
        /// Room for a reply as long as Oatcake allows one (8,192 tokens) and some of the call beside it.
        public static let minimumContext = 16_384
    }

    /**
     * Whether the model thinks a task through before it replies, for each thing it's asked to do.
     * It's slower with it and not always better. Each of Oatcake's models comes with the switches
     * that suited it (LocalModel.reasoning). These are Qwen3's, measured on an hour-and-a-half
     * call, several runs each way: with it, summaries gave a decision to the right person far more
     * reliably, names were invented less often, and Ask kept to what was asked; without it, to-dos
     * kept what was decided, where with it they often lost the detail.
     */
    public struct Reasoning: Codable, Equatable, Sendable {
        public var summary = true
        public var todos = false
        public var names = true
        public var ask = true
        /// Drafts for sharing. Not measured: it starts as summaries do, which it's closest to.
        public var sharing = true
        public init() {}
        public init(summary: Bool, todos: Bool, names: Bool, ask: Bool, sharing: Bool) {
            self.summary = summary
            self.todos = todos
            self.names = names
            self.ask = ask
            self.sharing = sharing
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let start = Reasoning()
            summary = (try? c.decodeIfPresent(Bool.self, forKey: .summary)) ?? start.summary
            todos = (try? c.decodeIfPresent(Bool.self, forKey: .todos)) ?? start.todos
            names = (try? c.decodeIfPresent(Bool.self, forKey: .names)) ?? start.names
            ask = (try? c.decodeIfPresent(Bool.self, forKey: .ask)) ?? start.ask
            sharing = (try? c.decodeIfPresent(Bool.self, forKey: .sharing)) ?? start.sharing
        }

        /// What's different in `other`, as Settings says it: "off for summaries and Ask", or "on for
        /// to-dos, and off for name suggestions". Nil when nothing is.
        public func change(to other: Reasoning) -> String? {
            // In the order Settings › Summaries shows them, with to-dos (Settings › To-dos) after summaries.
            let tasks: [(String, KeyPath<Reasoning, Bool>)] = [("summaries", \.summary), ("to-dos", \.todos), ("drafts for sharing", \.sharing),
                                                               ("name suggestions", \.names), ("Ask", \.ask)]
            let changed = tasks.filter { self[keyPath: $0.1] != other[keyPath: $0.1] }
            let on = changed.filter { other[keyPath: $0.1] }.map(\.0), off = changed.filter { !other[keyPath: $0.1] }.map(\.0)
            func list(_ names: [String]) -> String { names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last! }
            let parts = [on.isEmpty ? nil : "on for " + list(on), off.isEmpty ? nil : "off for " + list(off)].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: ", and ")
        }
    }

    /// One of LocalModels' ids ("qwen3.6-35b-a3b", "qwen3.5-4b"…), or "own".
    public var model: String
    public var own = Own()
    public var reasoning = Reasoning()

    /// The model that suits this Mac's memory, with its own reasoning switches.
    public init() { self.init(model: LocalModels.recommended().id) }

    /// One of Oatcake's models starts with the switches that suited it; a server of your own with Qwen3's.
    public init(model: String) {
        self.model = model
        reasoning = LocalModels.find(model)?.reasoning ?? Reasoning()
    }

    /// Earlier, the choice was a provider (Claude Code, the Anthropic API, or any OpenAI-compatible
    /// address) with its settings under its own key.
    private enum OlderKeys: String, CodingKey { case provider, local, openai }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        own = (try? c.decodeIfPresent(Own.self, forKey: .own)) ?? Own()
        if let saved = try? c.decodeIfPresent(String.self, forKey: .model), saved == Self.ownServer || LocalModels.find(saved) != nil {
            model = saved
        // Older settings: a local server that was set up carries over; Claude doesn't, and neither
        // does an address that isn't on your Mac or network.
        } else if let older = try? decoder.container(keyedBy: OlderKeys.self),
                  let provider = try? older.decodeIfPresent(String.self, forKey: .provider), provider == "local" || provider == "openai-compatible",
                  let server = ((try? older.decodeIfPresent(Own.self, forKey: .local)) ?? nil) ?? ((try? older.decodeIfPresent(Own.self, forKey: .openai)) ?? nil),
                  !server.baseUrl.trimmed.isEmpty, isLocalEndpoint(server.baseUrl) {
            own = server
            model = Self.ownServer
        } else {
            model = LocalModels.recommended().id
        }
        // Switches that have been saved are kept; until then, the model's own.
        reasoning = (try? c.decodeIfPresent(Reasoning.self, forKey: .reasoning)) ?? LocalModels.find(model)?.reasoning ?? Reasoning()
    }
}

/// What happens to a recording once it has been processed.
public enum AfterCall: String, Codable, CaseIterable, Sendable {
    /// It waits under Needs review until who's who has been checked and it's saved (as it always has),
    /// unless every voice in it is accounted for (everyoneAccountedFor): then it's saved as Who's who would.
    case review
    /// It's saved straight away, the voices Oatcake is sure it recognised under their names and the rest as
    /// "Voice 1", "Voice 2"… (they can be named later), then summarised.
    case saveWithSummary
    /// The same, with no summary or to-dos written.
    case saveTranscript
}

/// What happens when a calling app starts using the microphone and nothing is being recorded
/// (Settings › General › When a call starts; NoticedCall).
public enum CallStart: String, Codable, CaseIterable, Sendable {
    /// Nothing: each recording is started from Record a call or a reminder.
    case off
    /// A notification offers to record the call, with Start recording.
    case offer
    /// A notification says the call will be recorded in a few seconds, with Don't record; unless
    /// that's pressed, it is (NoticedCall.countdown). Never during a calendar event you've ignored
    /// (Config.answer), and never without notifications: nobody could say no.
    case record
}

/// What runs when a meeting is saved (Settings › Storage › When a meeting is saved, AfterSave.swift).
public enum AfterSave: String, Codable, CaseIterable, Sendable {
    /// Nothing: Oatcake's own work is all there is. To start with.
    case off
    /// A script of yours (afterSaveScript), given the meeting's folder.
    case script
    /// A Shortcut of yours (afterSaveShortcut), given the meeting's folder as its input.
    case shortcut
}

/// Summary instructions with a name of their own (Settings › Summaries), for the meetings that need
/// a different summary: a one-to-one you lead, say, or one with your own lead.
public struct SummaryTemplate: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var instructions: String
    public init(name: String, instructions: String) {
        self.name = name
        self.instructions = instructions
    }
}

/// A question you ask often, kept under a name (Settings › Summaries) and offered in Ask: in an empty
/// chat, and from the menu on Ask's field.
public struct SavedQuestion: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var question: String
    public init(name: String, question: String) {
        self.name = name
        self.question = question
    }
}

/// What's wrong with a name typed for one of Settings' named lists (summary templates, saved questions).
public enum NameProblem: Equatable, Sendable {
    case empty
    /// Another in the list has it already.
    case taken
}

/// A name in one of those lists can't be blank, or another's whatever its capitals and the space
/// around it. `others` are the names of the rest of the list.
public func nameProblem(_ name: String, among others: [String]) -> NameProblem? {
    let clean = name.trimmed.lowercased()
    if clean.isEmpty { return .empty }
    return others.contains { $0.trimmed.lowercased() == clean } ? .taken : nil
}

/// The name a new one starts with: `base` ("New template"), or "New template 2", "New template 3"…
/// while that's taken.
public func unusedName(_ base: String, among names: [String]) -> String {
    var name = base
    var number = 2
    while nameProblem(name, among: names) == .taken {
        name = "\(base) \(number)"
        number += 1
    }
    return name
}

/// A list typed as one line in Settings (Jargon, Events that aren't calls): separated by commas or
/// new lines, each trimmed, blanks left out.
public func commaList(_ text: String) -> [String] {
    text.split(whereSeparator: { $0 == "," || $0.isNewline }).map { String($0).trimmed }.filter { !$0.isEmpty }
}

public struct Config: Codable, Equatable, Sendable {
    /// Your name: the microphone track is always you.
    public var myName: String
    /// The Meetings folder. Each meeting is a folder inside it (or inside any subfolder).
    public var outputDir: String
    /// Speech-to-text model, a key of SpeechModels.asr.
    public var asrModel: String
    /// The language a model that has to be told one is told to expect (Nemotron): a key of
    /// SpeechModels.languages. The other models don't read it.
    public var asrLanguage = SpeechModels.defaultLanguage
    public var llm: LlmConfig
    /// Keep the call's audio after it's saved: it goes into the meeting's folder as audio.m4a.
    public var keepAudio: Bool
    /// The microphone to record. nil follows the Mac's input (System Settings › Sound).
    public var mic: MicChoice?
    /// Notifications before each call (reminderMinutes), with a button to open it and start recording.
    public var callReminders: Bool
    /// Look for a new release 20 seconds after launch and once a day.
    public var updateCheck: Bool
    /// Keep checking for calls after the last window closes.
    public var runInBackground: Bool
    /// When a calling app starts using the microphone: nothing, a notification offering to record, or
    /// one saying it will be recorded unless you say no. The offer to start with: nobody's calls are
    /// recorded without a click unless they've chosen it.
    public var callStart: CallStart
    /// Stop recording once the calling app has let go of the microphone and the call audio has gone quiet.
    public var autoStop: Bool
    /// Transcribe during the call, for the live transcript beside your notes.
    public var liveTranscript: Bool
    /// Name the voices in the live transcript: people Oatcake knows by voice, and anyone you name on a
    /// line. Turned off, the live transcript doesn't load the voice models (memory and CPU saved).
    public var liveVoices: Bool
    /// Show an earlier meeting at the top of the notes when what's being said matches it (#381):
    /// needs the live transcript, which is what it matches, and search by meaning's model.
    public var relatedMeetings: Bool
    /// Wait for who's who, or save the meeting as soon as it's processed (unchecked: it can be named later).
    public var afterCall: AfterCall
    /// Names, products and acronyms the summary model should spell as written here.
    public var jargon: [String]
    /// With a calendar connected, show the time until the next call in the menu bar.
    public var menuBarNextCall: Bool
    /// What the model is told when it writes a summary, when you've changed it. "" = Oatcake's own
    /// for the model that's chosen (defaultSummaryTask), so an improvement to those reaches everyone
    /// who hasn't.
    public var summaryInstructions: String
    /// What the model is told counts as a to-do, when you've changed it. "" = Oatcake's own (defaultTodoInstructions).
    public var todoInstructions: String
    /// Other summary instructions, by name, for a meeting to be summarised with instead (Regenerate
    /// summary). Meetings that haven't chosen one use summaryInstructions.
    public var summaryTemplates: [SummaryTemplate]
    /// What the model is told when it writes a draft for sharing, when you've changed it. "" = Oatcake's
    /// own (defaultSharingInstructions).
    public var sharingInstructions: String
    /// Questions you ask often, by name, offered in Ask (askQuestionChoices).
    public var askQuestions: [SavedQuestion]
    /// Calendar events whose titles start with one of these aren't offered as calls (ignoredEvent).
    public var ignoredEvents: [String]
    /// The sentence for the call's chat saying it's being recorded, when you've written your own.
    /// "" = Oatcake's own (defaultRecordingNotice).
    public var recordingNotice: String
    /// Says what's happening and why, and leaves the other person a way to say no.
    public static let defaultRecordingNotice = "I’m recording this call so I can take notes. Tell me if you’d rather I didn’t."
    /// To-dos: collected from each call with its summary, and shown on the To-dos page and in each
    /// meeting. Off, none are collected or shown; todo.md files already saved are left as they are.
    public var todosEnabled: Bool
    /// Settings › Summaries › Chapters: a call's chapters are asked for with its summary, and shown
    /// above its transcript and along the player's slider. Off, none are asked for or shown;
    /// chapters.md files already saved are left as they are, so turning it on again brings them back.
    public var chaptersEnabled = true
    /// Settings › Summaries › Tags: a meeting's tags are shown under its title, and tags are suggested
    /// with its summary (Tags.swift). Off, none are shown or suggested; the tags and suggestions in
    /// each meeting.json are left as they are, so turning it on again brings them back.
    public var tagsEnabled = true
    /// Settings › Summaries › Include times when copying or sharing: what Copy Summary, Share, a
    /// meeting dragged out as text and text copied from a summary give keeps each point's and each
    /// to-do's time in the call. Off, they're left out (withoutTimes), for a post or a mail to people
    /// who weren't on the call; the summary shown and summary.md keep them.
    public var timesWhenSharing = true
    /// Settings › To-dos › Add my to-dos to Reminders: the to-dos that are yours from each call saved
    /// while it's on go to `remindersList` in the Reminders app (TodoReminders.swift). Off to start with.
    public var todosToReminders = false
    /// The Reminders list they go to: its identifier on this Mac (EKCalendar.calendarIdentifier).
    public var remindersList: String?
    /// Settings › Storage › When a meeting is saved: a script or a Shortcut of yours, run once for each
    /// meeting saved while it's set, when the meeting is ready (AfterSave.swift). Off to start with.
    public var afterSave = AfterSave.off
    /// The script that runs, by its full path, and the Shortcut, by its name. Each is kept while the
    /// other is chosen, for when it's chosen again.
    public var afterSaveScript: String?
    public var afterSaveShortcut: String?
    /// Other apps may read the saved meetings over MCP (`Oatcake --mcp`, which reads this for every
    /// request), but only from the Meetings folder as it was when this was turned on.
    public var mcpEnabled = false
    public var mcpApprovedRoot: MCPServer.RootIdentity?
    /// Those apps may add to meetings too (tick, untick and add to-dos, add a line to a meeting's
    /// notes, add prep notes to an upcoming call), but only while they may read them. Off unless you
    /// turn it on: what's said on a call reaches the app's model, and could steer it into writing.
    public var mcpWritesEnabled = false
    /// Settings › People › Show photos and profiles from Gravatar: for each person with an email
    /// address (gravatarPeople), Gravatar is asked for their photo and public profile, by the SHA-256
    /// of the address. On to start with, and switched on once for settings saved while it was off to
    /// start with (gravatarOnByDefault): turned off after that, it stays off.
    public var gravatarPhotos = true
    /// Google Calendar's names for blocks that aren't calls.
    public static let defaultIgnoredEvents = ["Focus time", "Out of office", "Working location", "Task"]
    /// Events ignored one at a time from Upcoming, or a recurring one's whole series (isIgnored).
    public var ignoredCalendarEvents: [IgnoredEvent] = []
    /// Series whose possible-replacement notice on Record a call was dismissed, without ignoring the
    /// events. Each is forgotten when that series is ignored, or when no series with its title is
    /// ignored any more (pruneDismissedIgnoreSuggestions).
    public var dismissedIgnoreSuggestions: [DismissedIgnoreSuggestion] = []
    /// How many minutes before each call its reminders come, one reminder for each (5 and 1, say).
    public var reminderMinutes = [5]

    public var meetingsRoot: URL { URL(fileURLWithPath: outputDir, isDirectory: true) }

    /// Worked out once: the defaults are read on nearly every load.
    private static let guessedName = NSFullUserName().isEmpty ? NSUserName() : NSFullUserName()

    public static func defaults() -> Config {
        Config(
            myName: guessedName,
            outputDir: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Meetings").path,
            asrModel: SpeechModels.defaultAsr,
            llm: LlmConfig(),
            keepAudio: false,
            mic: nil,
            callReminders: true,
            updateCheck: true
        )
    }

    init(myName: String, outputDir: String, asrModel: String, llm: LlmConfig, keepAudio: Bool, mic: MicChoice?, callReminders: Bool, updateCheck: Bool,
         runInBackground: Bool = true, callStart: CallStart = .offer, autoStop: Bool = true, liveTranscript: Bool = true, liveVoices: Bool = true, relatedMeetings: Bool = true, jargon: [String] = [], menuBarNextCall: Bool = true,
         summaryInstructions: String = "", todoInstructions: String = "", ignoredEvents: [String] = Config.defaultIgnoredEvents,
         afterCall: AfterCall = .review, summaryTemplates: [SummaryTemplate] = [], todosEnabled: Bool = true,
         sharingInstructions: String = "", recordingNotice: String = "", askQuestions: [SavedQuestion] = []) {
        self.myName = myName
        self.outputDir = outputDir
        self.asrModel = asrModel
        self.llm = llm
        self.keepAudio = keepAudio
        self.mic = mic
        self.callReminders = callReminders
        self.updateCheck = updateCheck
        self.runInBackground = runInBackground
        self.callStart = callStart
        self.autoStop = autoStop
        self.liveTranscript = liveTranscript
        self.liveVoices = liveVoices
        self.relatedMeetings = relatedMeetings
        self.jargon = jargon
        self.menuBarNextCall = menuBarNextCall
        self.summaryInstructions = summaryInstructions
        self.todoInstructions = todoInstructions
        self.summaryTemplates = summaryTemplates
        self.sharingInstructions = sharingInstructions
        self.askQuestions = askQuestions
        self.recordingNotice = recordingNotice
        self.ignoredEvents = ignoredEvents
        self.afterCall = afterCall
        self.todosEnabled = todosEnabled
    }

    /**
     * Settings fall back to the defaults one by one. A key that isn't there is a setting added since
     * the file was saved, and says nothing. One that's there and can't be read (a value of the wrong
     * kind, or null for a setting that has to have one) is noted in UnreadableSettings, when the
     * decoder has one, for loadWithProblem to say. A list keeps the items that can be read, and is
     * noted when one can't. What's read leniently on purpose (older shapes it converts, such as
     * callNotice, and what's inside `llm`) says nothing.
     */
    public init(from decoder: Decoder) throws {
        let base = Config.defaults()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let unreadable = decoder.userInfo[UnreadableSettings.key] as? UnreadableSettings
        /// `key`'s value; nil when it isn't there, or is null for a setting that can be none (`optional`).
        func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys, optional: Bool = false) -> T? {
            guard c.contains(key) else { return nil }
            if optional, (try? c.decodeNil(forKey: key)) == true { return nil }
            if let read = try? c.decode(T.self, forKey: key) { return read }
            // A choice this version doesn't know (callStart, afterCall, afterSave) is one a newer
            // version saved: it falls back, as it always has, and isn't said.
            if T.self is any RawRepresentable.Type, (try? c.decode(String.self, forKey: key)) != nil { return nil }
            unreadable?.keys.append(key.stringValue)
            return nil
        }
        /// `key`'s list, without the items that can't be read; nil when it isn't there or isn't a list.
        func list<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> [T]? {
            guard c.contains(key) else { return nil }
            let items = try? c.decode([ListItem<T>].self, forKey: key)
            if items?.contains(where: { $0.value == nil }) ?? true { unreadable?.keys.append(key.stringValue) }
            return items?.compactMap(\.value)
        }
        myName = value(String.self, .myName) ?? base.myName
        outputDir = value(String.self, .outputDir) ?? base.outputDir
        asrModel = value(String.self, .asrModel) ?? base.asrModel
        asrLanguage = value(String.self, .asrLanguage) ?? base.asrLanguage
        llm = value(LlmConfig.self, .llm) ?? base.llm
        keepAudio = value(Bool.self, .keepAudio) ?? base.keepAudio
        // null is no microphone chosen, as the Electron version wrote it.
        mic = value(MicChoice.self, .mic, optional: true)
        callReminders = value(Bool.self, .callReminders) ?? base.callReminders
        updateCheck = value(Bool.self, .updateCheck) ?? base.updateCheck
        runInBackground = value(Bool.self, .runInBackground) ?? base.runInBackground
        // Settings saved while this was a switch for the offer (callNotice) mean what they meant: on
        // is the offer, off is nothing.
        if let start = value(CallStart.self, .callStart) {
            callStart = start
        } else if let offer = try? c.decodeIfPresent(Bool.self, forKey: .callNotice) {
            callStart = offer ? .offer : .off
        } else {
            callStart = base.callStart
        }
        autoStop = value(Bool.self, .autoStop) ?? base.autoStop
        liveTranscript = value(Bool.self, .liveTranscript) ?? base.liveTranscript
        liveVoices = value(Bool.self, .liveVoices) ?? base.liveVoices
        relatedMeetings = value(Bool.self, .relatedMeetings) ?? base.relatedMeetings
        jargon = list(String.self, .jargon) ?? base.jargon
        menuBarNextCall = value(Bool.self, .menuBarNextCall) ?? base.menuBarNextCall
        summaryInstructions = value(String.self, .summaryInstructions) ?? base.summaryInstructions
        todoInstructions = value(String.self, .todoInstructions) ?? base.todoInstructions
        summaryTemplates = list(SummaryTemplate.self, .summaryTemplates) ?? base.summaryTemplates
        sharingInstructions = value(String.self, .sharingInstructions) ?? base.sharingInstructions
        askQuestions = list(SavedQuestion.self, .askQuestions) ?? base.askQuestions
        recordingNotice = value(String.self, .recordingNotice) ?? base.recordingNotice
        ignoredEvents = list(String.self, .ignoredEvents) ?? base.ignoredEvents
        ignoredCalendarEvents = list(IgnoredEvent.self, .ignoredCalendarEvents) ?? base.ignoredCalendarEvents
        dismissedIgnoreSuggestions = list(DismissedIgnoreSuggestion.self, .dismissedIgnoreSuggestions) ?? base.dismissedIgnoreSuggestions
        // As Settings offers them: an hour before at most, a minute at least, each once, and one at least.
        var seen = Set<Int>()
        let minutes = (list(Int.self, .reminderMinutes) ?? []).map { min(60, max(1, $0)) }.filter { seen.insert($0).inserted }
        reminderMinutes = minutes.isEmpty ? base.reminderMinutes : minutes
        afterCall = value(AfterCall.self, .afterCall) ?? base.afterCall
        todosEnabled = value(Bool.self, .todosEnabled) ?? base.todosEnabled
        chaptersEnabled = value(Bool.self, .chaptersEnabled) ?? true
        tagsEnabled = value(Bool.self, .tagsEnabled) ?? true
        timesWhenSharing = value(Bool.self, .timesWhenSharing) ?? true
        todosToReminders = value(Bool.self, .todosToReminders) ?? false
        remindersList = value(String.self, .remindersList, optional: true)
        afterSave = value(AfterSave.self, .afterSave) ?? .off
        afterSaveScript = value(String.self, .afterSaveScript, optional: true)
        afterSaveShortcut = value(String.self, .afterSaveShortcut, optional: true)
        mcpEnabled = value(Bool.self, .mcpEnabled) ?? false
        mcpApprovedRoot = value(MCPServer.RootIdentity.self, .mcpApprovedRoot, optional: true)
        mcpWritesEnabled = value(Bool.self, .mcpWritesEnabled) ?? false
        // Gravatar was off to start with up to 0.7.0, and the switch was saved whether or not anyone
        // had touched it, so a file from then can't say who turned it off. It's switched on once:
        // the file isn't marked as having had that until it's next saved, which marks it, so from
        // then on the switch is read as it was left.
        gravatarPhotos = c.contains(.gravatarOnByDefault) ? (value(Bool.self, .gravatarPhotos) ?? true) : true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(myName, forKey: .myName)
        try c.encode(outputDir, forKey: .outputDir)
        try c.encode(asrModel, forKey: .asrModel)
        try c.encode(asrLanguage, forKey: .asrLanguage)
        try c.encode(llm, forKey: .llm)
        try c.encode(keepAudio, forKey: .keepAudio)
        // null, as the Electron version wrote it, rather than leaving the key out.
        if let mic { try c.encode(mic, forKey: .mic) } else { try c.encodeNil(forKey: .mic) }
        try c.encode(callReminders, forKey: .callReminders)
        try c.encode(updateCheck, forKey: .updateCheck)
        try c.encode(runInBackground, forKey: .runInBackground)
        try c.encode(callStart, forKey: .callStart)
        try c.encode(autoStop, forKey: .autoStop)
        try c.encode(liveTranscript, forKey: .liveTranscript)
        try c.encode(liveVoices, forKey: .liveVoices)
        try c.encode(relatedMeetings, forKey: .relatedMeetings)
        try c.encode(jargon, forKey: .jargon)
        try c.encode(menuBarNextCall, forKey: .menuBarNextCall)
        try c.encode(summaryInstructions, forKey: .summaryInstructions)
        try c.encode(todoInstructions, forKey: .todoInstructions)
        try c.encode(summaryTemplates, forKey: .summaryTemplates)
        try c.encode(sharingInstructions, forKey: .sharingInstructions)
        try c.encode(askQuestions, forKey: .askQuestions)
        try c.encode(recordingNotice, forKey: .recordingNotice)
        try c.encode(ignoredEvents, forKey: .ignoredEvents)
        try c.encode(ignoredCalendarEvents, forKey: .ignoredCalendarEvents)
        try c.encode(dismissedIgnoreSuggestions, forKey: .dismissedIgnoreSuggestions)
        try c.encode(reminderMinutes, forKey: .reminderMinutes)
        try c.encode(afterCall, forKey: .afterCall)
        try c.encode(todosEnabled, forKey: .todosEnabled)
        try c.encode(chaptersEnabled, forKey: .chaptersEnabled)
        try c.encode(tagsEnabled, forKey: .tagsEnabled)
        try c.encode(timesWhenSharing, forKey: .timesWhenSharing)
        try c.encode(todosToReminders, forKey: .todosToReminders)
        try c.encodeIfPresent(remindersList, forKey: .remindersList)
        try c.encode(afterSave, forKey: .afterSave)
        try c.encodeIfPresent(afterSaveScript, forKey: .afterSaveScript)
        try c.encodeIfPresent(afterSaveShortcut, forKey: .afterSaveShortcut)
        try c.encode(mcpEnabled, forKey: .mcpEnabled)
        try c.encodeIfPresent(mcpApprovedRoot, forKey: .mcpApprovedRoot)
        try c.encode(mcpWritesEnabled, forKey: .mcpWritesEnabled)
        try c.encode(gravatarPhotos, forKey: .gravatarPhotos)
        // That the switch was switched on once, so it isn't again (see init(from:)).
        try c.encode(true, forKey: .gravatarOnByDefault)
    }

    private enum CodingKeys: String, CodingKey {
        case mcpEnabled, mcpApprovedRoot, mcpWritesEnabled, recordingNotice, askQuestions, gravatarPhotos, gravatarOnByDefault
        case todosToReminders, remindersList, callStart
        case afterSave, afterSaveScript, afterSaveShortcut
        case chaptersEnabled, tagsEnabled, timesWhenSharing, asrLanguage
        case myName, outputDir, asrModel, llm, keepAudio, mic, callReminders, updateCheck, runInBackground, callNotice, autoStop, liveTranscript, liveVoices, relatedMeetings, jargon, menuBarNextCall, summaryInstructions, todoInstructions, summaryTemplates, sharingInstructions, ignoredEvents, ignoredCalendarEvents, afterCall, todosEnabled, reminderMinutes, dismissedIgnoreSuggestions
    }

    /// For the model: how to spell the names and terms you've listed, or "" when there are none.
    public var jargonLine: String {
        let terms = jargon.map(\.trimmed).filter { !$0.isEmpty }
        return terms.isEmpty ? "" : "Spell these names and terms exactly as written here whenever they come up (the transcript may have misheard them): \(terms.joined(separator: ", "))."
    }

    /// What the model is told when it writes a summary: yours, or Oatcake's own for the model that's chosen.
    public var summaryTask: String { summaryInstructions.trimmed.isEmpty ? defaultSummaryTask : summaryInstructions.trimmed }

    /// Oatcake's own summary instructions for the model that's chosen: its own, for one that has them
    /// (Qwen4), or else everyone's (defaultSummaryInstructions), as for a server of your own. Settings ›
    /// Summaries shows these until you change them, so what it shows is what's sent.
    public var defaultSummaryTask: String { LocalModels.find(llm.model)?.summaryInstructions ?? defaultSummaryInstructions }

    /// The template of that name, if there still is one (and it has instructions). Meetings keep
    /// their template by name, so a template given a deleted one's name again takes its meetings back.
    public func summaryTemplate(named name: String?) -> SummaryTemplate? {
        guard let name = name?.trimmed, !name.isEmpty else { return nil }
        return summaryTemplates.first { $0.name.trimmed == name && !$0.instructions.trimmed.isEmpty }
    }

    /// The templates a meeting can be summarised with (New recording, Regenerate): named, and with instructions.
    public var summaryTemplateChoices: [SummaryTemplate] { summaryTemplates.filter { summaryTemplate(named: $0.name) != nil } }

    /// Record a call has its Summary template pop-up (Default, then the templates) once there's one template to choose.
    public var offersSummaryTemplates: Bool { !summaryTemplateChoices.isEmpty }

    /// What the model is told when it writes a summary with a template (by name): that template's
    /// instructions, or, with none or one that has gone since, the summary instructions.
    public func summaryTask(template name: String?) -> String { summaryTemplate(named: name)?.instructions.trimmed ?? summaryTask }

    /// The saved questions Ask offers: those with a name and a question.
    public var askQuestionChoices: [SavedQuestion] { askQuestions.filter { !$0.name.trimmed.isEmpty && !$0.question.trimmed.isEmpty } }

    /// What the model is told when it collects to-dos: which things count (yours, or Oatcake's own),
    /// then the shape to give them in, which stays Oatcake's.
    public var todosTask: String { (todoInstructions.trimmed.isEmpty ? defaultTodoInstructions : todoInstructions.trimmed) + "\n" + todosFormat }

    /// Your to-dos go to Reminders: the switch is on, with a list chosen, and to-dos are collected at all.
    public var sendsTodosToReminders: Bool { todosEnabled && todosToReminders && remindersList != nil }

    /// Something runs when a meeting is saved: a script or a Shortcut is chosen, and there is one.
    public var runsAfterSave: Bool {
        switch afterSave {
        case .off: false
        case .script: !(afterSaveScript ?? "").isEmpty
        case .shortcut: !(afterSaveShortcut ?? "").trimmed.isEmpty
        }
    }

    /// What the model is told when it writes a draft for sharing: yours, or Oatcake's own.
    public var sharingTask: String { sharingInstructions.trimmed.isEmpty ? defaultSharingInstructions : sharingInstructions.trimmed }
    /// What Copy Recording Notice puts on the clipboard: your own wording, or Oatcake's.
    public var recordingNoticeText: String { recordingNotice.trimmed.isEmpty ? Config.defaultRecordingNotice : recordingNotice.trimmed }

    public static func load() -> Config { loadWithProblem().config }

    /// The settings in config.json's contents, and the keys that were there and couldn't be read. nil
    /// when it isn't settings at all.
    private static func reading(_ data: Data) -> (config: Config, unreadable: [String])? {
        let unreadable = UnreadableSettings()
        let decoder = JSONDecoder()
        decoder.userInfo[UnreadableSettings.key] = unreadable
        return orLog(.files, "Reading the settings", once: true) { try decoder.decode(Config.self, from: data) }.map { ($0, unreadable.keys) }
    }

    /**
     * The settings, and what went wrong when the file is there and can't be read (a hand edit, a sync
     * conflict). Oatcake then starts on its defaults, and the first change to a setting would save
     * over the file: so it's kept beside itself as config.unreadable.json, and the problem is said.
     * The same goes for a file that can be read but has settings in it that can't: those are on
     * their defaults. One that can't be copied (it can't be read at all, or nothing can be added to
     * its folder) is said not to have been kept, rather than said to be where it isn't, and isn't
     * saved over (save).
     */
    public static func loadWithProblem(file: URL = Paths.config) -> (config: Config, problem: String?) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        func keptWords(_ kept: URL?) -> String {
            kept.map { "The file is kept beside it as \($0.lastPathComponent)" } ?? "It couldn’t keep a copy of the file, so it has left it as it is and won’t save changes to settings over it"
        }
        let data = orLog(.files, "Opening the settings", once: true, missingIsFine: true) { try Data(contentsOf: file) }
        if let (config, unreadable) = data.flatMap(reading) {
            guard !unreadable.isEmpty else { return (config, nil) }
            let kept = keepUnreadable(file)
            let folder = unreadable.contains("outputDir") ? " Your Meetings folder may need choosing again in Settings › Storage." : ""
            return (config, "Oatcake couldn’t read some of its settings in \(file.lastPathComponent) (\(unreadable.joined(separator: ", "))), so it has started without what it couldn’t read. \(keptWords(kept)).\(folder)")
        }
        let base = defaults()
        guard FileManager.default.exists(file) else {
            orLog(.files, "Saving the first settings") { try base.save(to: file) }
            return (base, nil)
        }
        let kept = keepUnreadable(file)
        return (base, "Oatcake couldn’t read its settings (\(file.lastPathComponent)), so it has started with the ones it comes with. \(keptWords(kept)), and your Meetings folder may need choosing again in Settings › Storage.")
    }

    /// The file is there and can't be read at all (its permissions, a disk fault), rather than having
    /// something in it that isn't settings: whatever it holds isn't known, and can't be copied.
    public static func isUnreadable(_ file: URL = Paths.config) -> Bool {
        FileManager.default.exists(file) && (try? Data(contentsOf: file)) == nil
    }

    /**
     * Never over settings that couldn't be read and aren't kept beside the file: it's left as it is,
     * and this throws, saying so. `openedWithout`: this copy of Oatcake opened while the file couldn't
     * be read at all (isUnreadable), so what it would write is the settings it comes with. It doesn't
     * write over the file once it can be read either; only where it has been moved away.
     */
    public func save(to file: URL = Paths.config, openedWithout: Bool = false) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.exists(file) {
            let data = try? Data(contentsOf: file)
            if openedWithout, data != nil {
                throw OatcakeError("Oatcake can read \(file.lastPathComponent) now, but opened without the settings in it, so it has left it as it is. Quit Oatcake and open it again to use them.")
            }
            let whole = data.flatMap(Config.reading).map { $0.unreadable.isEmpty } ?? false
            if !whole, keepUnreadable(file) == nil { throw unreadableDataFile(file) }
        }
        try writeAtomic(file, try encodeJSON(self) + "\n")
    }
}

/// The keys of config.json that were there and couldn't be read, as Config.init(from:) notes them
/// when it's given one of these in the decoder's userInfo (loadWithProblem). Sendable because it's
/// only touched on the thread doing the decoding.
final class UnreadableSettings: @unchecked Sendable {
    static let key = CodingUserInfoKey(rawValue: "unreadableSettings")!
    var keys: [String] = []
}

/// One item of a list in config.json, nil when it can't be read: reading it never fails, so the
/// items after it are still read.
private struct ListItem<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}
