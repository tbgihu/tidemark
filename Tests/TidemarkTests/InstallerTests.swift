import Foundation
import Testing

/// What an update needs to finish once Tidemark has quit: its lock, and macOS leaving the installer alone.
struct InstallerTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Runs `lock` from scripts/lib.sh in a home folder of its own: held until the script ends, then released.
    @Test func theLockIsHeldUntilTheScriptEnds() throws {
        let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-fc", "source scripts/lib.sh; lock; [[ -f $stage.lock ]] && print held"]
        process.currentDirectoryURL = Self.root
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardOutput = output
        try process.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(printed == "held\n")
        #expect(!FileManager.default.fileExists(atPath: home.path + "/Library/Caches/Tidemark/update.lock"))
    }

    /// macOS ends what an app with NSSupportsSuddenTermination started 3 seconds after the app quits.
    @Test func theInstallerOutlivesTheApp() throws {
        let data = try Data(contentsOf: Self.root.appending(path: "Support/Info.plist"))
        let info = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(info["NSSupportsSuddenTermination"] == nil)
    }
}
