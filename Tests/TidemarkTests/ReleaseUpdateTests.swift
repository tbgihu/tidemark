import Foundation
import Testing

/// A copy of Tidemark installed from a disk image updates from the newest GitHub release, through scripts/update.sh
/// inside its bundle: only to a newer version, whose SHA256SUMS is signed by a key of the signers file pinned from
/// the bundle, and whose disk image matches it. Each test runs a stand-in copy in a home folder of its own, against
/// releases in a folder (`TIDEMARK_RELEASES`), with keys made for it by ssh-keygen: nothing of this Mac's Tidemark, keys or
/// settings is read or changed, and nothing is installed or opened. One at a time, as each makes disk images.
@Suite(.serialized) struct ReleaseUpdateTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// `bundle <folder> <version>` makes a stand-in Tidemark.app whose signers file names `publisher` and `recovery`;
    /// one at 0.1.0 is the installed copy. `release <version> [<key> [<namespace>]]` publishes that version, its
    /// checksums signed with <key>; `run <command>` prints what update.sh exits with.
    private static let fixture = #"""
        set -euo pipefail
        t=$1 root=$2
        export HOME=$t/home GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null PATH=/usr/bin:/bin:/usr/sbin:/sbin
        export TIDEMARK_RELEASES=file://$t/releases TIDEMARK_APPLICATIONS=$t/Applications
        mkdir -p $HOME $t/releases
        for key in publisher recovery other; do ssh-keygen -q -t ed25519 -N '' -C $key -f $t/$key; done
        bundle() {
          local a=$1/Tidemark.app
          mkdir -p $a/Contents/MacOS $a/Contents/Resources/{scripts,Support}
          cp $root/Support/Info.plist $a/Contents/Info.plist
          plutil -replace CFBundleShortVersionString -string $2 $a/Contents/Info.plist
          cp /usr/bin/true $a/Contents/MacOS/Tidemark
          cp $root/scripts/{lib,update}.sh $a/Contents/Resources/scripts/
          { print -r -- "publisher namespaces=\"git,file\" $(<$t/publisher.pub)"
            print -r -- "recovery namespaces=\"git,file\" $(<$t/recovery.pub)" } > $a/Contents/Resources/Support/allowed_signers
          codesign --force --sign - $a 2>/dev/null
        }
        release() {
          rm -rf $t/releases $t/image
          mkdir -p $t/releases $t/image
          bundle $t/image $1
          hdiutil create -quiet -volname Tidemark -srcfolder $t/image -fs HFS+ -format UDZO -ov $t/releases/Tidemark-$1.dmg
          (cd $t/releases && shasum -a 256 Tidemark-$1.dmg > SHA256SUMS)
          if [[ -n ${2-} ]]; then ssh-keygen -Y sign -q -n ${3:-file} -f $t/$2 $t/releases/SHA256SUMS; fi
        }
        bundle $HOME/Applications 0.1.0
        app=$HOME/Applications/Tidemark.app
        stage=$HOME/Library/Caches/Tidemark/update-release
        pinned=$HOME/Library/"Application Support"/Tidemark/allowed_signers
        run() { $app/Contents/Resources/scripts/update.sh $1 >/dev/null 2>&1 && print 0 || print $? }
        """#

    /// Runs the fixture, then `steps`: what they print.
    private func run(_ steps: String) throws -> String {
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-fc", Self.fixture + "\n" + steps, "fixture", scratch.path, Self.root.path]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardOutput = output
        try process.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "the fixture failed")
        return printed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What `update.sh check` exits with: 0 nothing newer, 10 a newer release, 3 none reachable, 12 refused.
    @Test(arguments: [
        ("a newer release signed by the first key", "release 0.2.0 publisher", "10"),
        ("a newer release signed by the second key", "release 0.2.0 recovery", "10"),
        ("a newer release signed by an unknown key", "release 0.2.0 other", "12"),
        ("a newer release with no signature", "release 0.2.0", "12"),
        ("a signature made for commits, not files", "release 0.2.0 publisher git", "12"),
        ("checksums changed after they were signed", "release 0.2.0 publisher; print \"$(printf %064d 0)  Tidemark-0.3.0.dmg\" > $t/releases/SHA256SUMS", "12"),
        ("the same version", "release 0.1.0 publisher", "0"),
        ("an older version", "release 0.0.9 publisher", "0"),
        ("no release to reach", "", "3"),
        ("a pinned copy that no longer names the key",
         "release 0.2.0 publisher; run check >/dev/null; print -r -- \"other namespaces=\\\"git,file\\\" $(<$t/other.pub)\" > $pinned", "12"),
    ])
    func check(_ situation: String, _ steps: String, _ expected: String) throws {
        let printed = try run(steps + "\nrun check")
        #expect(printed == expected, "\(situation)")
    }

    /// The first check pins the bundle's signers file, readable by all and writable by its owner alone.
    @Test func theFirstCheckPinsTheBundlesSigners() throws {
        let printed = try run("""
            release 0.2.0 publisher
            run check
            /usr/bin/stat -f %Lp $pinned
            cmp -s $pinned $app/Contents/Resources/Support/allowed_signers && print same
            """)
        #expect(printed == "10\n644\nsame")
    }

    /// A prepare stages the release's app, at its version, for install to put in place.
    @Test func aSignedReleaseIsStaged() throws {
        let printed = try run("""
            release 0.2.0 recovery
            run prepare
            cat $stage/commit
            plutil -extract CFBundleShortVersionString raw $stage/Tidemark.app/Contents/Info.plist
            """)
        #expect(printed == "0\n0.2.0\n0.2.0")
    }

    /// A disk image other than the one the signed checksums name, or one holding another version, stages nothing.
    @Test(arguments: [
        ("a disk image swapped after signing",
         "release 0.2.0 publisher; cp $t/releases/SHA256SUMS{,.sig} $t; release 0.2.0; cp $t/SHA256SUMS{,.sig} $t/releases; print extra > $t/image/extra; hdiutil create -quiet -volname Tidemark -srcfolder $t/image -fs HFS+ -format UDZO -ov $t/releases/Tidemark-0.2.0.dmg",
         "12"),
        ("a disk image holding another version",
         "release 0.2.0 publisher; mv $t/releases/Tidemark-0.2.0.dmg $t/releases/Tidemark-0.3.0.dmg; (cd $t/releases && shasum -a 256 Tidemark-0.3.0.dmg > SHA256SUMS); rm $t/releases/SHA256SUMS.sig; ssh-keygen -Y sign -q -n file -f $t/publisher $t/releases/SHA256SUMS",
         "1"),
    ])
    func refusedImage(_ situation: String, _ steps: String, _ expected: String) throws {
        let printed = try run(steps + "\nrun prepare\n[[ -e $stage/Tidemark.app ]] && print staged || print nothing")
        #expect(printed == "\(expected)\nnothing", "\(situation)")
    }

    /// Updates never go backwards, and compare versions as numbers.
    @Test(arguments: [("0.2.0", "0.1.0", true), ("0.10.0", "0.9.9", true), ("1.0.0", "1.0.0", false),
                      ("0.1.0", "0.2.0", false), ("0.2", "0.1.0", false), ("0.2.0;id", "0.1.0", false)])
    func newer(_ a: String, _ b: String, _ expected: Bool) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-fc", "source \"$1\" && newer \"$2\" \"$3\"", "newer",
                             Self.root.appending(path: "scripts/lib.sh").path, a, b]
        try process.run()
        process.waitUntilExit()
        #expect((process.terminationStatus == 0) == expected)
    }
}
