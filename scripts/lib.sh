# Shared by the scripts (sourced).

# Tidemark lives at /Applications/Tidemark.app, however it is installed: dragged there from a disk image, or built
# from a clone with `make install`, which an administrator can do without sudo. Only where this account can't write
# to /Applications does a build go to ~/Applications instead (`fallback`). A copy installed from a disk image has
# these scripts inside its bundle (Contents/Resources/scripts), and updates with them from the newest GitHub release;
# one built from a clone updates from the clone. `TIDEMARK_APPLICATIONS` points the tests at a folder of their own.
readonly system_apps=${TIDEMARK_APPLICATIONS:-/Applications}
readonly user_apps=~/Applications
_lib=${${(%):-%x}:A}
if [[ $_lib == */Contents/Resources/scripts/lib.sh ]]; then
  readonly bundled=${_lib%/Contents/Resources/scripts/lib.sh}
  readonly app=$bundled fallback=
elif [[ -w $system_apps ]]; then
  readonly bundled= fallback=
  readonly app=$system_apps/Tidemark.app
else
  readonly bundled= fallback=1
  readonly app=$user_apps/Tidemark.app
fi
unset _lib
# Where a copy from a disk image finds the newest release (`TIDEMARK_RELEASES` points the tests at a folder).
readonly releases=${TIDEMARK_RELEASES:-https://github.com/tbgihu/tidemark/releases/latest/download}
readonly identifier=io.github.tbgihu.tidemark
readonly support=~/Library/"Application Support"/Tidemark
readonly signing=$support/signing
readonly keychain=$signing/tidemark.keychain-db
readonly identity="Tidemark Local Signing"
readonly marker=tidemark:security                                 # Tidemark's Keychain items (SecretStore)
# Updates are prepared in a folder of each kind's own: commits of a clone in update-source, releases in
# update-release. Only one installer or updater runs at a time, of either kind (`lock`).
readonly caches=~/Library/Caches/Tidemark
if [[ -n $bundled ]]; then readonly stage=$caches/update-release; else readonly stage=$caches/update-source; fi
readonly lockfile=$caches/update.lock
readonly lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
readonly webdata=~/Library/WebKit/$identifier                      # web sign-ins' isolated data stores
readonly shipped_signers=Support/allowed_signers                   # the publisher's signing key, as the clone has it
readonly pinned_signers=$support/allowed_signers                   # and as install pinned it, which updates check
readonly channel_record=$support/install-channel                  # the kind installed: "source <clone>" or "release"
# Every Keychain item Tidemark writes, one per way of signing in (a unit test keeps this in step with the providers).
readonly secret_items=(oauth-tokens admin-api-keys openai-chatgpt-tokens openai-admin-keys copilot-tokens cursor-sessions
  antigravity-cli kiro-builder-id-tokens kiro-google-tokens kiro-github-tokens xai-management-keys openrouter-api-keys
  warp-api-keys deepseek-api-keys kimi-code-keys moonshot-api-keys zai-api-keys minimax-api-keys ollama-api-keys
  opencode-api-keys elevenlabs-api-keys)

# One installer or updater at a time (shlock removes a lock whose process is gone). POSIX traps run when the script
# ends; zsh's own, set in a function, run when that function returns, which would release the lock at once.
setopt posix_traps
lock() {
  mkdir -p $caches
  rm -rf $caches/update                                           # the folder both kinds once shared
  local tries=0
  until shlock -f $lockfile -p $$; do
    (( ++tries > 1200 )) && { print -u2 "  another install or update is running"; exit 1 }
    sleep 0.1
  done
  trap 'rm -f $lockfile' EXIT
}

# Waits up to 5 s for process <pid> to exit.
await_exit() {
  zmodload zsh/zselect                                            # a 50 ms wait without starting a process
  for _ in {1..100}; do kill -0 $1 2>/dev/null || break; zselect -t 5 || true; done
}

running() { pgrep -x -U $UID Tidemark >/dev/null }

# Quits a running Tidemark.
stop_app() {
  if pkill -TERM -x -U $UID Tidemark 2>/dev/null; then
    for _ in {1..50}; do running || break; sleep 0.1; done
  fi
}

# The commit the installed Tidemark was built from, without the "+" of local changes.
installed() {
  local commit
  commit=$(plutil -extract TidemarkCommit raw $app/Contents/Info.plist 2>/dev/null) || return 0
  print ${commit%+}
}

# Puts <Tidemark.app> in place of the installed one with two renames, so a half-copied app is never installed.
place() {
  [[ -x $1/Contents/MacOS/Tidemark ]] || { print -u2 "  no complete Tidemark.app at $1: nothing installed"; exit 1 }
  mkdir -p $app:h
  rm -rf $app.old
  [[ -d $app ]] && mv $app $app.old
  if ! mv $1 $app; then
    [[ -d $app.old ]] && mv $app.old $app                         # put the installed one back
    print -u2 "  could not move the new Tidemark.app into place: kept the installed one"
    exit 1
  fi
  rm -rf $app.old
  record_channel
  launch_services -f $app                                         # never re-registers the login item
  print "  installed Tidemark $(plutil -extract CFBundleShortVersionString raw $app/Contents/Info.plist)"
}

# Tells LaunchServices of an app put in place (-f) or about to be removed (-u).
launch_services() { $lsregister $1 $2 2>/dev/null || true }

# Every installed copy of Tidemark but <self> ($app unless given), one a line: Tidemark*.app with Tidemark's bundle
# identifier in /Applications or ~/Applications, so "Tidemark 2.app", as Finder names a second one, too, and a copy
# left in ~/Applications from before every copy lived in /Applications.
others() {
  local self=${1:-$app} copy
  local -U copies=($system_apps/Tidemark*.app(N/:A) $user_apps/Tidemark*.app(N/:A))
  for copy in $copies; do
    [[ $copy != ${self:A} && $(plutil -extract CFBundleIdentifier raw $copy/Contents/Info.plist 2>/dev/null) == $identifier ]] \
      && print -r -- $copy
  done
  return 0
}

# The kind of Tidemark.app <app>, `source` or `release`: its Info.plist's TidemarkChannel, which build.sh sets, or for a
# build from before it, whether the Info.plist names a clone (InstallChannel).
channel_of() {
  local channel=$(plutil -extract TidemarkChannel raw $1/Contents/Info.plist 2>/dev/null)
  [[ $channel == (source|release) ]] && { print $channel; return }
  plutil -extract TidemarkSource raw $1/Contents/Info.plist >/dev/null 2>&1 && print source || print release
}

# How Tidemark.app <app> was installed: "built from source" or "from the disk image".
kind_of() {
  [[ $(channel_of $1) == source ]] && print "built from source" || print "from the disk image"
}

# Records the kind of the copy at $app as the one installed, in the support folder, as the app does (InstallRecord):
# "source <clone>" or "release". Every install and update of either kind writes it.
record_channel() {
  local channel=$(channel_of $app) clone
  [[ $channel == source ]] && clone=$(plutil -extract TidemarkSource raw $app/Contents/Info.plist 2>/dev/null) \
    && channel+=" $clone"
  mkdir -p $support
  print -r -- $channel > $channel_record.new && mv $channel_record.new $channel_record
}

# The installed copies from a release (the disk image), one a line: the copy at $app and every other (`others`).
installed_releases() {
  local copy
  for copy in $app ${(f)"$(others)"}; do
    [[ -d $copy && $(channel_of $copy) == release ]] && print -r -- $copy
  done
  return 0
}

# Refuses, and exits, when a release is installed and this build from source would replace it: one kind is installed
# at a time, and only SWITCH=1 switches. Nothing is changed.
check_switch() {
  local releases=(${(f)"$(installed_releases)"})
  (( $#releases )) && [[ ${SWITCH-} != 1 ]] || return 0
  print -u2 "  release   Tidemark is installed from a release (the disk image) at $releases[1],"
  print -u2 "            and one kind is installed at a time. To replace it with this build from source, run:"
  print -u2 "            make install SWITCH=1"
  exit 1
}

# "Tidemark 0.2.0 build 10, from the disk image".
describe() { print -r -- "Tidemark $(version_of $1) build $(build_of $1), $(kind_of $1)" }

# The build number of Tidemark.app <app> (the number of commits it was built from), or 0.
build_of() {
  local build=$(plutil -extract CFBundleVersion raw $1/Contents/Info.plist 2>/dev/null)
  [[ $build =~ '^[0-9]{1,9}$' ]] && print $build || print 0
}

# Whether Tidemark.app <a> is older than <b>: an older version, or the same version built from fewer commits.
older() {
  local a=$(version_of $1) b=$(version_of $2)
  newer $b $a || { [[ $a == $b ]] && (( $(build_of $1) < $(build_of $2) )) }
}

# Says why <built> can't replace the installed copies, and exits, when one is newer (unless DOWNGRADE=1) or is in a
# folder you can't change. The copy at $app counts too: a build from source and a copy from the disk image share that
# place, and neither replaces a newer one of the other. Nothing is changed.
check_others() {
  local built=$1 other
  local copies=(${(f)"$(others)"})
  [[ -d $app ]] && copies=($app $copies)
  for other in $copies; do
    # SWITCH=1 replaces a release whatever its version (`check_switch`).
    if [[ ${DOWNGRADE-} != 1 ]] && ! [[ ${SWITCH-} == 1 && $(channel_of $other) == release ]] && older $built $other; then
      print -u2 "  newer     $other is $(describe $other), newer than this build"
      print -u2 "            ($(version_of $built) build $(build_of $built)): nothing installed. Update this clone (git pull) and"
      print -u2 "            install again, or install this one in its place with \`make install DOWNGRADE=1\`"
      exit 1
    fi
    if [[ $other != $app && ! -w $other:h ]]; then
      print -u2 "  conflict  another copy of Tidemark is installed at $other, and only an administrator can remove it:"
      print -u2 "            drag it to the Trash in Finder, then install again. Nothing installed"
      exit 1
    fi
  done
}

# Says where Tidemark goes when this account can't write to /Applications, and how to have it there.
say_fallback() {
  [[ -n $fallback ]] || return 0
  print "  note      $system_apps is writable only by administrators, so Tidemark is installed to $app,"
  print "            which works the same for you. To have it in $system_apps, make this account an administrator"
  print "            (System Settings > Users & Groups), then run \`make install\` again: it moves there."
}

# Moves copy <other> to the Trash once it has given up its registrations (`Tidemark --retire`): its login item, which
# a copy elsewhere can't remove. Prints `on` when that login item was on. A copy that doesn't answer in 5 s is
# stopped and moved all the same. Your settings and data are shared by every copy, and stay.
retire() {
  local other=$1 answer=$caches/retire.$$ pid
  mkdir -p $caches
  if [[ -x $other/Contents/MacOS/Tidemark ]]; then
    $other/Contents/MacOS/Tidemark --retire > $answer 2>/dev/null &
    pid=$!
    await_exit $pid
    kill -KILL $pid 2>/dev/null || true
    wait $pid 2>/dev/null || true
  fi
  launch_services -u $other
  trash_or_rm $other || { rm -f $answer; return 1 }
  [[ $(cat $answer 2>/dev/null) == on ]] && print on
  rm -f $answer
  return 0
}

# Retires every other installed copy (`retire`), saying so. Prints `on` when one of them opened at login, for the new
# copy to open at login in its place.
retire_others() {
  local other state login=
  for other in ${(f)"$(others)"}; do
    if ! state=$(retire $other); then
      print -u2 "  failed    could not move $other to the Trash: drag it there in Finder"
      continue
    fi
    [[ $state == on ]] && login=on
    print -u2 "  replaced  $other, moved to the Trash with its login item; your settings and data stay"
  done
  [[ -n $login ]] && print on
  return 0
}

# How this clone stands against its upstream, from the commits only it has (<ahead>) and only the upstream has
# (<behind>): current, ahead (a developer's own commits: nothing to update to), behind (a fast-forward updates it)
# or diverged (a rewritten history: only resetting the clone can update it, which is never done for you).
relation() {
  if (( $2 == 0 )); then
    (( $1 == 0 )) && print current || print ahead
  elif (( $1 == 0 )); then
    print behind
  else
    print diverged
  fi
}

# Whether <dir> is a Tidemark clone at its top: never a home folder, the root or a link, and never another project.
is_our_clone() {
  local dir=$1
  [[ -d $dir && ! -L $dir && $dir != $HOME && $dir != / ]] || return 1
  [[ $(git -C $dir rev-parse --show-toplevel 2>/dev/null) == $dir ]] || return 1
  [[ -f $dir/scripts/uninstall.sh
     && $(plutil -extract CFBundleIdentifier raw $dir/Support/Info.plist 2>/dev/null) == $identifier ]]
}

# Prints why removing clone <dir> would lose work of yours, one reason a line, and succeeds when there is any:
# changes not committed, commits not pushed, branches never pushed, stashes, or worktrees of its own.
clone_unsafe() {
  local dir=$1 reasons=() name upstream track
  [[ -n $(git -C $dir status --porcelain 2>/dev/null) ]] && reasons+=("    changes that aren't committed")
  git -C $dir for-each-ref --format='%(refname:short)|%(upstream)|%(upstream:track)' refs/heads |
    while IFS='|' read -r name upstream track; do
      if [[ -z $upstream ]]; then reasons+=("    branch $name, never pushed")
      elif [[ $track == *ahead* ]]; then reasons+=("    commits on $name that aren't pushed")
      fi
    done
  [[ -n $(git -C $dir stash list 2>/dev/null) ]] && reasons+=("    stashed changes")
  # Its own worktrees, other than the update's in the caches (removed before the clone).
  git -C $dir worktree list --porcelain 2>/dev/null | while read -r key path; do
    [[ $key == worktree && $path != $dir && $path != $caches/* && $path != $stage ]] && reasons+=("    a worktree at $path")
  done
  (( $#reasons )) || return 1
  print -l -- $reasons
}

# Moves <path> to the Trash, where it can still be recovered; deletes it where there is no Trash tool.
trash_or_rm() {
  [[ -x /usr/bin/trash ]] && /usr/bin/trash $1 2>/dev/null && return 0
  rm -rf $1
}

# Whether allowed signers file <file> names a key: a line, not a comment, of a principal and an SSH public key.
names_signer() {
  grep -Eq '^[[:space:]]*[^#[:space:]][^[:space:]]*[[:space:]](.*[[:space:]])?(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp[0-9]+|sk-[a-z0-9-]+@openssh[.]com)[[:space:]]+AAAA[A-Za-z0-9+/]+=*([[:space:]]|$)' $1 2>/dev/null
}

# Pins the publisher's signing key for updates: copies the clone's signers file (run from the clone) out of it, to the
# support folder, readable by all and writable by you alone. A pinned file already there is kept, whatever the clone
# holds: only removing it by hand lets an install pin another. Refuses, so nothing is installed, while the clone's file
# names no key (the placeholder).
pin_signers() {
  if ! names_signer $shipped_signers; then
    print -u2 "  $shipped_signers names no signing key yet (it is a placeholder), so no update could be checked:"
    print -u2 "  nothing installed"
    exit 1
  fi
  if [[ -f $pinned_signers && ! -L $pinned_signers ]]; then
    cmp -s $shipped_signers $pinned_signers \
      || print "  kept      the signing key pinned before: remove $pinned_signers and install again to pin this clone's"
    return 0
  fi
  mkdir -p $support
  rm -f $pinned_signers $pinned_signers.new
  cp $shipped_signers $pinned_signers.new
  chmod 0644 $pinned_signers.new
  mv $pinned_signers.new $pinned_signers
  print "  pinned    the publisher's signing key, for updates"
}

# Whether the pinned signers file is one to trust: there, a file and not a link, naming a key, yours and writable by
# you alone. Says why not.
pinned() {
  if [[ ! -f $pinned_signers || -L $pinned_signers ]]; then
    print "  unsigned  no signing key is pinned, so no update can be checked: install again"
    return 1
  fi
  if [[ $(/usr/bin/stat -f '%u %Lp' $pinned_signers) != "$UID "(600|644) ]] || ! names_signer $pinned_signers; then
    print "  unsigned  $pinned_signers must name a key, be yours and be writable by you alone (0600 or 0644)"
    return 1
  fi
}

# The full hash of the one commit whose hash starts with <hash>, or nothing. What an update builds, checks and merges is
# always named this way: git takes a short hash for a tag or branch of that name first, which anyone who can push could
# make, and a full hash only ever for the commit.
commit_of() {
  local found=(${(f)"$(git rev-parse --disambiguate=$1 2>/dev/null)"})
  found=(${(f)"$(print -l $found | git cat-file --batch-check='%(objecttype) %(objectname)' | sed -n 's/^commit //p')"})
  (( $#found == 1 )) && print $found
}

# Whether every commit after HEAD up to <new>, a full hash, is the publisher's: signed by a key the pinned signers file names, as
# git's own SSH signature support checks it with that file alone (never with a program or signers file the clone's
# settings name, and never accepting another kind of signature), and none changing the clone's signers file, which
# only a new install pins. Says why not, and fails, at the first that isn't, or when nothing safe is pinned.
verified() {
  local new=$1 commit shipped
  [[ $new =~ '^[0-9a-f]{40}$' ]] || { print "  unsigned  no such commit, so nothing is checked: not updated"; return 1 }
  pinned || return 1
  shipped=$(git rev-parse -q --verify "HEAD:$shipped_signers" || true)
  for commit in $(git rev-list --reverse HEAD..$new); do
    if [[ $(git rev-parse -q --verify "$commit:$shipped_signers" || true) != $shipped ]]; then
      print "  unsigned  ${commit:0:12} changes $shipped_signers, which no update may: not updated"
      return 1
    fi
    if ! git -c gpg.format=ssh -c gpg.ssh.allowedSignersFile=$pinned_signers -c gpg.ssh.program=/usr/bin/ssh-keygen \
        -c gpg.program=/usr/bin/false -c gpg.x509.program=/usr/bin/false verify-commit $commit >/dev/null 2>&1; then
      print "  unsigned  ${commit:0:12} isn't signed by a trusted key (one the pinned signers file names)"
      return 1
    fi
  done
}

# Whether <folder>/SHA256SUMS is signed, in <folder>/SHA256SUMS.sig, by a key the pinned signers file names for files
# (`ssh-keygen -Y sign -n file`), as ssh-keygen checks it with that file alone. Says why not.
sums_signed() {
  local principal
  pinned || return 1
  principal=$(/usr/bin/ssh-keygen -Y find-principals -f $pinned_signers -s $1/SHA256SUMS.sig 2>/dev/null | head -n 1)
  if [[ -z $principal ]] || ! /usr/bin/ssh-keygen -Y verify -f $pinned_signers -I $principal -n file \
      -s $1/SHA256SUMS.sig < $1/SHA256SUMS >/dev/null 2>&1; then
    print "  unsigned  the release's checksums aren't signed by a trusted key (one the pinned signers file names)"
    return 1
  fi
}

# Whether version <a> (major.minor.patch) is newer than <b>. Anything else is never newer.
newer() {
  [[ $1 =~ '^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$' && $2 =~ '^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$' ]] || return 1
  local a=(${(s:.:)1}) b=(${(s:.:)2}) i
  for i in 1 2 3; do
    (( a[i] > b[i] )) && return 0
    (( a[i] < b[i] )) && return 1
  done
  return 1
}

# The version of Tidemark.app <app>, or nothing.
version_of() {
  plutil -extract CFBundleShortVersionString raw $1/Contents/Info.plist 2>/dev/null || true
}
