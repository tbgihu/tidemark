import Foundation

/// An installed copy of the app: where it is, its version and build (the number of commits it was built from), and
/// whether it was built from a clone rather than taken from the disk image (`InstallChannel`).
struct InstalledCopy: Equatable, Sendable {
    let url: URL
    let version: String
    let build: Int
    let fromSource: Bool

    /// The copy at `url`, when it is a bundle with the identifier `identifier`. `sourceKey` is the Info.plist key that
    /// names the clone a copy was built from.
    init?(at url: URL, identifier: String, sourceKey: String) {
        guard let data = try? Data(contentsOf: url.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier else { return nil }
        self.init(url: url, version: info["CFBundleShortVersionString"] as? String ?? "",
                  build: Int(info["CFBundleVersion"] as? String ?? "") ?? 0,
                  fromSource: InstallChannel(info: info, sourceKey: sourceKey) == .source)
    }

    init(url: URL, version: String, build: Int, fromSource: Bool) {
        self.url = url
        self.version = version
        self.build = build
        self.fromSource = fromSource
    }

    var channel: InstallChannel { fromSource ? .source : .release }

    /// Whether this copy is older than `other`: an older version, or the same version built from fewer commits. A
    /// version that isn't major.minor.patch is never newer than another.
    func older(than other: InstalledCopy) -> Bool {
        guard let mine = Self.parts(version), let theirs = Self.parts(other.version) else { return false }
        return mine != theirs ? mine.lexicographicallyPrecedes(theirs) : build < other.build
    }

    /// "1.2.0 build 10".
    var described: String { "\(version) build \(build)" }

    private static func parts(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        return parts.compactMap(\.self)
    }
}

/// Only one copy of the app is used at a time, and it lives at /Applications/<name>.app however it was installed: a
/// clone's `make install` puts it there as the disk image's copy is dragged there. Copies are looked for there and in
/// ~/Applications, where builds went before and where they still go when this user can't write to /Applications. The
/// scripts find the same copies (`others` in scripts/lib.sh).
enum Copies {
    /// The folders a copy is installed to: /Applications first.
    static func folders(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                        system: URL = URL(filePath: "/Applications", directoryHint: .isDirectory)) -> [URL] {
        [system, home.appending(path: "Applications", directoryHint: .isDirectory)]
    }

    /// Whether `url` is installed: directly in one of `folders`.
    static func installed(_ url: URL, in folders: [URL]) -> Bool {
        folders.contains { same($0, url.deletingLastPathComponent()) }
    }

    /// Where `name`.app belongs: in the first of `folders` (/Applications) when this user can write to it, otherwise
    /// in the second (~/Applications).
    static func canonical(named name: String, in folders: [URL], systemWritable: Bool) -> URL {
        (systemWritable ? folders[0] : folders[1]).appending(path: "\(name).app", directoryHint: .isDirectory)
    }

    /// Whether `url` is a copy that runs from where it can't stay: a disk image, or any read-only volume, or a copy
    /// macOS translocated (ran from a random read-only path because it was opened where it was downloaded).
    static func temporary(_ url: URL, readOnlyVolume: Bool) -> Bool {
        readOnlyVolume || url.path.contains("/AppTranslocation/")
    }

    /// Every copy in `folders` but `this`: `<name>*.app` with the identifier `identifier`, so "Tidemark 2.app", as
    /// Finder names a second one, too. Newest first.
    static func others(than this: URL, named name: String, identifier: String, sourceKey: String,
                       in folders: [URL]) -> [InstalledCopy] {
        let me = path(this)
        var seen = Set<String>()
        var copies: [InstalledCopy] = []
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for entry in names.sorted() where entry.hasPrefix(name) && entry.hasSuffix(".app") {
                let url = folder.appending(path: entry, directoryHint: .isDirectory)
                let path = path(url)
                guard path != me, seen.insert(path).inserted,
                      let copy = InstalledCopy(at: url, identifier: identifier, sourceKey: sourceKey) else { continue }
                copies.append(copy)
            }
        }
        return copies.sorted { $1.older(than: $0) }
    }

