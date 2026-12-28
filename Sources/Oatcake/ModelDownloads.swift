// The language model's file, and search by meaning's: whether it's on this Mac, fetching it, and removing it.
// And the speech models' download from Settings › Models.

import Foundation
import OatcakeCore
import SwiftUI

@MainActor @Observable
final class ModelDownloads {
    /// What this part asks of the app around it.
    var app = AppServices()
    private var config: Config { app.config() }

    /// How far each language model's download has got (0 to 1) while one is under way, and why the
    /// last one stopped, by model.
    var modelDownloads: [String: Double] = [:]
    var modelDownloadErrors: [String: String] = [:]
    /// Bumps when a model's file arrives or is removed, so Settings looks at the disk again.
    var modelsVersion = 0
    private var modelDownloadTasks: [String: Task<Void, Error>] = [:]
    /// Told when a model's file has arrived (or Ollama's copy will do).
    @ObservationIgnored var arrived: @MainActor (LocalModel) -> Void = { _ in }

    /// The model chosen in Settings, when it's one Oatcake downloads and runs itself.
    var chosenModel: LocalModel? { LocalModels.find(config.llm.model) }

    /// "Downloading the language model: 42% of 5.0 GB", while the chosen one is on its way.
    var modelDownloadStatus: String? {
        guard let chosenModel, let fraction = modelDownloads[chosenModel.id] else { return nil }
        return "Downloading the language model: \(Int(fraction * 100))% of \(chosenModel.downloadSize)"
    }

    /// Starts downloading a model, or joins the download already under way. `asked`: someone asked
    /// for it in Settings › Models, rather than something that needs the model; only then is one
    /// that came down whole but didn't match fetched again (fetchTryingAgain).
    @discardableResult
    func downloadModel(_ model: LocalModel, asked: Bool = false) -> Task<Void, Error> {
        if let task = modelDownloadTasks[model.id] { return task }
        modelDownloadErrors.removeValue(forKey: model.id)
        let task = Task {
            defer {
                modelDownloadTasks.removeValue(forKey: model.id)
                modelDownloads.removeValue(forKey: model.id)
                modelsVersion += 1
            }
            let shared = await OllamaModels.shared.verifiedFile(model)
            try Task.checkCancellation()
            if shared == nil {
                modelDownloads[model.id] = 0
                // A connection that drops part-way is tried again by itself (fetchTryingAgain).
                do {
                    try await ModelDownload.fetchTryingAgain(model, asked: asked) { fraction in
                        Task { @MainActor in
                            if self.modelDownloadTasks[model.id] != nil { self.modelDownloads[model.id] = fraction }
                        }
                    }
                } catch {
                    logFailure(.models, "Downloading a model", error)
                    if !isCancellation(error) { modelDownloadErrors[model.id] = error.localizedDescription }
                    throw error
                }
            }
            arrived(model)
            // Search by meaning's model follows the language model, rather than sharing the
            // connection with it: summaries wait for the language model, and nothing waits for this.
            if model != LocalModels.embedding { Task { await fetchMeaningModelIfDue() } }
        }
        modelDownloadTasks[model.id] = task
        return task
    }

    func stopModelDownload(_ model: LocalModel) { modelDownloadTasks[model.id]?.cancel() }

    /// A partial file isn't the one llama.cpp is using. Leave any running model alone.
    func removePartialDownload(_ model: LocalModel) {
        let download = modelDownloadTasks[model.id]
        download?.cancel()
        Task {
            _ = try? await download?.value
            LocalModels.removePartialDownload(model)
            modelsVersion += 1
        }
    }

    /// Deletes a model's file, stopping its download or the model itself first.
    func removeModel(_ model: LocalModel) {
        let download = modelDownloadTasks[model.id]
        download?.cancel()
        Task {
            _ = try? await download?.value
            await ModelServer.shared.stop()
            LocalModels.remove(model)
            modelsVersion += 1
        }
    }

