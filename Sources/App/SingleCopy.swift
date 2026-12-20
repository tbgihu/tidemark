import AppKit
import ServiceManagement

/// Keeps Tidemark to one installed copy, at /Applications/Tidemark.app (`Copies`, `Placement`). Before anything
/// starts, a copy that opens:
///
/// - from a disk image, or translocated by macOS, offers Move to Applications: it copies itself there, checks the
///   copy's code signature, clears the quarantine of its own copy, replaces an older copy there and opens the new one.
/// - finds a newer copy, or one as new in its place: hands its login item over to that copy, opens it and quits.
/// - otherwise wins: every other copy gives up its login item, which only it can remove (`Tidemark --retire`), and
///   goes to the Trash; a copy left in ~/Applications moves to /Applications. It opens at login if a copy it
///   replaced did, and says what it did in one sentence.
///
/// One kind is installed at a time, a release or a build from source (`InstallChannel`), and the kind installed is
/// recorded (`InstallRecord`): a copy of that kind wins over one of the other whatever their versions. A release
/// opened over a build from source asks first (`ChannelSwitch`), before it claims to be the one Tidemark running.
///
/// Accounts, settings, history and the pinned signing key belong to no copy, and stay. `make install` does the same
/// from the command line (`retire_others` in scripts/lib.sh).
@MainActor
enum SingleCopy {
    /// The Info.plist key that names the clone a copy was built from.
    static let sourceKey = "TidemarkSource"
    private static let noticeKey = "placementNotice"
    /// Switch to Release was chosen: Move to Applications goes ahead without asking again, over any copy.
    private static var switching = false

    /// This copy's kind.
    static var channel: InstallChannel { InstallChannel(info: Bundle.main.infoDictionary ?? [:], sourceKey: sourceKey) }

    /// A release opened where a build from source is installed asks, once, before anything else: Switch to Release
    /// quits the build from source and records the release as installed, so `resolve` then replaces it (from the disk
    /// image, Move to Applications without asking again); Keep Source Build opens the build from source, moves this
    /// copy to the Trash unless it runs from the disk image or a translocated path, and quits.
    static func checkSwitch() {
        let this = Bundle.main.bundleURL
        let folders = Copies.folders()
        let others = Copies.others(than: this, named: "Tidemark", identifier: Paths.identifier, sourceKey: sourceKey, in: folders)
        guard InstalledCopy(at: this, identifier: Paths.identifier, sourceKey: sourceKey) != nil,
              case .ask(let kept, let clone) = ChannelSwitch.decide(running: channel, installed: Copies.installed(this, in: folders),
                                                                   record: InstallRecord.read(in: Paths.support), others: others)
        else { return }
        let app = NSApplication.shared
        app.activate()
        let alert = NSAlert()
        alert.messageText = "Switch Tidemark to the release?"
        alert.informativeText = ChannelSwitch.message(kept: kept, clone: clone)
        alert.addButton(withTitle: "Switch to Release")
        alert.addButton(withTitle: "Keep Source Build").keyEquivalent = "\u{1b}"
        if alert.runModal() == .alertFirstButtonReturn {
            quitOthers()
            InstallRecord(.release).write(in: Paths.support)
            if kept == nil, LoginItem.service.status == .enabled { try? LoginItem.service.register() }
            switching = true
            return
        }
        let readOnly = (try? this.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        let keep = ChannelSwitch.keep(this: this, temporary: Copies.temporary(this, readOnlyVolume: readOnly), kept: kept)
        if let trash = keep.trash {
            LaunchServices.unregister(trash)
            try? FileManager.default.trashItem(at: trash, resultingItemURL: nil)
        }
        if let open = keep.open { _ = tool("/usr/bin/open", [open.path]) }
        exit(0)
    }

    /// Quits every other running Tidemark, waiting 5 s at most for each.
    private static func quitOthers() {
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: Paths.identifier)
            where other.processIdentifier != getpid() {
            other.terminate()
            let deadline = Date().addingTimeInterval(5)
            while !other.isTerminated, Date() < deadline { RunLoop.current.run(until: .now + 0.1) }
            if !other.isTerminated { other.forceTerminate() }
        }
    }

    /// Whether this copy is installed where it can stay, rather than run from a disk image or a translocated path.
    static var installed: Bool { Copies.installed(Bundle.main.bundleURL, in: Copies.folders()) }