    static func same(_ a: URL, _ b: URL) -> Bool { path(a) == path(b) }

    private static func path(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path.trimmingCharacters(in: ["/"])
    }
}

/// What a copy does about where it is and the other copies, when it opens.
enum Placement: Equatable, Sendable {
    /// Nothing to do.
    case stay
    /// It runs from a disk image or was translocated: offer to copy it to `to` (and open that copy).
    case offerMove(to: URL)
    /// Another copy wins (newer, or as new and in its place): this one hands its login item over to it, opens it
    /// and quits. The winner then moves this one to the Trash.
    case handOver(to: InstalledCopy)
    /// This copy wins: `retire` go to the Trash (each giving up its login item first), and this one then moves to
    /// `moveTo` when it isn't there yet, as a copy left in ~/Applications does.
    case keep(retire: [InstalledCopy], moveTo: URL?)

    /// The plan for `this` copy (nil when it isn't a bundle of the app), given the other installed copies (`others`,
    /// newest first) and where copies belong (`canonical`, from `Copies.canonical`). The newest copy wins; between
    /// copies as new, the one at `canonical`, then the one in `folders[0]` (/Applications), then this one. A copy
    /// never moves from /Applications to ~/Applications. Once a kind is recorded as installed (`recorded`), a copy of
    /// that kind wins over one of the other kind whatever their versions: a switch, once chosen, is never undone by a
    /// newer copy of the kind switched from.
    static func decide(this url: URL, copy this: InstalledCopy?, others: [InstalledCopy], folders: [URL],
                       canonical: URL, temporary: Bool, recorded: InstallChannel? = nil) -> Placement {
        guard let this else { return .stay }
        guard Copies.installed(url, in: folders) else {
            return temporary ? .offerMove(to: canonical) : .stay
        }
        func rank(_ copy: InstalledCopy) -> Int {
            Copies.same(copy.url, canonical) ? 2 : Copies.installed(copy.url, in: [folders[0]]) ? 1 : 0
        }
        func wins(_ other: InstalledCopy) -> Bool {
            if let recorded, other.channel != this.channel { return other.channel == recorded }
            return this.older(than: other) || (!other.older(than: this) && rank(other) > rank(this))
        }
        for other in others where wins(other) {
            return .handOver(to: other)
        }
        let inSystem = Copies.installed(url, in: [folders[0]])
        let moves = !Copies.same(url, canonical) && (Copies.installed(canonical, in: [folders[0]]) || !inSystem)
        guard !others.isEmpty || moves else { return .stay }
        return .keep(retire: others, moveTo: moves ? canonical : nil)
    }
}

/// The one sentence a copy that won says, once it has moved itself or the other copies.
enum PlacementNotice {
    static func text(name: String, moved: URL?, retired: [InstalledCopy], failed: [URL]) -> String? {
        let place = moved.map { "now lives in \(abbreviate($0.deletingLastPathComponent()))" }
        let others = retired.isEmpty ? nil : retired.count == 1
            ? "moved its other copy (\(abbreviate(retired[0].url)), \(retired[0].described)) to the Trash"
            : "moved its \(retired.count) other copies to the Trash"
        let parts = [place, others].compactMap(\.self)
        var sentence = parts.isEmpty ? nil : "\(name) \(parts.joined(separator: " and ")); your settings and data stay where they were"
        if !failed.isEmpty {
            let hand = "drag \(failed.map { abbreviate($0) }.joined(separator: " and ")) to the Trash in Finder, as only an administrator can remove it"
            sentence = sentence.map { "\($0), but \(hand)" } ?? "\(name) is installed twice: \(hand)"
        }
        return sentence.map { $0 + "." }
    }

    static func abbreviate(_ url: URL, home: String = NSHomeDirectory()) -> String {
        let path = url.standardizedFileURL.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
