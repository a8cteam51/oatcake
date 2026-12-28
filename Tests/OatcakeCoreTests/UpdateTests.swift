import AVFoundation
import CryptoKit
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct UpdateTests {
    /// Signed by the Release workflow's Node script; checked here with CryptoKit.
    @Test func readsTheRealManifest() throws {
        let m = try Update.readManifest(Data(contentsOf: fixture("latest-0.3.0.json")))
        #expect(m.version == "0.3.0")
        #expect(m.bundleID == "local.oatcake")
        #expect(m.zip.name == "Oatcake-v0.3.0-arm64.zip")
    }

    @Test func refusesATamperedManifest() throws {
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture("latest-0.3.0.json"))) as! [String: String]
        var payload = String(decoding: Data(base64Encoded: json["payload"]!)!, as: UTF8.self)
        payload = payload.replacingOccurrences(of: "0.3.0", with: "9.9.9")
        json["payload"] = Data(payload.utf8).base64EncodedString()
        #expect(throws: OatcakeError("The update information isn't signed with Oatcake's release key.")) {
            try Update.readManifest(JSONSerialization.data(withJSONObject: json))
        }
    }

    @Test func versions() {
        #expect(Update.compareVersions("0.10.0", "0.9.9") == 1)
        #expect(Update.compareVersions("1.0", "1.0.0") == 0)
        #expect(Update.compareVersions("0.3.0", "0.4.0") == -1)
    }

    /// The update information is signed, and then every field has to be what it should be. The key
    /// here is made for the test; the manifest is in the shape the Release workflow writes.
    @Test func checksEveryField() throws {
        let key = Curve25519.Signing.PrivateKey()
        let keys = [key.publicKey.rawRepresentation.base64EncodedString()]
        func envelope(_ change: (inout Update.Manifest) -> Void = { _ in }, signedBy signer: Curve25519.Signing.PrivateKey? = nil) throws -> Data {
            var manifest = Update.Manifest(bundleID: "local.oatcake", version: "0.5.0", minimumSystemVersion: "15.0", published: "2026-11-14T10:00:00Z", notes: "- A change",
                                           zip: .init(name: "Oatcake-v0.5.0-arm64.zip", url: "https://example.com/Oatcake-v0.5.0-arm64.zip", sha256: String(repeating: "ab", count: 32), size: 1_000))
            change(&manifest)
            let payload = try JSONEncoder().encode(manifest)
            let signature = try (signer ?? key).signature(for: payload)
            return try JSONSerialization.data(withJSONObject: ["payload": payload.base64EncodedString(), "signature": signature.base64EncodedString()])
        }
        #expect(try Update.readManifest(envelope(), keys: keys).version == "0.5.0")
        // Signed, but by a key Oatcake doesn't ship: refused before anything in it is looked at.
        #expect(throws: OatcakeError("The update information isn't signed with Oatcake's release key.")) {
            try Update.readManifest(envelope(signedBy: Curve25519.Signing.PrivateKey()), keys: keys)
        }
        #expect(throws: OatcakeError("The update information isn't in the expected format.")) { try Update.readManifest(Data("{}".utf8), keys: keys) }
        let incomplete = OatcakeError("The update information is incomplete.")
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.bundleID = "local.other" }, keys: keys) }
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.version = "0.5" }, keys: keys) }
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.version = "0.5.0; rm" }, keys: keys) }
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.minimumSystemVersion = "fifteen" }, keys: keys) }
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.zip.name = "../Oatcake.zip" }, keys: keys) }
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.zip.name = "Oatcake.dmg" }, keys: keys) }
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.zip.url = "http://example.com/Oatcake.zip" }, keys: keys) }
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.zip.sha256 = "abc" }, keys: keys) }
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.zip.sha256 = String(repeating: "AB", count: 32) }, keys: keys) }
        #expect(throws: incomplete) { try Update.readManifest(envelope { $0.zip.size = 0 }, keys: keys) }
    }

    /// The release's zip is read as it arrives, in pieces, and kept only when it's the size and
    /// checksum the release gave.
    @Test func downloadsTheZip() async throws {
        let zip = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ $0 / 11) })
        let server = try await StandIn { request in request.path == "/gone.zip" ? StandIn.Response(status: 404) : StandIn.Response(body: zip) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func manifest(name: String = "Oatcake-v0.5.0-arm64.zip", at address: String? = nil, size: Int = zip.count,
                      sha256: String = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()) -> Update.Manifest {
            Update.Manifest(bundleID: "local.oatcake", version: "0.5.0", minimumSystemVersion: "15.0", published: "2026-11-14T10:00:00Z", notes: "- A change",
                            zip: .init(name: name, url: (address ?? server.address) + "/" + name, sha256: sha256, size: size))
        }
        let told = Locked([Double]())
        let file = try await Update.downloadZip(manifest(), into: dir) { told.value.append($0) }
        #expect(try Data(contentsOf: file) == zip)
        #expect(told.value.count >= 2 && told.value.count <= 4 && told.value.last == 1)

        await #expect(throws: OatcakeError("The download is bigger than the release said it would be.")) {
            _ = try await Update.downloadZip(manifest(size: zip.count - 1), into: dir) { _ in }
        }
        await #expect(throws: OatcakeError("The download stopped early (\(zip.count) of \(zip.count + 1) bytes).")) {
            _ = try await Update.downloadZip(manifest(size: zip.count + 1), into: dir) { _ in }
        }
        await #expect(throws: OatcakeError("The download doesn't match the release's checksum.")) {
            _ = try await Update.downloadZip(manifest(sha256: String(repeating: "ab", count: 32)), into: dir) { _ in }
        }
        await #expect(throws: OatcakeError("The download failed (HTTP 404).")) {
            _ = try await Update.downloadZip(manifest(name: "gone.zip"), into: dir) { _ in }
        }
        await #expect(throws: OatcakeError("Couldn't download the update. Check your connection and try again.")) {
            _ = try await Update.downloadZip(manifest(at: "http://127.0.0.1:9"), into: dir) { _ in }
        }
    }

    /// A swap that can't be started leaves no staged copy beside the app.
    @Test func aSwapThatCantStartLeavesNothingBehind() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-swap-\(UUID().uuidString)")
        let staged = dir.appendingPathComponent(".Oatcake-update.app")
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // A file stands where the log's folder would be, so the swap fails before anything is started.
        let blocker = dir.appendingPathComponent("not-a-folder")
        try Data().write(to: blocker)
        #expect(throws: (any Error).self) {
            try Update.swapAfterExit(installed: dir.appendingPathComponent("Oatcake.app"), staged: staged, log: blocker.appendingPathComponent("update.log"))
        }
        #expect(!FileManager.default.fileExists(atPath: staged.path))
    }

    /// A made-up Oatcake.app in `folder`: a program of macOS's own under Oatcake's name, signed ad hoc,
    /// which needs no certificate and no keychain. It's never run.
    private func madeUpApp(in folder: URL, id: String = "local.oatcake", version: String = "0.5.0", named name: String = "Oatcake.app") throws -> URL {
        let app = folder.appendingPathComponent(name), macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent("Oatcake"))
        try "Made up.".write(to: app.appendingPathComponent("Contents/Resources/about.txt"), atomically: true, encoding: .utf8)
        let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Oatcake", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try runCapturing("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        return app
    }

    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A release's zip is unpacked with its signature whole, and only when it holds Oatcake.app alone,
    /// and that's Oatcake, at the version the release says.
    @Test func unpacksOnlyOatcakeAtItsVersion() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let manifest = Update.Manifest(bundleID: "local.oatcake", version: "0.5.0", minimumSystemVersion: "15.0", published: "2026-11-14T10:00:00Z", notes: "- A change",
                                       zip: .init(name: "Oatcake-v0.5.0-arm64.zip", url: "https://example.com/Oatcake-v0.5.0-arm64.zip", sha256: "", size: 1))
        /// Unpacks a zip of what `make` puts in a folder, as the Release workflow zips the app.
        func unpack(_ name: String, _ make: (URL) throws -> Void) throws -> URL {
            let folder = dir.appendingPathComponent(name), zip = dir.appendingPathComponent(name + ".zip")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try make(folder)
            try runCapturing("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", folder.path, zip.path])
            let into = dir.appendingPathComponent(name + " unpacked")
            try FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
            return try Update.unpack(zip, into: into, manifest: manifest)
        }
        let app = try unpack("right") { _ = try madeUpApp(in: $0) }
        #expect(app.lastPathComponent == "Oatcake.app" && Update.satisfies(app, #"identifier "local.oatcake""#))

        #expect(throws: OatcakeError("The download isn't Oatcake.")) { try unpack("another app") { _ = try madeUpApp(in: $0, id: "local.other") } }
        #expect(throws: OatcakeError("The download isn't Oatcake 0.5.0.")) { try unpack("another version") { _ = try madeUpApp(in: $0, version: "0.4.0") } }
        let notAlone = OatcakeError("The download doesn't contain just Oatcake.app.")
        #expect(throws: notAlone) {
            try unpack("something else too") {
                _ = try madeUpApp(in: $0)
                try "Extra.".write(to: $0.appendingPathComponent("Read me.txt"), atomically: true, encoding: .utf8)
            }
        }
        #expect(throws: notAlone) { try unpack("another name") { _ = try madeUpApp(in: $0, named: "Oatmeal.app") } }
        // A zip that isn't one is ditto's to refuse.
        let broken = dir.appendingPathComponent("broken.zip")
        try Data("Not a zip.".utf8).write(to: broken)
        #expect(throws: OatcakeError.self) { try Update.unpack(broken, into: dir, manifest: manifest) }
    }

    /// The new copy has to be whole and meet the running one's own requirement: one changed since it
    /// was signed doesn't, nor does another build, and neither is left staged beside the app.
    @Test func onlyAnAppWithTheSameSignatureIsStaged() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        func folder(_ name: String) throws -> URL {
            let folder = dir.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }
        let app = try madeUpApp(in: folder("new"))
        let requirement = try Update.designatedRequirement(app)
        // An ad-hoc signature names only itself, so no other build can meet it.
        #expect(Update.isAdHoc(requirement))
        #expect(!Update.isAdHoc(#"identifier "local.oatcake" and certificate leaf = H"00112233445566778899aabbccddeeff00112233""#))
        let anotherBuild = try madeUpApp(in: folder("another"), version: "0.6.0")
        #expect(Update.satisfies(app, requirement) && !Update.satisfies(anotherBuild, requirement))
        #expect(Update.satisfies(app, #"identifier "local.oatcake""#) && !Update.satisfies(app, #"identifier "local.other""#))

        let installed = try folder("Applications").appendingPathComponent("Oatcake.app")
        let staged = installed.deletingLastPathComponent().appendingPathComponent(".Oatcake-update.app")
        // One left from before is replaced, not added to.
        try FileManager.default.createDirectory(at: staged.appendingPathComponent("Contents/Left over"), withIntermediateDirectories: true)
        #expect(try Update.stage(app, beside: installed, requirement: requirement).path == staged.path)
        #expect(try Update.designatedRequirement(staged) == requirement && Update.satisfies(staged, requirement))
        let refused = OatcakeError("The copied update failed its signature check.")
        #expect(throws: refused) { try Update.stage(anotherBuild, beside: installed, requirement: requirement) }
        #expect(!FileManager.default.fileExists(atPath: staged.path))

        // Changed after it was signed: a file in it, though its program is as it was.
        try "Changed.".write(to: app.appendingPathComponent("Contents/Resources/about.txt"), atomically: true, encoding: .utf8)
        #expect(!Update.satisfies(app, requirement))
        #expect(throws: refused) { try Update.stage(app, beside: installed, requirement: requirement) }
        #expect(!FileManager.default.fileExists(atPath: staged.path))

        // Not signed at all.
        try runCapturing("/usr/bin/codesign", ["--remove-signature", anotherBuild.path])
        #expect(throws: OatcakeError("Couldn't read Oatcake's code signature.")) { try Update.designatedRequirement(anotherBuild) }
    }

    /// The swap script itself, on folders of the test's own, with a stand-in for `open`. Its moves go
    /// through a stand-in for `mv` too, which can change the folder just before one of them, as another
    /// program would have to in the moment between two: `before` is what it does then, by the move's
    /// number, in the folder the app is in. "exit 1" there is a move that fails.
    private func swap(installed: Bool = true, before: [Int: String] = [:]) throws -> (folder: URL, log: String, opened: String) {
        let dir = try scratch(), fm = FileManager.default
        let folder = dir.appendingPathComponent("Applications"), stand = dir.appendingPathComponent("stand-ins")
        let dest = folder.appendingPathComponent("Oatcake.app"), staged = folder.appendingPathComponent(".Oatcake-update.app")
        for (app, says) in [(dest, "old"), (staged, "new")] where installed || app == staged {
            try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            try says.write(to: app.appendingPathComponent("Contents/version"), atomically: true, encoding: .utf8)
        }
        try fm.createDirectory(at: stand, withIntermediateDirectories: true)
        for (number, what) in before { try what.write(to: stand.appendingPathComponent("before-\(number)"), atomically: true, encoding: .utf8) }
        let programs = ["mv": """
            #!/bin/sh
            here="$(dirname "$0")"
            echo x >> "$here/moves"
            number=$(wc -l < "$here/moves" | tr -d ' ')
            cd "$here/../Applications"
            if [ -f "$here/before-$number" ]; then . "$here/before-$number"; fi
            exec /bin/mv "$@"
            """, "open": """
            #!/bin/sh
            printf '%s' "$1" > "$(dirname "$0")/opened"
            """]
        for (name, script) in programs { try writeAtomic(stand.appendingPathComponent(name), script + "\n", permissions: 0o755) }
        // The Oatcake it waits for has quit already.
        let gone = Process()
        gone.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try gone.run()
        gone.waitUntilExit()
        let log = try runCapturing("/usr/bin/env", ["PATH=\(stand.path):/usr/bin:/bin", "/bin/sh", "-c", "exec 2>&1\n" + Update.swapScript, "oatcake-update",
                                                    String(gone.processIdentifier), dest.path, staged.path, stand.appendingPathComponent("open").path])
        let opened = readText(stand.appendingPathComponent("opened"))
        return (folder, log, String(opened.dropFirst(folder.path.count + 1)))
    }

    /// What's in the folder a swap was made in: each app with the copy it is, and anything else as "?".
    private func contents(_ folder: URL) throws -> [String: String] {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return Dictionary(uniqueKeysWithValues: names.map { name in
            let says = readText(folder.appendingPathComponent(name).appendingPathComponent("Contents/version"))
            return (name.replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression), says.isEmpty ? "?" : says)
        })
    }

    @Test func swapsTheNewCopyIn() throws {
        let (folder, log, opened) = try swap()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        #expect(try contents(folder) == ["Oatcake.app": "new"])
        #expect(opened == "Oatcake.app" && log.hasSuffix("\nupdated\n"))
    }

    /// One move that fails leaves the old copy in its place, and that's what's opened.
    @Test(arguments: [(1, "couldn't move the old copy aside; kept it"), (2, "couldn't move the update into place; kept the old copy")])
    func aMoveThatFailsKeepsTheOldCopy(move: Int, says: String) throws {
        let (folder, log, opened) = try swap(before: [move: "exit 1"])
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        #expect(try contents(folder) == ["Oatcake.app": "old"])
        #expect(opened == "Oatcake.app" && log.hasSuffix("\n\(says)\n"))
    }

    /// Neither copy could be moved into place: the old one is kept beside it where it can be seen, or
    /// where it is if that fails too, and it's opened. The log says which, and no empty file is left
    /// under the app's name.
    @Test func whenNeitherCopyCanBeMovedInTheOldOneIsKeptAndOpened() throws {
        let (folder, log, opened) = try swap(before: [2: "exit 1", 3: "exit 1"])
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        #expect(try contents(folder) == ["Oatcake (old copy).app": "old"])
        #expect(opened == "Oatcake (old copy).app" && log.hasSuffix("; the old copy is now \(folder.path)/Oatcake (old copy).app\n"))

        let (stuck, stuckLog, stuckOpened) = try swap(before: [2: "exit 1", 3: "exit 1", 4: "exit 1"])
        defer { try? FileManager.default.removeItem(at: stuck.deletingLastPathComponent()) }
        #expect(try contents(stuck) == [".Oatcake-old-#.app": "old"])
        #expect(stuckOpened.hasPrefix(".Oatcake-old-") && stuckLog.hasSuffix("; the old copy is now \(stuck.path)/\(stuckOpened)\n"))
    }

    /// A folder that appears where the app goes, just before the new copy is moved there or the old one
    /// back: neither is left inside it, it isn't touched, and it isn't called an update.
    @Test(arguments: [[2: "mkdir Oatcake.app"], [2: "exit 1", 3: "mkdir Oatcake.app"]])
    func aFolderInTheAppsPlaceIsLeftAlone(before: [Int: String]) throws {
        let (folder, log, opened) = try swap(before: before)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        #expect(try contents(folder) == ["Oatcake.app": "?", "Oatcake (old copy).app": "old"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Oatcake.app").path).isEmpty)
        #expect(opened == "Oatcake (old copy).app" && !log.contains("updated"))
    }

    /// An app that's gone by the time of the swap (moved to the Trash, say) isn't replaced by an empty file.
    @Test func anAppThatHasGoneLeavesNoEmptyFile() throws {
        let (folder, _, _) = try swap(installed: false)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        #expect(try contents(folder).isEmpty)
    }
}
