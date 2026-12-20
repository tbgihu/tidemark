import Foundation
import Testing

/// Updates install only commits signed by the publisher's key that install pinned (`pin_signers` and `verified` in
/// scripts/lib.sh, used by scripts/update.sh). Each test runs `update.sh check` in a clone of a throwaway upstream, in
/// a home folder of its own, with keys made for it by ssh-keygen: nothing of this Mac's git settings, keys or
/// Tidemark is read or changed.
struct SignedUpdateTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// An upstream with this clone's scripts and a signers file naming two keys, `publisher` and `recovery`, one
    /// commit signed by the first, and a clone of it with that file pinned and a stand-in for the Tidemark built from
    /// it. `signed <key> <git commit arguments>` and `unsigned <arguments>` commit what changed in the upstream;
    /// `check` prints what `update.sh check` exits with.
    private static let fixture = #"""
        set -euo pipefail
        t=$1 root=$2
        export HOME=$t/home GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null PATH=/usr/bin:/bin:/usr/sbin:/sbin
        export TIDEMARK_APPLICATIONS=$t/Applications
        export GIT_AUTHOR_NAME=Publisher GIT_AUTHOR_EMAIL=p@e.st GIT_COMMITTER_NAME=Publisher GIT_COMMITTER_EMAIL=p@e.st
        mkdir -p $HOME
        ssh-keygen -q -t ed25519 -N '' -C publisher -f $t/publisher
        ssh-keygen -q -t ed25519 -N '' -C recovery -f $t/recovery
        ssh-keygen -q -t ed25519 -N '' -C other -f $t/other
        up=$t/upstream clone=$t/clone
        git init -q -b main $up
        mkdir -p $up/scripts $up/Support
        cp $root/scripts/lib.sh $root/scripts/update.sh $up/scripts/
        cp $root/Support/Info.plist $up/Support/
        print -r -- "publisher namespaces=\"git\" $(<$t/publisher.pub)" > $up/Support/allowed_signers
        print -r -- "recovery namespaces=\"git\" $(<$t/recovery.pub)" >> $up/Support/allowed_signers
        signed() { local key=$1; shift; git -C $up add -A; git -C $up -c gpg.format=ssh -c user.signingkey=$t/$key commit -q -S "$@" }
        unsigned() { git -C $up add -A; git -C $up commit -q "$@" }
        check() { $clone/scripts/update.sh check >/dev/null 2>&1 && print 0 || print $? }
        pinned=$HOME/Library/"Application Support"/Tidemark/allowed_signers
        signed publisher -m First
        git clone -q $up $clone
        (cd $clone && source scripts/lib.sh && pin_signers >/dev/null)
        installed=$TIDEMARK_APPLICATIONS/Tidemark.app/Contents/Info.plist
        mkdir -p $installed:h
        plutil -create xml1 $installed
        plutil -insert TidemarkCommit -string $(git -C $clone rev-parse --short=12 HEAD) $installed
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

    /// What `update.sh check` exits with: 10 an update is available, 11 diverged, 12 refused as not the publisher's.
    @Test(arguments: [
        ("signed by the pinned key", "print a > $up/a; signed publisher -m Next", "10"),
        ("signed by the second pinned key", "print a > $up/a; signed recovery -m Next", "10"),
        ("signed by each pinned key in turn",
         "signed recovery --allow-empty -m One; signed publisher --allow-empty -m Two", "10"),
        ("unsigned", "print a > $up/a; unsigned -m Next", "12"),
        ("signed by an unknown key", "print a > $up/a; signed other -m Next", "12"),
        ("an unsigned commit under a signed one", "unsigned --allow-empty -m One; signed publisher --allow-empty -m Two", "12"),
        ("a signed commit that changes the shipped signers file",
         "print -r -- \"other namespaces=\\\"git\\\" $(<$t/other.pub)\" >> $up/Support/allowed_signers; signed publisher -m Keys", "12"),
        ("a signed commit that changes the signers file, changed back after",
         "print >> $up/Support/allowed_signers; signed publisher -m One; git -C $up checkout -q HEAD~1 -- Support; signed publisher -m Two", "12"),
        ("a rewritten history (not a fast-forward)", "signed publisher --amend --allow-empty -m Rewritten", "11"),
        ("the clone's own settings naming another signers file",
         "print -r -- \"other namespaces=\\\"git\\\" $(<$t/other.pub)\" > $t/theirs; git -C $clone config gpg.ssh.allowedSignersFile $t/theirs; signed other --allow-empty -m Next", "12"),
        ("nothing pinned", "rm $pinned; signed publisher --allow-empty -m Next", "12"),
        ("a pinned file others can write", "chmod 0666 $pinned; signed publisher --allow-empty -m Next", "12"),
        ("an unsigned commit, and a tag on it named like the installed commit",
         "unsigned --allow-empty -m Next; git -C $up tag $(git -C $clone rev-parse --short=12 HEAD)", "12"),
        ("the same tag already in the clone",
         "unsigned --allow-empty -m Next; git -C $clone fetch -q; git -C $clone tag $(git -C $clone rev-parse --short=12 HEAD) origin/main", "12"),
        ("a signed commit, and a tag named like it on an unsigned one",
         "signed publisher --allow-empty -m Next; git -C $clone tag $(git -C $up rev-parse --short=12 HEAD) HEAD", "10"),
        ("nothing new", "", "0"),
    ])
    func check(_ situation: String, _ steps: String, _ expected: String) throws {
        let printed = try run(steps + "\ncheck\ngit -C $clone rev-list --count HEAD")
        #expect(printed == "\(expected)\n1", "\(situation)")         // and the clone never moved
    }

    /// The commit refused is said by name, in the log Settings points to.
    @Test func aRefusalSaysWhy() throws {
        let printed = try run("print a > $up/a; unsigned -m Next; $clone/scripts/update.sh check || true")
        #expect(printed.contains("isn't signed by a trusted key"))
        #expect(printed.contains("Update not installed: not signed by a trusted key"))
    }

    /// Install pins the clone's signers file outside the clone, readable by all and writable by its owner alone, and
    /// keeps one pinned before, whatever the clone's says.
    @Test func installPinsTheSignersOnce() throws {
        let printed = try run("""
            /usr/bin/stat -f %Lp $pinned
            cmp -s $pinned $clone/Support/allowed_signers && print same
            print -r -- "other namespaces=\\"git\\" $(<$t/other.pub)" > $clone/Support/allowed_signers
            (cd $clone && source scripts/lib.sh && pin_signers)
            cmp -s $pinned $up/Support/allowed_signers && print kept
            """)
        #expect(printed.hasPrefix("644\nsame\n"))
        #expect(printed.contains("  kept      the signing key pinned before"))
        #expect(printed.hasSuffix("kept"))
    }

    /// The placeholder, which names no key, is refused by install: nothing is pinned or installed.
    @Test func installRefusesThePlaceholder() throws {
        let printed = try run("""
            rm $pinned
            grep '^#' \(Self.root.path)/Support/allowed_signers > $clone/Support/allowed_signers
            (cd $clone && source scripts/lib.sh && pin_signers) 2>&1 && print installed || print refused $?
            [[ -e $pinned ]] && print pinned || print none
            """)
        #expect(printed.contains("names no signing key yet (it is a placeholder)"))
        #expect(printed.hasSuffix("refused 1\nnone"))
    }
}