    /// At launch: true to carry on, false when this copy is quitting (for another copy, or a moved one).
    static func resolve() -> Bool {
        let this = Bundle.main.bundleURL
        let folders = Copies.folders()
        let manager = FileManager.default
        let canonical = Copies.canonical(named: "Tidemark", in: folders,
                                         systemWritable: manager.isWritableFile(atPath: folders[0].path))
        let readOnly = (try? this.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        let me = InstalledCopy(at: this, identifier: Paths.identifier, sourceKey: sourceKey)
        let others = Copies.installed(this, in: folders)
            ? Copies.others(than: this, named: "Tidemark", identifier: Paths.identifier, sourceKey: sourceKey, in: folders)
            : []
        switch Placement.decide(this: this, copy: me, others: others, folders: folders, canonical: canonical,
                                temporary: Copies.temporary(this, readOnlyVolume: readOnly),
                                recorded: InstallRecord.read(in: Paths.support)?.channel) {
        case .stay:
            record()
            showNotice()
            return true
        case .offerMove(let target):
            return offerMove(this, to: target)
        case .handOver(let winner):
            handOver(to: winner.url, leaving: this)
            return false
        case .keep(let retire, let target):
            var login = false, failed: [URL] = [], retired: [InstalledCopy] = []
            for other in retire {
                login = run(other.url, "--retire") == "on" || login
                LaunchServices.unregister(other.url)
                if (try? manager.trashItem(at: other.url, resultingItemURL: nil)) == nil { failed.append(other.url) }
                else { retired.append(other) }
            }
            if let target, failed.isEmpty, move(this, to: target, login: login, retired: retired) { return false }
            if login { _ = adopt() }
            if let text = PlacementNotice.text(name: "Tidemark", moved: nil, retired: retired, failed: failed) {
                UserDefaults.standard.set(text, forKey: noticeKey)
            }
            record()
            showNotice()
            return true
        }
    }

    /// Records this copy's kind as the one installed, once it is the copy kept in an Applications folder.
    private static func record() {
        guard installed else { return }
        InstallRecord(channel, clone: Updater.source).write(in: Paths.support)
    }

    /// Says, once, what the copy that won did: set by whichever copy did it, shown by the one that runs on.
    private static func showNotice() {
        guard let text = UserDefaults.standard.string(forKey: noticeKey) else { return }
        UserDefaults.standard.removeObject(forKey: noticeKey)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Only one copy of Tidemark is kept"
        alert.informativeText = text
        alert.runModal()
    }

    /// Moves this installed copy to `target` (from ~/Applications to /Applications), then opens it there: the login
    /// item goes with it. False when it couldn't move, and stays where it is.
    private static func move(_ this: URL, to target: URL, login otherLogin: Bool, retired: [InstalledCopy]) -> Bool {
        let service = SMAppService.mainApp, mine = service.status == .enabled
        if service.status != .notRegistered { try? service.unregister() }    // while it is still at this path
        guard (try? FileManager.default.moveItem(at: this, to: target)) != nil else {
            if mine { try? service.register() }
            return false
        }
        LaunchServices.unregister(this)
        let login = mine || otherLogin
        if let text = PlacementNotice.text(name: "Tidemark", moved: target, retired: retired, failed: []) {
            UserDefaults.standard.set(text, forKey: noticeKey)
        }
        relaunch(target, login: login)
        return true
    }

    /// From a disk image or a translocated path: Move to Applications copies this copy to `target`, checks it, and
    /// opens it, replacing an older copy there; a newer one there is opened instead. Not Now carries on from here.
    /// After Switch to Release it goes ahead without asking, and replaces the build from source there whatever its version.
    private static func offerMove(_ this: URL, to target: URL) -> Bool {
        if !switching {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "Move Tidemark to Applications?"
            alert.informativeText = "Tidemark is running from \(this.path.contains("/AppTranslocation/") ? "a temporary location" : "the disk image"), where it can’t update itself or open at login. Move it to \(PlacementNotice.abbreviate(target.deletingLastPathComponent())), where it stays."
            alert.addButton(withTitle: "Move to Applications")
            alert.addButton(withTitle: "Not Now")
            guard alert.runModal() == .alertFirstButtonReturn else { return true }
        }
        let manager = FileManager.default
        let me = InstalledCopy(at: this, identifier: Paths.identifier, sourceKey: sourceKey)
        if let there = InstalledCopy(at: target, identifier: Paths.identifier, sourceKey: sourceKey),
           let me, me.older(than: there), !(switching && there.channel != me.channel) {
            fail("A newer Tidemark (\(there.described)) is already in \(PlacementNotice.abbreviate(target.deletingLastPathComponent())), so this one isn’t copied there. That one opens instead.")
            relaunch(target, login: false)
            return false
        }
        let copy = target.deletingLastPathComponent().appending(path: ".Tidemark-\(UUID().uuidString).app")
        defer { try? manager.removeItem(at: copy) }
        guard tool("/usr/bin/ditto", [this.path, copy.path]),
              tool("/usr/bin/codesign", ["--verify", "--strict", copy.path]),
              InstalledCopy(at: copy, identifier: Paths.identifier, sourceKey: sourceKey) != nil else {
            fail("Tidemark couldn’t be copied to \(PlacementNotice.abbreviate(target.deletingLastPathComponent())), or the copy’s signature didn’t check out. Drag Tidemark there in Finder instead.")
            return true
        }
        _ = tool("/usr/bin/xattr", ["-dr", "com.apple.quarantine", copy.path])
        var login = false
        var retired: [InstalledCopy] = []
        if let old = InstalledCopy(at: target, identifier: Paths.identifier, sourceKey: sourceKey) {
            login = run(target, "--retire") == "on"
            LaunchServices.unregister(target)
            guard (try? manager.trashItem(at: target, resultingItemURL: nil)) != nil else {
                fail("The Tidemark already in \(PlacementNotice.abbreviate(target.deletingLastPathComponent())) couldn’t be moved to the Trash. Drag it there in Finder, then open Tidemark again.")
                return true
            }
            retired.append(old)
        }
        guard (try? manager.moveItem(at: copy, to: target)) != nil else {
            fail("Tidemark couldn’t be moved into \(PlacementNotice.abbreviate(target.deletingLastPathComponent())). Drag it there in Finder instead.")
            return true
        }
        if let text = PlacementNotice.text(name: "Tidemark", moved: target, retired: retired, failed: []) {
            UserDefaults.standard.set(text, forKey: noticeKey)
        }
        relaunch(target, login: login)
        return false
    }

    /// Another copy wins: it opens at login in this one's place if this one did, and opens now; this one quits.
    private static func handOver(to winner: URL, leaving this: URL) {
        let login = SMAppService.mainApp.status == .enabled
        if SMAppService.mainApp.status != .notRegistered { try? SMAppService.mainApp.unregister() }
        relaunch(winner, login: login)
    }

    /// Opens `app` (at login too when `login`) as a new instance, then quits this one.
    private static func relaunch(_ app: URL, login: Bool) {
        if login { _ = run(app, "--adopt") }
        Instance.release()                              // or the other would hand off to this one, and quit
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    private static func fail(_ text: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Tidemark wasn’t moved"
        alert.informativeText = text
        alert.runModal()
    }

    /// Runs a system tool, waiting for it: true when it succeeded.
    private static func tool(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// `Tidemark --retire`, run by the copy that is kept: unregisters this copy's login item. True when it was on.
    nonisolated static func retire() async -> Bool {
        let service = SMAppService.mainApp
        let on = service.status == .enabled
        if service.status != .notRegistered { try? await service.unregister() }
        return on
    }

    /// `Tidemark --adopt`: opens this copy at login, in place of the one retired.
    nonisolated static func adopt() -> Bool {
        (try? SMAppService.mainApp.register()) != nil
    }

    /// What a copy's executable prints for `argument`, waiting 5 s at most: a copy that doesn't answer is stopped.
    private static func run(_ app: URL, _ argument: String) -> String {
        let process = Process(), output = Pipe()
        process.executableURL = app.appending(path: "Contents/MacOS/Tidemark")
        process.arguments = [argument]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning, Date() < deadline { usleep(50_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// LaunchServices forgets a copy about to be removed, so nothing opens it from the Trash.
enum LaunchServices {
    static func unregister(_ app: URL) {
        let process = Process()
        process.executableURL = URL(filePath: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
        process.arguments = ["-u", app.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil { process.waitUntilExit() }
    }
}
