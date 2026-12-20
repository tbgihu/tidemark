#!/bin/zsh
# Tidemark's updates. An install from a clone updates the clone to its upstream and rebuilds; a copy installed from a
# disk image, which runs this from inside its bundle, installs the newest GitHub release (`release_latest`).
#
#   update.sh            `make update`: prepare, then install right away and reopen Tidemark.
#   update.sh check      fetch and compare; exits 10 when something newer than the installed Tidemark exists, 3
#                        offline, 11 when the clone's history has diverged from its upstream, 12 when a new commit
#                        isn't the publisher's (`verified`). Nothing is built.
#   update.sh prepare    fetch, and when the upstream (or this clone) is ahead of the installed Tidemark, build that
#                        commit into the stage. Nothing installed changes. Tidemark runs this every 2 hours unless
#                        its updates are set to Manually. Exits 3 when offline, 11 when diverged, 12 when a new
#                        commit isn't the publisher's (nothing built).
#   update.sh install [--after <pid>]
#                        wait for <pid> (Tidemark) to exit, prepare again unless the stage was readied in the last
#                        10 minutes, fast-forward the clone, put the new Tidemark.app in place and open it. If
#                        anything fails the installed Tidemark stays as it was and is opened again.
#
# Never moves the clone backwards or across local commits, never resets it, and never prompts, since there may be no
# terminal. A clone whose history diverged from its upstream (after a history rewrite) is reported as such, never as
# up to date: `git fetch origin && git reset --hard origin/main && make install` in the clone brings it back.
# Nor does it build, or move the clone to, a commit it hasn't checked: every new commit must be signed by the
# publisher's key that install pinned outside the clone (`verified` in lib.sh), or nothing of the update is used.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib.sh
if [[ -z $bundled ]]; then
  git rev-parse --git-dir >/dev/null 2>&1 || { print "  not a git clone, so there is nothing to update from"; exit 0 }
fi
export GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15"

# Fetches, then sets `target` to the commit to install: the upstream, or this clone if it is ahead; `state` to how
# the clone stands against its upstream (`relation`); and `unsigned` when the upstream's new commits aren't all the
# publisher's, in which case `target` stays this clone.
latest() {
  [[ -n $bundled ]] && { release_latest; return }
  mkdir -p $stage
  touch $stage/checked
  git fetch --quiet --no-tags 2>/dev/null || { offline=1; print "  could not fetch, so using the commits already here" }
  local head=$(git rev-parse HEAD)
  target=$(git rev-parse '@{upstream}' 2>/dev/null) || target=$head
  local counts=(${=$(git rev-list --left-right --count HEAD...@{upstream} 2>/dev/null)})
  state=$(relation ${counts[1]:-0} ${counts[2]:-0})
  git merge-base --is-ancestor $head $target 2>/dev/null || target=$head      # local commits: build those
  unsigned=false
  if [[ $target != $head ]] && ! verified $target; then unsigned=true; target=$head; fi
  target=${target:0:12}
}

