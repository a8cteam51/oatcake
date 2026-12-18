import OatcakeCore
import SwiftUI

extension SettingsView {
    @ViewBuilder var transcription: some View {
        Section {
            Picker("Speech to text", selection: bind(\.asrModel)) {
                ForEach(SpeechModels.asr, id: \.key) { choice in
                    VStack(alignment: .leading) {
                        Text(choice.title)
                        Text(choice.detail).settingsHint()
                    }
                    .tag(choice.key)
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            // Only for a model that has to be told the language (Nemotron). A language this version
            // doesn't know shows as the one it would use.
            let chosen = SpeechModels.asrChoice(model.config.asrModel)
            if !chosen.languages.isEmpty {
                Picker(selection: Binding(get: { SpeechModels.language(model.config.asrLanguage).key }, set: { bind(\.asrLanguage).wrappedValue = $0 })) {
                    ForEach(chosen.languages, id: \.key) { Text($0.title).tag($0.key) }
                } label: {
                    Text("Language")
                    Text("The language your calls are in. Nemotron is told which to expect, and writes every call in it until you change this.")
                }
            }
        } header: {
            Text("Speech to text")
        } footer: {
            Text("Runs on your Mac. Audio never leaves it for transcription.").settingsHint()
        }
        // The chosen model's download, in a group under the list, as the language model's is.
        Section { SpeechModelRow() }
    }

    @ViewBuilder var llmSection: some View {
        let llm = model.config.llm
        Section {
            Picker("Language model", selection: Binding(get: { llm.model }, set: choose)) {
                ForEach(LocalModels.all) { choice in
                    VStack(alignment: .leading) {
                        Text(choice.title + (choice == LocalModels.recommended() ? " · recommended for this Mac" : choice.legacy ? " · older model" : ""))
                        Text(choice.detail).settingsHint()
                        if !LocalModels.fits(choice) {
                            Text("This Mac has \(Int(LocalModels.physicalMemory.rounded())) GB of memory, which is too little for it.").settingsHint(.amber)
                        }
                        // Beside the choice that was just made, where it's seen.
                        if choice.id == llm.model, let reasoningNote {
                            Text("\(Image(systemName: "info.circle")) \(reasoningNote)").settingsHint(.primary)
                        }
                    }
                    .tag(choice.id)
                }
                VStack(alignment: .leading) {
                    Text("A model server of my own")
                    Text("Ollama, LM Studio or another server with the same chat API, on this Mac or your own network.").settingsHint()
                }
                .tag(LlmConfig.ownServer)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        } header: {
            Text("Language model")
        } footer: {
            Text("Writes summaries, to-dos and drafts for sharing, suggests names and answers questions. It runs on this Mac; nothing from your calls is sent anywhere.")
                .settingsHint()
        }
        // The chosen model's download (or the server's details) and Test, in a group under the list:
        // in the same group as the models, its status read as one more model to choose.
        Section {
            if let chosen = LocalModels.find(llm.model) {
                ModelRow(chosen: chosen).id(chosen.id)
            } else {
                TextField(text: bindLlm(\.own.baseUrl), prompt: Text("e.g. http://localhost:11434/v1")) {
                    Text("Endpoint").font(.body)
                    if llm.own.baseUrl.trimmed.isEmpty {
                        Text("Required").font(.callout).foregroundStyle(Color.amber)
                    } else if !isLocalEndpoint(llm.own.baseUrl) {
                        Text("Has to be on this Mac or your network").font(.callout).foregroundStyle(Color.amber)
                    }
                }
                .font(.system(.body, design: .monospaced))
                TextField(text: bindLlm(\.own.model), prompt: Text("e.g. qwen3:14b")) {
                    Text("Model").font(.body)
                    if llm.own.model.trimmed.isEmpty { Text("Required").font(.callout).foregroundStyle(Color.amber) }
                }
                .font(.system(.body, design: .monospaced))
                // How much Oatcake sends at once. The server keeps its own setting: this only has to match it.
                TextField(value: bindLlm(\.own.context), format: .number.grouping(.never),
                          prompt: Text(String(LocalModels.nativeContext))) {
                    Text("Context").font(.body)
                    if let context = llm.own.context, context < LlmConfig.Own.minimumContext {
                        Text("Too small: Oatcake needs at least \(LlmConfig.Own.minimumContext.formatted()) and will assume that")
                            .font(.callout).foregroundStyle(Color.amber)
                    } else {
                        Text("Tokens your server is set to hold (Ollama’s num_ctx, llama.cpp’s -c). This tells Oatcake how much to send at once; it doesn’t change the server. Empty: \(LocalModels.nativeContext.formatted()).")
                            .settingsHint()
                    }
                }
                .font(.system(.body, design: .monospaced))
                Picker(selection: bindLlm(\.own.reasoningControl)) {
                    Text("Leave it to the server").tag(nil as LlmConfig.ReasoningControl?)
                    Text("Ollama (reasoning_effort)").tag(Optional(LlmConfig.ReasoningControl.ollama))
                    Text("llama.cpp (enable_thinking)").tag(Optional(LlmConfig.ReasoningControl.llamaCpp))
                } label: {
                    Text("Reasoning switch")
                    Text(llm.own.reasoningControl == nil
                         ? "The server decides whether its model reasons first. Choose the switch it takes to use the Reasoning switches in Settings › Summaries and To-dos."
                         : "Each task’s Reasoning switch in Settings › Summaries and To-dos is sent this way. A model that can’t turn reasoning off uses its lowest setting.")
                        .settingsHint()
                }
                TestRow(missing: testBlocker(llm)).id(llm.model)
            }
        }
    }

    /// Search by meaning: whether its model is here (or on its way), and how far it has got through
    /// the meetings.
    @ViewBuilder var meaningSection: some View {
        Section {
            MeaningRow()
        } header: {
            Text("Search by meaning")
        } footer: {
            Text("Ask and search find the meetings a question or search is about, even when they use other words. \(LocalModels.embedding.title) reads each meeting’s summary and transcript on this Mac, and what it works out from them stays in Oatcake’s own folder.")
                .settingsHint()
        }
    }

    /**
     * One of Oatcake's models comes with the reasoning switches that suited it in Oatcake's tests,
     * which replace the ones set before: Settings says which changed. A server of your own keeps
     * the switches as they are.
     */
    private func choose(_ id: String) {
        let before = model.config.llm
        guard id != before.model else { return }
        let chosen = LocalModels.find(id)
        model.saveConfig(with(model.config) {
            $0.llm.model = id
            if let chosen { $0.llm.reasoning = chosen.reasoning }
        })
        reasoningNote = chosen.flatMap { chosen in
            before.reasoning.change(to: chosen.reasoning).map {
                // The to-dos' switch is in a pane of its own: each pane is named only when a switch in it changed.
                var others = before.reasoning
                others.todos = chosen.reasoning.todos
                let panes = before.reasoning.todos == chosen.reasoning.todos ? "Settings › Summaries"
                    : others == chosen.reasoning ? "Settings › To-dos" : "Settings › Summaries and To-dos"
                return "Reasoning is now \($0), which suits \(chosen.title) best. You can change it in \(panes)."
            }
        }
        if let reasoningNote { announce(reasoningNote) }
    }

    /// Why Test can't be pressed yet, if it can't.
    private func testBlocker(_ llm: LlmConfig) -> String? {
        if llm.own.baseUrl.trimmed.isEmpty || llm.own.model.trimmed.isEmpty { return "Fill in the endpoint and model first." }
        return isLocalEndpoint(llm.own.baseUrl) ? nil : "The endpoint has to be on this Mac or your own network."
    }
}

/// Settings › Test: one short request to the chosen model, with the result underneath.
private struct TestRow: View {
    @Environment(AppModel.self) private var model
    let missing: String?
    @ViewState private var running = false
    /// What the check says while it waits its turn for Oatcake's own model, which works for one job at
    /// a time (ModelServer): nil when it isn't waiting.
    @ViewState private var waiting: String?
    @ViewState private var result: (ok: Bool, detail: String)?

    var body: some View {
        LabeledContent {
            Button(running ? "Testing…" : "Test") { Task { await test() } }.disabled(running || missing != nil)
        } label: {
            Text("Check it works")
            Text(missing ?? (running ? waiting ?? "Asking the model for a one-word reply…" : result?.detail ?? "Sends one short request with these settings."))
                .foregroundStyle(result?.ok == false && missing == nil ? Color.red : Color.secondary)
        }
    }

    private func test() async {
        running = true
        waiting = nil
        let clock = CheckClock()
        let llm = model.config.llm
        // Behind a summary that has the model, it says so, as Ask does, with what that's doing.
        let job = ModelJob { wait in
            clock.waited(wait)
            Task { @MainActor in
                switch wait {
                case .behind(let doing): waiting = (doing.map { "\(waitingForModelStep), which is \($0)" } ?? waitingForModelStep) + "…"
                case .over: waiting = nil
                }
            }
        }
        do {
            let check = try await withThrowingTaskGroup(of: ModelCheck.self) { group in
                group.addTask { try await ModelJob.$current.withValue(job) { try await checkModel(llm) } }
                // Two minutes of its own: a wait for its turn doesn't count, as a model that works
                // can be behind a summary for longer than that.
                group.addTask {
                    while true {
                        guard let spent = clock.spent else {
                            try await Task.sleep(for: .seconds(1))
                            continue
                        }
                        if spent >= 120 { throw OatcakeError("No reply after two minutes") }
                        try await Task.sleep(for: .seconds(120 - spent))
                    }
                }
                let first = try await group.next()!
                group.cancelAll()
                return first
            }
            let time = String(format: "%.1f", clock.spent ?? 0)
            switch check {
            case .replied(let reply):
                result = (true, "Working: replied “\(reply.trimmed.prefix(40))” in \(time) s.")
            case .stillReasoning:
                result = (true, "Working: the model answered in \(time) s, but was still reasoning when this check stopped it. Summaries and other tasks give it far more room.")
            }
        } catch {
            result = (false, String(explainModelError(error.localizedDescription).prefix(300)))
        }
        running = false
        waiting = nil
    }
}

/// Check it works's own time: from when it started, or from when its wait for the model ended
/// (ModelJob's `.over`), so that a wait behind a summary counts neither against its two minutes nor
/// in the time it reports. Told of the wait on the model's queue, read on the check's task.
private final class CheckClock: @unchecked Sendable {
    private let lock = NSLock()
    private var from = Date()
    private var queued = false

    func waited(_ wait: ModelWait) {
        lock.withLock {
            switch wait {
            case .behind: queued = true
            case .over:
                queued = false
                from = Date()
            }
        }
    }

    /// Seconds of its own so far: nil while it waits its turn.
    var spent: TimeInterval? { lock.withLock { queued ? nil : Date().timeIntervalSince(from) } }
}

/**
 * Settings › Models › Speech to text: whether the chosen transcription model is on this Mac, with
 * Download now when it isn't. A call fetches it by itself when it isn't; this is for having it before
 * the call, and for seeing why it can't be fetched (#392).
 */
private struct SpeechModelRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let downloads = model.downloads
        let _ = downloads.speechVersion
        let choice = SpeechModels.asrChoice(model.config.asrModel)
        if let key = downloads.speechDownload {
            // How long it takes depends on the connection, so the bar doesn't pretend to know
            // (SpeechModels.fetch says why there's no percentage).
            LabeledContent {
                Button("Stop") { downloads.stopSpeechDownload() }
            } label: {
                Text("Downloading \(SpeechModels.asrChoice(key).title)")
                ProgressView().progressViewStyle(.linear).accessibilityLabel("Downloading")
                Text("From Hugging Face. This can take several minutes.")
            }
        } else if !SpeechModels.needsDownload(choice.key, jargon: model.config.jargon) {
            LabeledContent {} label: {
                Text("\(choice.title) is on this Mac")
                Text("\(ByteCountFormatter.string(fromByteCount: SpeechModels.sizeOnDisk(choice.key), countStyle: .file)), in Oatcake’s own folder.")
            }
        } else if !downloads.callsFetchingSpeech.isEmpty {
            LabeledContent {
                ProgressView().controlSize(.small).accessibilityLabel("Downloading")
            } label: {
                Text("Downloading \(choice.title) for a call")
                Text("The call’s transcript fetches it now.")
            }
        } else {
            // Only the chosen model's: another one's failure says nothing about it.
            let failure = downloads.speechDownloadFailure.flatMap { $0.key == choice.key ? $0 : nil }
            LabeledContent {
                Button(failure == nil ? "Download now" : "Try again") { downloads.downloadSpeechModels(choice.key) }
            } label: {
                Text("\(choice.title) isn’t downloaded yet")
                Text(failure.map { $0.proxy
                        ? "A proxy on this Mac stopped the download. Check System Settings › Network › Proxies, then try again."
                        : "The download stopped: \($0.message)" }
                     ?? "From Hugging Face. It downloads by itself during your first call, or download it now to have it ready.")
                    .foregroundStyle(failure == nil ? Color.secondary : Color.red)
            }
        }
    }
}

/// Settings › Models › Search by meaning: its model's download, and then how far it has got
/// reading the meetings. Nothing to choose: it comes with Oatcake's own language model.
private struct MeaningRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.downloads.modelsVersion
        let embedding = LocalModels.embedding
        let indexing = model.meaning
        if let fraction = model.downloads.modelDownloads[embedding.id] {
            LabeledContent {
                Button("Stop") { model.downloads.stopModelDownload(embedding) }
            } label: {
                Text("Downloading \(embedding.title)")
                ProgressView(value: fraction).accessibilityLabel("Download progress")
                Text("\(Int(fraction * 100))% of \(embedding.downloadSize). It carries on from here if it’s stopped.")
            }
        } else if LocalModels.isDownloaded(embedding) || indexing.available {
            let read = indexing.indexed.map { "\($0) meeting\($0 == 1 ? "" : "s") read" }
            switch indexing.status {
            case .working(let done, let of):
                LabeledContent {} label: {
                    Text("Reading your meetings")
                    ProgressView(value: Double(done), total: Double(max(of, 1))).accessibilityLabel("Meetings read")
                    Text("\(done) of \(of). Those read so far are already found by their meaning.")
                }
            case .waitingForCall:
                LabeledContent {} label: {
                    Text("Waiting for the call to end")
                    Text("\(read.map { "\($0) so far. " } ?? "")The rest are read once the call ends. During a call, Ask and search find meetings by their words.")
                }
            case .failed(let why):
                LabeledContent {} label: {
                    Text("Couldn’t read your meetings")
                    Text("\(why) It tries again in ten minutes, or when a meeting changes.").foregroundStyle(Color.red)
                }
            case .upToDate:
                LabeledContent {} label: {
                    Text("\(embedding.title) is on this Mac")
                    Text("\(embedding.downloadSize), in Oatcake’s own folder\(read.map { ". \($0)" } ?? ""). A meeting is read again when it changes.")
                }
            }
        } else if model.downloads.chosenModel == nil {
            // A server of your own: nothing is fetched for it, and there's no switch to fetch it anyway.
            LabeledContent {} label: {
                Text("Ask and search find meetings by their words")
                Text("Search by meaning comes with Oatcake’s own language models, and downloads with them.")
            }
        } else {
            let error = model.downloads.modelDownloadErrors[embedding.id]
            LabeledContent {
                Button(error == nil ? "Download now" : "Try again") { model.downloads.downloadModel(embedding) }
            } label: {
                Text("\(embedding.title) isn’t downloaded yet")
                Text(error ?? "\(embedding.downloadSize), from Hugging Face. It downloads by itself once the language model is here; until then Ask and search find meetings by their words.")
                    .foregroundStyle(error == nil ? Color.secondary : Color.red)
            }
        }
    }
}

