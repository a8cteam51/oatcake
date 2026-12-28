// The language-model benchmark: Oatcake's own summary (with its to-dos and chapters), name
// suggestions and Ask, run against one of its models on the made-up test call in Benchmark/, with
// every reply kept for scoring. Benchmark/run.sh starts it with OATCAKE_DATA_DIR and
// OATCAKE_LLAMA_DIR set, so it leaves your own Oatcake folder alone; without a data folder of its
// own it doesn't run. See Benchmark/README.md.
//
//   OatcakeBench <model id> --call <dir> --out <dir> [--runs 3] [--tasks summary,names,ask]
//                [--reasoning on|off] [--tag <name>]
//
// --reasoning sets every task's switch; without it, each task is as the model starts in Oatcake.

import Foundation
import OatcakeCore

func usage() -> Never {
    print("usage: OatcakeBench <model id> --call <dir> --out <dir> [--runs 3] [--tasks summary,names,ask] [--reasoning on|off] [--tag <name>]")
    print("models: " + LocalModels.all.map(\.id).joined(separator: ", "))
    exit(2)
}

// First of all: in the app's own data folder it would stop the model server the app has running, and
// download models there.
guard Paths.data.resolvingSymlinksInPath().path != Paths.usual.resolvingSymlinksInPath().path else {
    print("OatcakeBench needs a data folder of its own, so that it leaves your Oatcake’s alone. Start it with Benchmark/run.sh, which gives it one, or set OATCAKE_DATA_DIR to another folder.")
    exit(2)
}

var options: [String: String] = [:]
var rest = Array(CommandLine.arguments.dropFirst())
guard let id = rest.first, !id.hasPrefix("-") else { usage() }
rest.removeFirst()
while let flag = rest.first, flag.hasPrefix("--"), rest.count >= 2 {
    options[String(flag.dropFirst(2))] = rest[1]
    rest.removeFirst(2)
}
guard rest.isEmpty, let model = LocalModels.find(id), let callDir = options["call"], let outDir = options["out"] else { usage() }
let runs = Int(options["runs"] ?? "3") ?? 3
guard runs >= 1 else { usage() }
let tasks = Set((options["tasks"] ?? "summary,names,ask").split(separator: ",").map(String.init))
let reasoning = options["reasoning"]
guard reasoning == nil || reasoning == "on" || reasoning == "off" else { usage() }

// The model's file, the way Oatcake gets it: from its fixed revision, checked against its SHA-256.
if !LocalModels.isDownloaded(model) {
    print("Downloading \(model.title) (\(model.downloadSize)) to \(LocalModels.directory.path)")
    try await ModelDownload.fetch(model) { _ in }
}

let call = URL(fileURLWithPath: callDir, isDirectory: true)
let name = [id, reasoning.map { "reasoning-" + $0 }, options["tag"]].compactMap { $0 }.joined(separator: "-")
let out = URL(fileURLWithPath: outDir, isDirectory: true).appendingPathComponent(name)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-bench-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: root) }

var config = Config.defaults()
config.myName = "John Doe"
config.outputDir = root.path
config.llm = LlmConfig(model: id)
if let reasoning {
    let on = reasoning == "on"
    config.llm.reasoning = LlmConfig.Reasoning(summary: on, todos: on, names: on, ask: on, sharing: on)
}
let rel = "Pebble/2026-11-24 1000 Pebble launch planning"
let meetingDir = root.appendingPathComponent(rel)
try FileManager.default.createDirectory(at: meetingDir, withIntermediateDirectories: true)
for file in ["transcript.md", "meeting.json"] {
    try FileManager.default.copyItem(at: call.appendingPathComponent(file), to: meetingDir.appendingPathComponent(file))
}

// Each task's share of the server's log, where llama.cpp writes its timings for every request.
let serverLog = await ModelServer.shared.log
var logOffset = (try? Data(contentsOf: serverLog).count) ?? 0
var timings: [String] = []
@MainActor func note(_ task: String, _ run: Int, _ seconds: Double) throws {
    let text = (try? Data(contentsOf: serverLog)) ?? Data()
    if text.count < logOffset { logOffset = 0 }
    let new = String(decoding: text.dropFirst(logOffset), as: UTF8.self)
    logOffset = text.count
    let file = out.appendingPathComponent("server.log")
    if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("\n==== \(task) \(run)\n\(new)".utf8))
    try handle.close()
    timings.append("\(task)\t\(run)\t\(String(format: "%.1f", seconds))")
    try (timings.joined(separator: "\n") + "\n").write(to: out.appendingPathComponent("timings.tsv"), atomically: true, encoding: .utf8)
    print("\(name) \(task) \(run): \(String(format: "%.1f", seconds)) s")
}
@MainActor func timed<T>(_ work: () async throws -> T) async throws -> (T, Double) {
    let start = Date()
    let value = try await work()
    return (value, Date().timeIntervalSince(start))
}
@MainActor func write(_ text: String, _ file: String) throws {
    try text.write(to: out.appendingPathComponent(file), atomically: true, encoding: .utf8)
}

if tasks.contains("summary") {
    for i in 1...runs {
        do {
            let (draft, seconds) = try await timed { try await draftSummary(config, meeting: rel) }
            try write(draft.summary, "summary-\(i).md")
            try write(draft.todo + (draft.todoProblem.map { "\nPROBLEM: \($0)\n" } ?? ""), "todo-\(i).md")
            try write(draft.chapters.map { "[\($0.stamp)] \($0.title)" }.joined(separator: "\n") + "\n", "chapters-\(i).md")
            try note("summary", i, seconds)
        } catch {
            try write("ERROR: \(error)\n", "summary-\(i).md")
            try note("summary-error", i, 0)
        }
    }
}
if tasks.contains("names") {
    for i in 1...runs {
        let dir = root.appendingPathComponent("names-\(i)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: call.appendingPathComponent("analysis.json"), to: dir.appendingPathComponent("analysis.json"))
        let (_, seconds) = try await timed { await suggestNames(dir, config: config) }
        let analysis = try readJSON(Analysis.self, dir.appendingPathComponent("analysis.json"))
        var result: [String: String] = [:]
        for speaker in analysis.speakers { result[speaker.id] = speaker.suggestion?.name ?? "-" }
        if let error = analysis.nameSuggestionError { result["error"] = error }
        try write(try encodeJSON(result), "names-\(i).json")
        try note("names", i, seconds)
    }
}
if tasks.contains("ask") {
    let questions = ["What did Joe Bloggs commit to?", "When is the launch, and did Android make it?"]
    for (q, question) in questions.enumerated() {
        for i in 1...max(1, runs - 1) {
            do {
                let (answer, seconds) = try await timed { try await ask(config, meeting: rel, question: question) }
                try write("Q: \(question)\n\n\(answer)\n", "ask-\(q + 1)-\(i).md")
                try note("ask\(q + 1)", i, seconds)
            } catch {
                try write("Q: \(question)\n\nERROR: \(error)\n", "ask-\(q + 1)-\(i).md")
                try note("ask\(q + 1)-error", i, 0)
            }
        }
    }
}
await ModelServer.shared.stop()
