import Foundation

/// How a copy of the app was installed: built from a clone with `make install` (`source`), or from a release's disk
/// image (`release`). The build records it in the copy's Info.plist (`key`, set by scripts/build.sh), so it goes
/// wherever the copy goes and every update of that kind keeps it. The kind installed on this Mac is recorded too, in
/// the support folder (`InstallRecord`): `make install` writes it, and so does a copy that opens where it is kept.
/// One kind is installed at a time. `make install` won't replace a release unless asked (`SWITCH=1`), and a release
/// opened over a build from source asks first (`ChannelSwitch`).
enum InstallChannel: String, Equatable, Sendable {
    case source, release

    /// The Info.plist key that holds it.
    static let key = "TidemarkChannel"

    /// The kind of a copy from its Info.plist: `key`, or for a build from before it, whether it names a clone
    /// (`sourceKey`).
    init(info: [String: Any], sourceKey: String) {
        self = (info[Self.key] as? String).flatMap(Self.init(rawValue:)) ?? (info[sourceKey] != nil ? .source : .release)
    }

    /// How Settings says it, beside where updates come from: "Installed from a source build in ~/src/tidemark".
    static func summary(_ channel: InstallChannel, clone: String?, home: String = NSHomeDirectory()) -> String {
        switch channel {
        case .source:
            guard let clone else { return "Installed from a source build" }
            return "Installed from a source build in \(clone.hasPrefix(home + "/") ? "~" + clone.dropFirst(home.count) : clone)"
        case .release:
            return "Installed from a release on GitHub"
        }
    }
}

/// The kind installed on this Mac, in `~/Library/Application Support/Tidemark/install-channel`: "source <clone>" or
/// "release", a line. scripts/lib.sh writes the same (`record_channel`).
struct InstallRecord: Equatable, Sendable {
    let channel: InstallChannel
    let clone: String?

    init(_ channel: InstallChannel, clone: String? = nil) {
        self.channel = channel
        self.clone = channel == .source ? clone.flatMap { $0.isEmpty ? nil : $0 } : nil
    }

    static let name = "install-channel"

    init?(text: String) {
        let line = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let word = line.prefix { $0 != " " }
        guard let channel = InstallChannel(rawValue: String(word)) else { return nil }
        self.init(channel, clone: String(line.dropFirst(word.count + 1)))
    }

    var text: String { clone.map { "\(channel.rawValue) \($0)\n" } ?? "\(channel.rawValue)\n" }

    static func read(in folder: URL) -> InstallRecord? {
        (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)).flatMap(Self.init(text:))
    }

    /// Writes it, unless it is there already.
    func write(in folder: URL) {
        guard Self.read(in: folder) != self else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? text.write(to: folder.appending(path: Self.name), atomically: true, encoding: .utf8)
    }
}

/// A release opened where a build from source is installed asks, once, whether to switch: Switch to Release replaces
/// the build from source with it, Keep Source Build quits it, and moves it to the Trash unless it runs from the disk
/// image. A build from source never asks: `make install` refuses to replace a release unless `SWITCH=1`.
enum ChannelSwitch {
    enum Decision: Equatable, Sendable {
        /// Nothing to ask: this copy is no release, or no build from source is installed.
        case proceed
        /// A build from source is installed: `kept` is its copy (nil when it was replaced in Finder, so only `make
        /// install` in its `clone` brings it back).
        case ask(kept: InstalledCopy?, clone: String?)
    }

    /// For a copy of kind `running`, opened `installed` (in an Applications folder) or not (from the disk image), with
    /// `record` the kind recorded and `others` the other installed copies, newest first. A build from source counts
    /// as installed when a copy of one is there, or when the record says so and this copy took its place.
    static func decide(running: InstallChannel, installed: Bool, record: InstallRecord?,
                       others: [InstalledCopy]) -> Decision {
        guard running == .release, record?.channel != .release else { return .proceed }
        let kept = others.first { $0.channel == .source }
        guard kept != nil || (installed && record?.channel == .source) else { return .proceed }
        return .ask(kept: kept, clone: record?.clone)
    }

    /// What Keep Source Build does with this copy: opens the build from source (`open`, when there is one) and moves
    /// this copy to the Trash (`trash`), unless it runs from the disk image or a translocated path (`temporary`),
    /// which it leaves where it was.
    static func keep(this: URL, temporary: Bool, kept: InstalledCopy?) -> (open: URL?, trash: URL?) {
        (kept?.url, temporary ? nil : this)
    }

    /// The question.
    static func message(kept: InstalledCopy?, clone: String?, home: String = NSHomeDirectory()) -> String {
        var text = "Tidemark on this Mac is a build from source, which updates from its clone. Switch to Release "
            + "replaces it with this release, which updates from signed releases on GitHub. Your accounts, settings "
            + "and history stay, and so does Open at Login."
        if kept == nil {
            let place = clone.map { $0.hasPrefix(home + "/") ? "~" + $0.dropFirst(home.count) : $0 } ?? "its clone"
            text += "\n\nThe build from source was replaced in Finder: to keep it, run make install in \(place) again."
        }
        return text
    }
}