# For a copy from a disk image: fetches the newest release's SHA256SUMS and its signature, and sets `target` to its
# version when that is newer than this copy's, else to this copy's (never an older one); `unsigned` when the
# checksums aren't signed by a trusted key (`sums_signed`, against the signers file pinned from this copy's bundle on
# its first update); `release` to the disk image they name.
release_latest() {
  mkdir -p $stage
  touch $stage/checked
  [[ -f $pinned_signers ]] || pin_signers >/dev/null
  rm -rf $stage/release
  mkdir -p $stage/release
  target=$(version_of $app) state=current unsigned=false release=
  if ! fetch SHA256SUMS; then
    offline=1
    print "  could not fetch the newest release"
    return
  fi
  if ! fetch SHA256SUMS.sig; then
    print "  unsigned  the newest release has no signature"
    unsigned=true
    return
  fi
  sums_signed $stage/release || { unsigned=true; return }
  release=$(awk '$2 ~ /^Tidemark-[0-9]+[.][0-9]+[.][0-9]+[.]dmg$/ { print $2; exit }' $stage/release/SHA256SUMS)
  local version=${${release#Tidemark-}%.dmg}
  newer $version $target && target=$version
  return 0
}

# Fetches <name> of the newest release into the stage. No --retry: with it, macOS 27.3's curl (8.14.1) exits 0 for a
# file it couldn't fetch, and a Mac that is offline would be told that the release isn't signed.
fetch() {
  curl -fsSL --proto '=https,file' --max-time 300 -o $stage/release/$1 $releases/$1 2>/dev/null
}

# For a copy from a disk image: downloads the release's disk image, checks it against the signed checksums, and
# copies the Tidemark.app in it, which must be Tidemark at that version, into the stage. A disk image that doesn't match
# is refused as unsigned.
release_build() {
  local image=$stage/release/$release mount=$stage/release/mount expected
  fetch $release || { print "  could not download $release"; return 1 }
  expected=$(awk -v name=$release '$2 == name { print $1; exit }' $stage/release/SHA256SUMS)
  if [[ -z $expected || $(shasum -a 256 $image | cut -c 1-64) != $expected ]]; then
    print "  unsigned  $release doesn't match the signed checksums"
    unsigned=true
    refused
  fi
  hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint $mount $image || { print "  could not open $release"; return 1 }
  local found=$mount/Tidemark.app ok=true
  [[ $(plutil -extract CFBundleIdentifier raw $found/Contents/Info.plist 2>/dev/null) == $identifier \
     && $(version_of $found) == $target ]] && codesign --verify --strict $found 2>/dev/null || ok=false
  $ok && ditto $found $stage/Tidemark.app
  hdiutil detach -quiet $mount || hdiutil detach -quiet -force $mount || true
  $ok || { rm -rf $stage/Tidemark.app; print "  $release doesn't hold Tidemark $target"; return 1 }
  rm -rf $stage/release
}

# What the installed Tidemark is, as `target` names it: its commit, or for a copy from a disk image its version.
current() {
  if [[ -n $bundled ]]; then version_of $app; else installed; fi
}

# Says, and exits 11, when the clone can't be updated without resetting it.
diverged() {
  [[ $state == diverged ]] || return 0
  print "  diverged  this copy's history differs from the source: run"
  print "            git fetch origin && git reset --hard origin/main && make install"
  exit 11
}

# Says, and exits 12, when the upstream has commits that aren't the publisher's: nothing of them is built.
refused() {
  $unsigned || return 0
  print "  refused   Update not installed: not signed by a trusted key"
  exit 12
}

# Reports whether something newer than the installed Tidemark exists. Fetches and compares only.
check() {
  latest
  diverged
  refused
  if [[ $target == $(current) ]]; then print "  up to date ($target)"; return 0; fi
  print "  available $target"
  return 10
}

prepare() {
  local target state unsigned release
  latest
  diverged
  refused
  rm -rf $stage/src                                               # left by a build that failed or was interrupted

  if [[ $target == $(current) ]]; then
    rm -rf $stage/Tidemark.app $stage/commit
    print "  up to date ($target)"
    return
  fi
  if [[ -d $stage/Tidemark.app && $(cat $stage/commit 2>/dev/null) == $target ]]; then
    touch $stage/commit                                           # confirmed the latest just now
    print "  ready     $target"
    return
  fi

  print "  building  $target"
  rm -rf $stage/Tidemark.app $stage/commit
  if [[ -n $bundled ]]; then
    release_build || return 1
  else
    git worktree prune                                              # forget one that was deleted, by an uninstall too
    git worktree add --quiet --detach $stage/src $(commit_of $target)
    if ! (repo=$PWD; cd $stage/src && TIDEMARK_SOURCE=$repo scripts/build.sh >/dev/null); then
      git worktree remove --force $stage/src
      print "  could not build $target"
      return 1
    fi
    mv $stage/src/build/Tidemark.app $stage/Tidemark.app
    $lsregister -u $stage/Tidemark.app 2>/dev/null || true          # only the installed app is Tidemark to macOS
    git worktree remove --force $stage/src
  fi
  print $target > $stage/commit
  print "  ready     $target"
}

install() {
  if [[ ${1-} == --after ]]; then
    await_exit $2
    shift 2
  fi
  # Whatever happens, Tidemark (the new one, or the old one if anything failed) runs again afterwards.
  trap 'rm -f $lockfile; [[ -d $app ]] && open $app' EXIT
  # Install the latest commit, or what is staged when offline. A stage that a prepare built or confirmed in the
  # last 10 minutes counts as the latest, unlike one that a later `check` merely fetched past.
  offline=0
  local fresh=($stage/commit(Nmm-10))
  if ! [[ -d $stage/Tidemark.app && -n $fresh ]]; then prepare || true; fi
  [[ -d $stage/Tidemark.app ]] || return 0
  local target=$(<$stage/commit)
  if [[ $target == $(current) ]]; then
    print "  up to date ($target)"
  elif [[ -n $bundled ]] && ! newer $target $(current); then
    print "  kept      $(current): $target isn't newer"
  elif [[ -z $bundled ]] && ! verified "$(commit_of $target)"; then
    print "  refused   Update not installed: not signed by a trusted key"
  elif [[ -z $bundled && -d $app ]] && older $stage/Tidemark.app $app; then
    print "  kept      $(describe $app): newer than $target"
  elif [[ -z $bundled ]] && ! git merge --ff-only --quiet $(commit_of $target) 2>/dev/null; then
    print "  could not fast-forward to $target, so kept $(current)"
  else
    stop_app
    # Puts the installed one back if it can't. A clone's update also moves Tidemark to /Applications from where an
    # earlier install put it: the copy left there gives up its login item, which this one takes over.
    if (place $stage/Tidemark.app) && [[ -z $bundled && $(retire_others) == on ]]; then
      $app/Contents/MacOS/Tidemark --adopt || true
    fi
    say_fallback
  fi
  rm -rf $stage/Tidemark.app $stage/commit                        # else every launch would try it again
}

case ${1-} in
  prepare) lock; offline=0; prepare; exit $(( offline ? 3 : 0 )) ;;           # 3: could not reach the remote
  check) lock; offline=0; check && rc=0 || rc=$?; (( offline )) && exit 3; exit $rc ;;   # 10: available, 11, 12: see above
  install) shift; lock; install "$@" ;;
  "")
    lock
    offline=0
    prepare
    [[ -d $stage/Tidemark.app ]] || exit 0
    install
    ;;
  *) print -u2 "usage: update.sh [check | prepare | install [--after <pid>]]"; exit 64 ;;
esac
