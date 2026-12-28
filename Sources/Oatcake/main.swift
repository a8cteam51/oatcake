// Oatcake.app's one executable: the app, or with --analyse <recording folder> the helper that
// analyses one recording, or with --live <recording folder> the one that transcribes a call while
// it's recorded, or with --menu-bar the one that draws the menu bar item, or with --mcp the MCP
// server another app on this Mac starts to read your saved meetings, or with --speech-models <model>
// the one that fetches a transcription model's speech models for Settings › Models. All report as
// JSON lines on standard output.

import Foundation
import OatcakeCore

if let flag = CommandLine.arguments.firstIndex(of: HelperMode.analyse), flag + 1 < CommandLine.arguments.count {
    let dir = URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
    let output = FileHandle.standardOutput
    let post: @Sendable (AnalysisProgress) -> Void = { progress in
        if let data = try? JSONEncoder().encode(progress) { output.write(data + Data("\n".utf8)) }
    }
    // Oatcake quitting (or crashing) ends this too: launchd is its parent then, and nothing would read
    // what it says. Left running, it went on until a write failed, and a reopened Oatcake could start a
    // second on the same folder; reopened, Oatcake analyses the recording again from the start.
    // The watch is made in OatcakeCore (whenParentChanges says why it mustn't be written out here).
    let parentCheck = whenParentChanges { exit(0) }
    Task {
        do {
            try await analyse(dir, report: post)
            post(AnalysisProgress(done: true))
            exit(0)
        } catch {
            logFailure(.calls, "Analysing a recording", error)
            let failure = analysisFailure(error)
            post(AnalysisProgress(error: error.localizedDescription, failure: failure))
            // The load it gave up on is still stuck in this process, and what exit() runs on the way out
            // could wait for it: Oatcake hears what went wrong only once this has gone.
            if failure == .modelsStuck { _exit(1) }
            exit(1)
        }
    }
    withExtendedLifetime(parentCheck) { dispatchMain() }
} else if let flag = CommandLine.arguments.firstIndex(of: HelperMode.live), flag + 1 < CommandLine.arguments.count {
    // The live transcript of a recording still being made: one JSON line per finished stretch of speech.
    let dir = URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
    let output = FileHandle.standardOutput
    let post: @Sendable (LiveEvent) -> Void = { event in
        if let data = try? JSONEncoder().encode(event) { output.write(data + Data("\n".utf8)) }
    }
    // Oatcake quitting (or crashing) ends this too, as it does the analysis: whether it's downloading
    // or loading the speech models, which can take minutes, or listening.
    let parentCheck = whenParentChanges { exit(0) }
    Task {
        do {
            try await transcribeLive(dir, report: post)
            exit(0)
        } catch {
            logFailure(.calls, "Transcribing a call as it's recorded", error)
            // Shown after "The live transcript stopped: ".
            post(LiveEvent(error: isProxyFailure(error)
                ? "a proxy on this Mac stopped the speech models downloading. Download them in Settings › Models, then turn the live transcript off and on in Settings › General."
                : error.localizedDescription))
            exit(1)
        }
    }
    withExtendedLifetime(parentCheck) { dispatchMain() }
} else if let flag = CommandLine.arguments.firstIndex(of: HelperMode.speechModels), flag + 1 < CommandLine.arguments.count {
    // Settings › Models' Download now. A helper of its own, started without a SOCKS proxy that
    // FluidAudio would misread (ShellEnvironment.speechModelEnvironment), as the two that fetch them
    // during and after a call are. It says how it went as the analysis does (done, or error).
    let key = CommandLine.arguments[flag + 1]
    let output = FileHandle.standardOutput
    let post: @Sendable (AnalysisProgress) -> Void = { progress in
        if let data = try? JSONEncoder().encode(progress) { output.write(data + Data("\n".utf8)) }
    }
    // Oatcake quitting ends this too: nothing would read it, and the next download carries on.
    let parentCheck = whenParentChanges { exit(0) }
    Task {
        do {
            let config = Config.load()
            try await SpeechModels.fetch(key, language: config.asrLanguage, jargon: config.jargon)
            post(AnalysisProgress(done: true))
            exit(0)
        } catch {
            logFailure(.models, "Downloading the speech models", error)
            post(AnalysisProgress(error: error.localizedDescription, failure: isProxyFailure(error) ? .proxy : .speechModels))
            exit(1)
        }
    }
    withExtendedLifetime(parentCheck) { dispatchMain() }
} else if CommandLine.arguments.contains(HelperMode.mcp) {
    // No window, no Dock icon: it answers the app that started it until that app closes its end.
    exit(MCPServer.run())
} else if CommandLine.arguments.contains(MenuBarLink.flag) {
    MainActor.assumeIsolated { MenuBarHelper.run() }
} else {
    OatcakeApp.main()
}
