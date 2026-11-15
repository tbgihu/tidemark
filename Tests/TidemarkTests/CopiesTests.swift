import Foundation
import Testing
@testable import TidemarkCore

/// One copy of Tidemark at a time, at /Applications/Tidemark.app however it was installed: the copies a launch finds
/// and what it does (`Copies`, `Placement`), and what `make install` does with another copy and with one left in
/// ~/Applications (`check_others`, `place` and `retire_others` in scripts/lib.sh). Every copy is a stand-in in a folder of the test's own; nothing installed is read or changed.
struct CopiesTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let name = "Tidemark"
    private static let identifier = "io.github.tbgihu.tidemark"
    private static let sourceKey = "TidemarkSource"

    private static func copy(_ version: String, _ build: Int, source: Bool = false) -> InstalledCopy {
        InstalledCopy(url: URL(filePath: "/Applications/\(name).app"), version: version, build: build, fromSource: source)
    }

    /// Writes a stand-in bundle's Info.plist.
    private static func bundle(_ url: URL, identifier: String = identifier, version: String, build: Int,
                               source: Bool = false) throws {
        try FileManager.default.createDirectory(at: url.appending(path: "Contents"), withIntermediateDirectories: true)
        var info: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version,
                                   "CFBundleVersion": String(build)]
        if source { info[sourceKey] = "/clone" }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: url.appending(path: "Contents/Info.plist"))
    }

    @Test(arguments: [
        ("0.1.0", 5, "0.2.0", 1, true), ("0.2.0", 1, "0.1.0", 5, false), ("0.9.0", 1, "0.10.0", 1, true),
        ("0.1.0", 4, "0.1.0", 5, true), ("0.1.0", 5, "0.1.0", 5, false), ("0.1.0", 6, "0.1.0", 5, false),
        ("0.1", 1, "0.2.0", 1, false), ("0.1.0", 1, "x", 9, false),
    ])
    func older(_ a: String, _ ab: Int, _ b: String, _ bb: Int, _ expected: Bool) {
        #expect(Self.copy(a, ab).older(than: Self.copy(b, bb)) == expected)
    }

    /// The other copies in both folders, newest first: under any name Finder gives a copy, never this one, never another
    /// app, and a folder reached twice counts once.
    @Test func othersAreFoundInBothFolders() throws {
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let system = scratch.appending(path: "Applications"), home = scratch.appending(path: "home/Applications")
        try Self.bundle(home.appending(path: "\(Self.name).app"), version: "0.1.0", build: 3, source: true)
        try Self.bundle(system.appending(path: "\(Self.name).app"), version: "0.2.0", build: 9)
        try Self.bundle(system.appending(path: "\(Self.name) 2.app"), version: "0.1.0", build: 7)
        try Self.bundle(system.appending(path: "\(Self.name) Helper.app"), identifier: "com.example.other", version: "1.0.0", build: 1)
        try Self.bundle(system.appending(path: "Other.app"), version: "9.0.0", build: 1)

        let others = Copies.others(than: home.appending(path: "\(Self.name).app"), named: Self.name,
                                   identifier: Self.identifier, sourceKey: Self.sourceKey, in: [system, home, system])
        #expect(others.map(\.url.lastPathComponent) == ["\(Self.name).app", "\(Self.name) 2.app"])
        #expect(others.map(\.described) == ["0.2.0 build 9", "0.1.0 build 7"])
        #expect(others.allSatisfy { !$0.fromSource })
        #expect(InstalledCopy(at: home.appending(path: "\(Self.name).app"), identifier: Self.identifier,
                              sourceKey: Self.sourceKey)?.fromSource == true)

        #expect(Copies.installed(home.appending(path: "\(Self.name).app"), in: [system, home]))
        #expect(!Copies.installed(scratch.appending(path: "build/\(Self.name).app"), in: [system, home]))
    }

    private static let system = URL(filePath: "/Applications", directoryHint: .isDirectory)
    private static let home = URL(filePath: "/Users/someone/Applications", directoryHint: .isDirectory)
    private static let folders = [system, home]

    private static func at(_ folder: URL, _ version: String, _ build: Int, file: String = "Tidemark.app") -> InstalledCopy {
        InstalledCopy(url: folder.appending(path: file, directoryHint: .isDirectory), version: version, build: build,
                      fromSource: false)
    }

    private static func plan(_ this: InstalledCopy?, url: URL? = nil, others: [InstalledCopy] = [], writable: Bool = true,
                             temporary: Bool = false) -> Placement {
        Placement.decide(this: url ?? this?.url ?? system, copy: this, others: others, folders: folders,
                         canonical: Copies.canonical(named: name, in: folders, systemWritable: writable),
                         temporary: temporary)
    }

    /// Every copy belongs at /Applications/Tidemark.app, or in ~/Applications where /Applications isn't writable.
    @Test func whereACopyBelongs() {
        #expect(Copies.canonical(named: Self.name, in: Self.folders, systemWritable: true).path == "/Applications/Tidemark.app")
        #expect(Copies.canonical(named: Self.name, in: Self.folders, systemWritable: false).path
                == "/Users/someone/Applications/Tidemark.app")
        #expect(Copies.folders(home: URL(filePath: "/Users/someone")).map(\.path) == ["/Applications", "/Users/someone/Applications"])
        #expect(Copies.temporary(URL(filePath: "/private/var/folders/x/AppTranslocation/1234/d/Tidemark.app"), readOnlyVolume: false))
        #expect(Copies.temporary(URL(filePath: "/Volumes/Tidemark/Tidemark.app"), readOnlyVolume: true))
        #expect(!Copies.temporary(URL(filePath: "/Users/someone/Downloads/Tidemark.app"), readOnlyVolume: false))
    }

    /// The newest copy wins, the one at /Applications/Tidemark.app between copies as new; a copy left in
    /// ~/Applications moves to /Applications; one from a disk image offers to move; none leaves /Applications.
    @Test func whatALaunchDoes() {
        let canonical = Self.system.appending(path: "Tidemark.app", directoryHint: .isDirectory)
        let user = Self.at(Self.home, "0.2.0", 10), system = Self.at(Self.system, "0.2.0", 10)
        let olderUser = Self.at(Self.home, "0.1.0", 4), newerUser = Self.at(Self.home, "0.3.0", 1)

        #expect(Self.plan(nil) == .stay)
        let image = InstalledCopy(url: URL(filePath: "/Volumes/Tidemark/Tidemark.app"), version: "0.2.0", build: 10, fromSource: false)
        #expect(Self.plan(image, temporary: true) == .offerMove(to: canonical))
        #expect(Self.plan(image, writable: false, temporary: true)
                == .offerMove(to: Self.home.appending(path: "Tidemark.app", directoryHint: .isDirectory)))
        let build = InstalledCopy(url: URL(filePath: "/src/tidemark/build/Tidemark.app"), version: "0.2.0", build: 10, fromSource: true)
        #expect(Self.plan(build) == .stay)

        // Moving from ~/Applications, where builds once went.
        #expect(Self.plan(user) == .keep(retire: [], moveTo: canonical))
        #expect(Self.plan(user, writable: false) == .stay)
        #expect(Self.plan(Self.at(Self.home, "0.2.0", 10, file: "Tidemark 2.app"), writable: false)
                == .keep(retire: [], moveTo: Self.home.appending(path: "Tidemark.app", directoryHint: .isDirectory)))
        #expect(Self.plan(Self.at(Self.system, "0.2.0", 10, file: "Tidemark 2.app")) == .keep(retire: [], moveTo: canonical))

        // In place already.
        #expect(Self.plan(system) == .stay)
        #expect(Self.plan(system, writable: false) == .stay)

        // Another copy: the newest wins, then the one in its place.
        #expect(Self.plan(system, others: [olderUser]) == .keep(retire: [olderUser], moveTo: nil))
        #expect(Self.plan(system, others: [user]) == .keep(retire: [user], moveTo: nil))
        #expect(Self.plan(user, others: [system]) == .handOver(to: system))
        #expect(Self.plan(system, others: [newerUser]) == .handOver(to: newerUser))
        #expect(Self.plan(newerUser, others: [system]) == .keep(retire: [system], moveTo: canonical))
        #expect(Self.plan(Self.at(Self.home, "0.1.0", 4), others: [system]) == .handOver(to: system))
    }

    /// What the copy that won says, in one sentence.
    @Test func whatTheWinnerSays() {
        let old = InstalledCopy(url: URL(filePath: "/Users/someone/Applications/Tidemark.app"), version: "0.1.0", build: 4,
                                fromSource: true)
        let to = URL(filePath: "/Applications/Tidemark.app")
        func text(_ moved: URL?, _ retired: [InstalledCopy], _ failed: [URL] = []) -> String? {
            PlacementNotice.text(name: Self.name, moved: moved, retired: retired, failed: failed)
        }
        #expect(text(nil, []) == nil)
        #expect(text(to, []) == "Tidemark now lives in /Applications; your settings and data stay where they were.")
        #expect(text(nil, [old]) == "Tidemark moved its other copy (/Users/someone/Applications/Tidemark.app, 0.1.0 build 4) to the Trash; your settings and data stay where they were.")
        #expect(text(to, [old, old]) == "Tidemark now lives in /Applications and moved its 2 other copies to the Trash; your settings and data stay where they were.")
        #expect(text(nil, [], [to]) == "Tidemark is installed twice: drag /Applications/Tidemark.app to the Trash in Finder, as only an administrator can remove it.")
        #expect(PlacementNotice.abbreviate(URL(filePath: "/Users/someone/Applications"), home: "/Users/someone") == "~/Applications")
        for sentence in [text(to, [old]), text(nil, [old], [to])].compactMap(\.self) {
            #expect(sentence.hasSuffix(".") && !sentence.dropLast().contains(". "))       // one sentence
            #expect(!sentence.contains("\u{2014}") && !sentence.contains("\u{2013}"))
        }
    }

    /// `bundle <folder> <name> <version> <build> [on]` makes a stand-in copy whose executable logs what it is run with
    /// and answers `--retire` with `on` when its login item was on. The Trash is a folder, and nothing reaches
    /// LaunchServices.
    private static let fixture = #"""
        set -euo pipefail
        t=$1 root=$2 name=$3
        export HOME=$t/home PATH=/usr/bin:/bin:/usr/sbin:/sbin
        eval "export ${name:u}_APPLICATIONS=\$t/Applications"
        mkdir -p $HOME/Applications $t/Applications $t/Trash
        source $root/scripts/lib.sh
        trash_or_rm() { mv $1 $t/Trash/ }
        launch_services() { : }
        bundle() {
          local a=$1/$2.app
          mkdir -p $a/Contents/MacOS
          cp $root/Support/Info.plist $a/Contents/Info.plist
          plutil -replace CFBundleShortVersionString -string $3 $a/Contents/Info.plist
          plutil -replace CFBundleVersion -string $4 $a/Contents/Info.plist
          [[ ${6-} == source ]] && plutil -insert TidemarkSource -string /clone $a/Contents/Info.plist
          print -r -- "#!/bin/zsh
        print -r -- \"$2 \$*\" >> $t/calls
        [[ \$1 == --retire ]] && print ${5:-off}
        exit 0" > $a/Contents/MacOS/$name
          chmod +x $a/Contents/MacOS/$name
        }
        bundle $t/build $name 0.2.0 10 off source
        built=$t/build/$name.app
        data=$HOME/Library/"Application Support"/$name
        mkdir -p $data
        print settings > $data/settings
        print key > $data/allowed_signers
        """#

    private func run(_ steps: String) throws -> String {
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer {
            chmod(scratch.appending(path: "Applications").path, 0o755)
            chmod(scratch.appending(path: "home/Applications").path, 0o755)
            try? FileManager.default.removeItem(at: scratch)
        }
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-fc", Self.fixture + "\n" + steps, "fixture", scratch.path, Self.root.path, Self.name]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return printed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What `check_others` says of the installed copies: 0 to go ahead, 1 refused (nothing changed). The copy at
    /// /Applications/Tidemark.app counts, of either kind: a build never replaces a newer one by accident.
    @Test(arguments: [
        ("no other copy", "", "0"),
        ("an older copy from the disk image in its place", "bundle $t/Applications $name 0.1.0 4", "0"),
        ("an older copy left in ~/Applications", "bundle $HOME/Applications $name 0.1.0 4", "0"),
        ("the same build", "bundle $t/Applications $name 0.2.0 10", "0"),
        ("a newer copy from the disk image in its place", "bundle $t/Applications $name 0.3.0 2", "1"),
        ("a newer build from source in its place", "bundle $t/Applications $name 0.3.0 2 off source", "1"),
        ("the same version, built from more commits", "bundle $t/Applications $name 0.2.0 11", "1"),
        ("a newer one left in ~/Applications", "bundle $HOME/Applications $name 0.3.0 2", "1"),
        ("a newer one, with DOWNGRADE=1", "bundle $t/Applications $name 0.3.0 2; export DOWNGRADE=1", "0"),
        ("a second copy Finder named", "bundle $t/Applications \"$name 2\" 0.3.0 2", "1"),
        ("one in a folder this user can't change", "bundle $HOME/Applications $name 0.1.0 4; chmod 555 $HOME/Applications", "1"),
    ])
    func check(_ situation: String, _ steps: String, _ expected: String) throws {
        let printed = try run(steps + "\n(check_others $built) && print 0 || print $?")
        #expect(printed == expected, "\(situation)")
    }

    /// A newer copy is named with its version and kind, and how to go ahead anyway.
    @Test func aRefusalSaysWhatIsThere() throws {
        let printed = try run("bundle $t/Applications $name 0.3.0 2\n(check_others $built) 2>&1 || true")
        #expect(printed.contains("is \(Self.name) 0.3.0 build 2, from the disk image, newer than this build"))
        #expect(printed.contains("make install DOWNGRADE=1"))
    }

    /// How a copy was installed, as the scripts say it.
    @Test func whatACopyIs() throws {
        let printed = try run("""
            bundle $t/Applications $name 0.1.0 4
            describe $built
            describe $t/Applications/$name.app
            [[ $app == $t/Applications/$name.app ]] && print canonical
            """)
        #expect(printed == "\(Self.name) 0.2.0 build 10, built from source\n\(Self.name) 0.1.0 build 4, from the disk image\ncanonical")
    }

    /// Where /Applications isn't writable by this user, a build goes to ~/Applications, and the install says how to
    /// have it in /Applications.
    @Test func aUserWhoCantWriteToApplications() throws {
        let printed = try run("""
            chmod 555 $t/Applications
            zsh -fc "source $root/scripts/lib.sh; print -r -- \\$app; say_fallback"
            """)
        let lines = printed.split(separator: "\n").map(String.init)
        #expect(lines.first?.hasSuffix("/home/Applications/\(Self.name).app") == true)
        #expect(printed.contains("make this account an administrator"))
        #expect(printed.contains("then run `make install` again: it moves there"))
    }

    /// An install moves Tidemark from ~/Applications, where builds once went, to /Applications: the new copy is put in
    /// place, the old one gives up its login item and goes to the Trash, and the new one takes the login item over.
    /// Settings, data and the pinned signing key stay.
    @Test(arguments: [("off", ""), ("on", "on")])
    func migrateFromHomeApplications(_ login: String, _ expected: String) throws {
        let printed = try run("""
            bundle $HOME/Applications $name 0.1.0 4 \(login) source
            (check_others $built) && print checked
            place $built >/dev/null
            print "[$(retire_others 2>/dev/null)]"
            ls $t/Applications
            ls $HOME/Applications | wc -l | tr -d ' '
            ls $t/Trash
            plutil -extract CFBundleVersion raw $app/Contents/Info.plist
            cat $data/settings $data/allowed_signers
            cat $t/calls
            """)
        #expect(printed == """
            checked
            [\(expected)]
            \(Self.name).app
            0
            \(Self.name).app
            10
            settings
            key
            \(Self.name) --retire
            """)
    }

    /// A build from source replaces a copy from the disk image in place, and the reverse, as long as it is no older.
    @Test func eitherKindReplacesTheOther() throws {
        let printed = try run("""
            bundle $t/Applications $name 0.1.0 4
            (check_others $built) && place $built >/dev/null
            describe $app
            bundle $t/image $name 0.3.0 12
            (check_others $t/image/$name.app) && place $t/image/$name.app >/dev/null
            describe $app
            (check_others $built) 2>/dev/null || print refused
            ls $t/Applications
            """)
        #expect(printed == """
            \(Self.name) 0.2.0 build 10, built from source
            \(Self.name) 0.3.0 build 12, from the disk image
            refused
            \(Self.name).app
            """)
    }

    /// Every other copy is asked to give up its login item, then goes to the Trash; the new copy opens at login when
    /// one of them did. The installed copy, replaced in place, is left to `place`.
    @Test(arguments: [("off", ""), ("on", "on")])
    func retire(_ login: String, _ expected: String) throws {
        let printed = try run("""
            bundle $t/Applications $name 0.1.0 9
            bundle $HOME/Applications $name 0.1.0 4 \(login)
            bundle $t/Applications "$name 2" 0.1.0 3
            print "[$(retire_others)]"
            ls $t/Trash
            ls $t/Applications
            LC_ALL=C sort $t/calls
            """)
        #expect(printed == """
            [\(expected)]
            \(Self.name) 2.app
            \(Self.name).app
            \(Self.name).app
            \(Self.name) --retire
            \(Self.name) 2 --retire
            """)
    }

    /// A copy that never answers is stopped after 5 s and removed all the same.
    @Test func aCopyThatHangsIsRemovedAnyway() throws {
        let printed = try run("""
            bundle $HOME/Applications $name 0.1.0 4
            print -r -- '#!/bin/zsh
            exec sleep 60' > $HOME/Applications/$name.app/Contents/MacOS/$name
            print "[$(retire_others)]"
            ls $t/Trash
            """)
        #expect(printed == "[]\n\(Self.name).app")
    }

    // MARK: One kind at a time

    private static func kind(_ folder: URL, _ version: String, _ build: Int, source: Bool,
                             file: String = "Tidemark.app") -> InstalledCopy {
        InstalledCopy(url: folder.appending(path: file, directoryHint: .isDirectory), version: version, build: build,
                      fromSource: source)
    }

    /// A copy's kind comes from TidemarkChannel, or for a build from before it, from whether it names a clone.
    @Test func whatKindACopyIs() {
        #expect(InstallChannel(info: ["TidemarkChannel": "release", Self.sourceKey: "/clone"], sourceKey: Self.sourceKey) == .release)
        #expect(InstallChannel(info: ["TidemarkChannel": "source"], sourceKey: Self.sourceKey) == .source)
        #expect(InstallChannel(info: [Self.sourceKey: "/clone"], sourceKey: Self.sourceKey) == .source)
        #expect(InstallChannel(info: ["TidemarkChannel": "other"], sourceKey: Self.sourceKey) == .release)
        #expect(InstallChannel(info: [:], sourceKey: Self.sourceKey) == .release)
        #expect(Self.copy("0.1.0", 1, source: true).channel == .source)
        #expect(Self.copy("0.1.0", 1).channel == .release)
    }

    /// The record of the kind installed, as the app and scripts/lib.sh write it, and as Settings says it.
    @Test func theRecordOfTheKindInstalled() throws {
        #expect(InstallRecord(text: "source /Users/someone/src/my tidemark\n") == InstallRecord(.source, clone: "/Users/someone/src/my tidemark"))
        #expect(InstallRecord(text: "source\n") == InstallRecord(.source))
        #expect(InstallRecord(text: "release\n") == InstallRecord(.release))
        #expect(InstallRecord(.release, clone: "/clone").clone == nil)
        #expect(InstallRecord(text: "") == nil && InstallRecord(text: "beta\n") == nil)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(InstallRecord.read(in: folder) == nil)
        InstallRecord(.source, clone: "/src/tidemark").write(in: folder)
        #expect(try String(contentsOf: folder.appending(path: "install-channel"), encoding: .utf8) == "source /src/tidemark\n")
        InstallRecord(.release).write(in: folder)
        #expect(InstallRecord.read(in: folder) == InstallRecord(.release))

        #expect(InstallChannel.summary(.source, clone: "/Users/someone/src/tidemark", home: "/Users/someone")
                == "Installed from a source build in ~/src/tidemark")
        #expect(InstallChannel.summary(.source, clone: "/opt/tidemark", home: "/Users/someone") == "Installed from a source build in /opt/tidemark")
        #expect(InstallChannel.summary(.source, clone: nil) == "Installed from a source build")
        #expect(InstallChannel.summary(.release, clone: nil) == "Installed from a release on GitHub")
    }

    /// A release asks before it replaces a build from source: one installed beside it, or one recorded that it took
    /// the place of in Finder. Nothing else asks.
    @Test func whenAReleaseAsks() {
        let source = Self.kind(Self.system, "0.2.0", 12, source: true)
        let release = Self.kind(Self.home, "0.1.0", 4, source: false)
        let clone = InstallRecord(.source, clone: "/src/tidemark")
        func decide(_ running: InstallChannel, installed: Bool = false, _ record: InstallRecord?,
                    _ others: [InstalledCopy]) -> ChannelSwitch.Decision {
            ChannelSwitch.decide(running: running, installed: installed, record: record, others: others)
        }
        // From the disk image, over a build from source, recorded or from before the record.
        #expect(decide(.release, clone, [source]) == .ask(kept: source, clone: "/src/tidemark"))
        #expect(decide(.release, nil, [source]) == .ask(kept: source, clone: nil))
        #expect(decide(.release, installed: true, clone, [release, source]) == .ask(kept: source, clone: "/src/tidemark"))
        // Dragged over it in Finder: only make install brings the build from source back.
        #expect(decide(.release, installed: true, clone, []) == .ask(kept: nil, clone: "/src/tidemark"))
        // Nothing to ask.
        #expect(decide(.release, nil, []) == .proceed)
        #expect(decide(.release, clone, []) == .proceed)                     // from the disk image, nothing installed
        #expect(decide(.release, nil, [release]) == .proceed)
        #expect(decide(.release, InstallRecord(.release), [source]) == .proceed) // switched already
        #expect(decide(.source, installed: true, InstallRecord(.release), [release]) == .proceed)
        #expect(decide(.source, clone, [source]) == .proceed)
    }

    /// Keep Source Build opens the build from source and moves this copy to the Trash, but leaves it on the disk image.
    @Test func whatKeepDoes() {
        let source = Self.kind(Self.system, "0.2.0", 12, source: true)
        let image = URL(filePath: "/Volumes/Tidemark/Tidemark.app"), dragged = URL(filePath: "/Applications/Tidemark 2.app")
        #expect(ChannelSwitch.keep(this: image, temporary: true, kept: source) == (source.url, nil))
        #expect(ChannelSwitch.keep(this: dragged, temporary: false, kept: source) == (source.url, dragged))
        #expect(ChannelSwitch.keep(this: Self.system.appending(path: "Tidemark.app"), temporary: false, kept: nil)
                == (nil, Self.system.appending(path: "Tidemark.app")))
        let text = ChannelSwitch.message(kept: nil, clone: "/Users/someone/src/tidemark", home: "/Users/someone")
        #expect(text.contains("run make install in ~/src/tidemark again"))
        #expect(!ChannelSwitch.message(kept: source, clone: nil).contains("make install"))
        for text in [text, ChannelSwitch.message(kept: source, clone: nil)] {
            #expect(!text.contains("\u{2014}") && !text.contains("\u{2013}") && !text.contains("\u{00B7}"))
        }
    }

    /// Once a kind is recorded, its copy wins over one of the other kind whatever their versions; without a record, or
    /// between copies of one kind, the newest wins as before.
    @Test func theKindRecordedWins() {
        let canonical = Self.system.appending(path: "Tidemark.app", directoryHint: .isDirectory)
        let source = Self.kind(Self.system, "0.3.0", 20, source: true)
        let release = Self.kind(Self.home, "0.1.0", 4, source: false)
        let image = InstalledCopy(url: URL(filePath: "/Volumes/Tidemark/Tidemark.app"), version: "0.1.0", build: 4, fromSource: false)
        func plan(_ this: InstalledCopy, _ others: [InstalledCopy], _ recorded: InstallChannel?, temporary: Bool = false) -> Placement {
            Placement.decide(this: this.url, copy: this, others: others, folders: Self.folders, canonical: canonical,
                             temporary: temporary, recorded: recorded)
        }
        // Switched to the release: the newer build from source goes, and the release moves into its place.
        #expect(plan(release, [source], .release) == .keep(retire: [source], moveTo: canonical))
        #expect(plan(source, [release], .release) == .handOver(to: release))
        // Recorded as built from source: a release found beside it goes, though it asked first when it opened.
        #expect(plan(source, [release], .source) == .keep(retire: [release], moveTo: nil))
        #expect(plan(release, [source], .source) == .handOver(to: source))
        // No record: the newest.
        #expect(plan(release, [source], nil) == .handOver(to: source))
        // One kind: the newest.
        let older = Self.kind(Self.home, "0.2.0", 1, source: true)
        #expect(plan(source, [older], .release) == .keep(retire: [older], moveTo: nil))
        // From the disk image it still offers to move, whatever is recorded.
        #expect(plan(image, [], .release, temporary: true) == .offerMove(to: canonical))
    }

    /// Runs scripts/install.sh --check in the fixture: what it prints, and its status.
    private func checkInstall(_ steps: String) throws -> String {
        try run(steps + "\n$root/scripts/install.sh --check 2>&1 && print ok || print \"refused $?\"")
    }

    /// `make install` stops where a release is installed, saying how to switch, and goes ahead over a build from
    /// source, over nothing, or with SWITCH=1. Nothing is changed by the check.
    @Test(arguments: [
        ("nothing installed", "", "ok"),
        ("a build from source", "bundle $t/Applications $name 0.1.0 4 off source", "ok"),
        ("a build from source, recorded", "bundle $t/Applications $name 0.1.0 4 off source; plutil -insert TidemarkChannel -string source $t/Applications/$name.app/Contents/Info.plist", "ok"),
        ("a release", "bundle $t/Applications $name 0.1.0 4", "refused 1"),
        ("a release, recorded", "bundle $t/Applications $name 0.1.0 4; plutil -insert TidemarkChannel -string release $t/Applications/$name.app/Contents/Info.plist", "refused 1"),
        ("a release left in ~/Applications", "bundle $HOME/Applications $name 0.1.0 4", "refused 1"),
        ("a release, with SWITCH=1", "bundle $t/Applications $name 0.1.0 4; export SWITCH=1", "ok"),
        ("a release, with SWITCH=0", "bundle $t/Applications $name 0.1.0 4; export SWITCH=0", "refused 1"),
    ])
    func installSwitchGuard(_ situation: String, _ steps: String, _ expected: String) throws {
        let printed = try checkInstall(steps + "\nls $t/Applications > $t/before")
        #expect(printed.split(separator: "\n").last.map(String.init) == expected, "\(situation)")
    }

    /// The refusal says exactly how to switch.
    @Test func theRefusalSaysHowToSwitch() throws {
        let printed = try checkInstall("bundle $t/Applications $name 0.1.0 4")
        #expect(printed.contains("Tidemark is installed from a release (the disk image) at "))
        #expect(printed.contains("make install SWITCH=1"))
        #expect(!printed.contains("\u{2014}") && !printed.contains("\u{2013}"))
    }

    /// With SWITCH=1 a newer release is replaced all the same (the build from source updates from its clone from then
    /// on), and the kind installed is recorded by every install and update, with the clone.
    @Test func switchingRecordsTheKind() throws {
        let printed = try run("""
            bundle $t/Applications $name 0.3.0 20
            (check_others $built) 2>/dev/null || print refused
            export SWITCH=1
            (check_others $built) && place $built >/dev/null
            cat $support/install-channel
            plutil -replace TidemarkChannel -string release $app/Contents/Info.plist 2>/dev/null \
              || plutil -insert TidemarkChannel -string release $app/Contents/Info.plist
            record_channel
            cat $support/install-channel
            """)
        #expect(printed == "refused\nsource /clone\nrelease")
    }

    /// The build records the kind in the Info.plist: a release with RELEASE=1, a build from source otherwise.
    @Test func theBuildRecordsTheKind() throws {
        let script = try String(contentsOf: Self.root.appending(path: "scripts/build.sh"), encoding: .utf8)
        #expect(script.contains("plutil -insert TidemarkChannel -string release $plist"))
        #expect(script.contains("plutil -insert TidemarkChannel -string source $plist"))
        let makefile = try String(contentsOf: Self.root.appending(path: "Makefile"), encoding: .utf8)
        #expect(makefile.contains("install:\n\t@scripts/install.sh --check\n"))
    }
}