/// Settings › Models: whether the chosen model is on this Mac, with its download or removal.
private struct ModelRow: View {
    @Environment(AppModel.self) private var model
    let chosen: LocalModel
    @ViewState private var removing = false
    @ViewState private var ollamaFile: URL?
    @ViewState private var checkedOllama = false

    var body: some View {
        let version = model.downloads.modelsVersion
        let downloaded = LocalModels.isDownloaded(chosen)
        let checking = !downloaded && !checkedOllama && OllamaModels.shared.hasCandidate(chosen)
        Group {
            status(downloaded: downloaded, checking: checking)
            TestRow(missing: downloaded || ollamaFile != nil ? nil : checking ? "Checking the copy in Ollama…" : "Download the model first.")
                .task(id: version) { await refreshOllama(downloaded: downloaded) }
        }
    }

    private func refreshOllama(downloaded: Bool) async {
        checkedOllama = false
        ollamaFile = nil
        guard !downloaded else { return }
        // Ollama can add or remove a model while this pane is open. Checking again only
        // stats the file unless it has changed; SwiftUI cancels this when the row goes away.
        while !Task.isCancelled {
            let file = await OllamaModels.shared.verifiedFile(chosen)
            guard !Task.isCancelled else { return }
            if ollamaFile != file { ollamaFile = file }
            if !checkedOllama { checkedOllama = true }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }

    @ViewBuilder private func status(downloaded: Bool, checking: Bool) -> some View {
        if let fraction = model.downloads.modelDownloads[chosen.id] {
            LabeledContent {
                Button("Stop") { model.downloads.stopModelDownload(chosen) }
            } label: {
                Text("Downloading \(chosen.title)")
                ProgressView(value: fraction).accessibilityLabel("Download progress")
                Text("\(Int(fraction * 100))% of \(chosen.downloadSize). It carries on from here if it’s stopped.")
            }
        } else if downloaded {
            LabeledContent {
                Button("Remove…") { removing = true }
            } label: {
                Text("\(chosen.title) is on this Mac")
                Text("\(chosen.downloadSize), in Oatcake’s own folder.")
            }
            .alert("Remove \(chosen.title)?", isPresented: $removing) {
                Button("Remove", role: .destructive) { model.downloads.removeModel(chosen) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Frees \(chosen.downloadSize) by removing Oatcake’s copy. This won’t change anything in Ollama.")
            }
        } else if let file = ollamaFile {
            LabeledContent {
                removePartial
            } label: {
                Text("Using Ollama’s copy of \(chosen.title)")
                Text(verbatim: file.path)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        } else if checking {
            LabeledContent {
                ProgressView().controlSize(.small).accessibilityLabel("Checking the copy in Ollama")
            } label: {
                Text("Checking the copy in Ollama…")
            }
        } else {
            let error = model.downloads.modelDownloadErrors[chosen.id]
            LabeledContent {
                HStack {
                    removePartial
                    Button(error == nil ? "Download now" : "Try again") { model.downloads.downloadModel(chosen) }
                }
            } label: {
                Text("\(chosen.title) isn’t downloaded yet")
                Text(error ?? "\(chosen.downloadSize), from Hugging Face. It downloads by itself during your first call, or when it’s first needed.")
                    .foregroundStyle(error == nil ? Color.secondary : Color.red)
            }
        }
    }

    @ViewBuilder private var removePartial: some View {
        if LocalModels.hasPartialDownload(chosen) {
            Button("Remove partial download…") { removing = true }
                .help("Deletes only the part that Oatcake downloaded")
                .alert("Remove the part of \(chosen.title) downloaded so far?", isPresented: $removing) {
                    Button("Remove", role: .destructive) { model.downloads.removePartialDownload(chosen) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This only removes Oatcake’s partial download, not anything in Ollama.")
                }
        }
    }
}
