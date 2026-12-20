#!/bin/zsh
# Installs build/Tidemark.app as /Applications/Tidemark.app (~/Applications/Tidemark.app where this account can't write
# to /Applications, `say_fallback`), quitting the running one first, and opens it.
# A copy already there, built from source or from the disk image, is replaced in place: same path, bundle identifier
# and Keychain access, so its login item and notification permission carry over. Any other installed copy, one left
# in ~/Applications by an earlier install say, gives up its login item and goes to the Trash, and this one opens at
# login if it did (`retire_others`). Your settings, data and the pinned signing key are shared by every copy, and
# stay. A newer copy, of either kind, is never replaced by an older build unless DOWNGRADE=1 (`check_others`).
# One kind is installed at a time: a release (the disk image) is replaced only with SWITCH=1 (`check_switch`), which
# `install.sh --check` checks alone, before anything is built. The kind installed is recorded (`record_channel`).
# Pins the publisher's signing key first (`pin_signers`), which updates are checked against.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib.sh

check_switch
[[ ${1-} == --check ]] && exit 0
lock
check_switch
check_others build/Tidemark.app
pin_signers
first=true
[[ -d $app || -n $(others) ]] && first=false
replacing=$(installed_releases | head -n 1)                       # SWITCH=1: the release this build replaces
[[ -n $replacing ]] && replacing="$(describe $replacing) at $replacing"
stop_app
place build/Tidemark.app
login=$(retire_others)
[[ -n $replacing ]] && print "  switched  from $replacing: this build updates from this clone from now on"
rm -rf $stage/Tidemark.app $stage/commit                          # a prepared update this build supersedes
[[ -n $replacing ]] && rm -rf $caches/update-release              # and one the release prepared
if [[ $login == on ]]; then
  $app/Contents/MacOS/Tidemark --adopt || print -u2 "  note      Tidemark couldn't add itself to your login items: turn it on in its settings"
fi
if $first; then
  print "  note      Tidemark opens at login: turn it off in its settings"
fi
say_fallback
open $app