    /// Waits for the chosen model to be on this Mac, downloading it if it isn't. Ollama's identical
    /// copy will do, even while Oatcake's own is still on its way. A server of your own needs nothing.
    func ensureModel() async throws {
        guard let chosenModel, !(await LocalModels.isReady(chosenModel)) else { return }
        let download = downloadModel(chosenModel)
        // Looked at again every so often, so that whatever is waiting (a question, say) can be
        // stopped without stopping the download, and can go ahead with Ollama's copy if it arrives.
        while modelDownloadTasks[chosenModel.id] != nil {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(300))
            if await LocalModels.isReady(chosenModel) { return }
        }
        do {
            try await download.value
        } catch where isCancellation(error) {
            // The download was stopped (in Settings), not what was waiting for it.
            throw OatcakeError(modelNotDownloadedMessage)
        }
    }

    /**
     * Fetches search by meaning's model when Oatcake's own language model is on this Mac and it
     * isn't: after the language model's download, and at launch, so a Mac that already had the
     * language model gets it too. With a server of your own nothing is fetched, and Ask and search
     * work by words, as they did before.
     */
    func fetchMeaningModelIfDue() async {
        guard let chosenModel, await LocalModels.isReady(chosenModel), !(await LocalModels.isReady(LocalModels.embedding)) else { return }
        downloadModel(LocalModels.embedding)
    }

    /// Whether any model is on its way down.
    var isDownloading: Bool { !modelDownloadTasks.isEmpty }

    // MARK: - Speech models

    /// Why the last download from Settings stopped, and for which transcription model: a proxy, or
    /// the helper's own words.
    struct SpeechDownloadFailure: Equatable {
        var key: String
        var message: String
        var proxy: Bool
    }

    /// The transcription model Settings › Models is fetching now.
    var speechDownload: String?
    var speechDownloadFailure: SpeechDownloadFailure?
    /// Bumps when a download from Settings ends, so Settings looks at the disk again.
    var speechVersion = 0
    /// Calls whose own helper is fetching the speech models (the analysis's by recording id, the live
    /// transcript's as "live <id>"). Settings doesn't start a second download into the same folders meanwhile.
    var callsFetchingSpeech: Set<String> = []
    @ObservationIgnored private var speechTask: Task<Void, Never>?
    @ObservationIgnored private var speechHelper: ChildProcess.Handle?
    @ObservationIgnored private var speechStopped = false

    /// Whether Settings is fetching the speech models now.
    var isFetchingSpeech: Bool { speechTask != nil }

    /**
     * Fetches a transcription model's speech models in a helper (Oatcake --speech-models <key>), as a
     * call's analysis would. A helper, not here, because FluidAudio makes its download session once
     * per process from the environment, and the helper starts without a SOCKS proxy FluidAudio would
     * misread (ShellEnvironment.speechModelEnvironment), while this process keeps it for the
     * after-save command. Not while a call's helper is fetching them.
     */
    func downloadSpeechModels(_ key: String) {
        guard speechTask == nil, callsFetchingSpeech.isEmpty else { return }
        speechDownloadFailure = nil
        speechDownload = key
        speechStopped = false
        speechTask = Task {
            let result = try? await ChildProcess.run(Bundle.main.executableURL!, [HelperMode.speechModels, key],
                                                     environment: ShellEnvironment.speechModelEnvironment(), onStart: { process in
                Task { @MainActor in
                    // Stopped before its handle got here.
                    if self.speechStopped { process.terminate() } else { self.speechHelper = process }
                }
            })
            let outcome = (result?.stdout ?? "").split(separator: "\n").reversed()
                .compactMap { try? JSONDecoder().decode(AnalysisProgress.self, from: Data($0.utf8)) }
                .first { $0.done == true || $0.error != nil }
            if !speechStopped, outcome?.done != true {
                // A helper that said why has logged it.
                if outcome == nil, let result { logFailure(.models, "Downloading the speech models: the helper stopped", exitStatus(result.status)) }
                speechDownloadFailure = SpeechDownloadFailure(
                    key: key,
                    message: outcome?.error ?? "The download stopped unexpectedly (code \(result?.status ?? -1)).",
                    proxy: outcome?.failure == .proxy)
            }
            speechHelper = nil
            speechDownload = nil
            speechTask = nil
            speechVersion += 1
        }
    }

    /// Stops the download from Settings. FluidAudio carries on from the files already here next time.
    func stopSpeechDownload() {
        speechStopped = true
        speechHelper?.terminate()
    }

    /// Waits for the download from Settings, when there is one, so a call's helper doesn't fetch the
    /// same files into the same folders beside it.
    func waitForSpeechDownload() async { await speechTask?.value }

    /// A call's helper has started (or stopped) fetching the speech models itself.
    func callFetchingSpeech(_ id: String, _ fetching: Bool) {
        // Written only when it changes: what reads it is drawn again for any write.
        if fetching, !callsFetchingSpeech.contains(id) { callsFetchingSpeech.insert(id) }
        if !fetching, callsFetchingSpeech.contains(id) { callsFetchingSpeech.remove(id) }
    }
}
