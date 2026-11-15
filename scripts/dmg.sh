#!/bin/zsh
# Builds a release of Tidemark for GitHub into build/release, from HEAD as committed, in a worktree of its own:
#   Tidemark-<version>.dmg   Tidemark.app (RELEASE=1: signed ad hoc, with the hardened runtime) and a link to Applications to
#                       drag it onto. The same commit builds the same app, so its code hash changes only with its
#                       sources.
#   SHA256SUMS          its SHA-256, as `shasum -a 256 -c SHA256SUMS` checks it.
#   SHA256SUMS.sig      an SSH signature of SHA256SUMS, `ssh-keygen -Y sign -n file` with the key git signs with
#                       (user.signingkey), checked here against Support/allowed_signers, as updates check it.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib.sh

say() { printf "  %-9s %s\n" $1 $2 }
fail() { print -u2 "  $1"; exit 1 }

git rev-parse --verify --quiet HEAD >/dev/null || fail "not a git clone with a commit: nothing to build a release from"
git show HEAD:$shipped_signers > /dev/null 2>&1 || fail "HEAD has no $shipped_signers"
key=$(git config user.signingkey) || fail "no signing key is configured (git config user.signingkey)"
[[ -z $(git status --porcelain) ]] || say note "changes that aren't committed are left out: the release is HEAD"

readonly out=$PWD/build/release work=$(mktemp -d -t tidemark-release)
trap 'git worktree remove --force $work/src 2>/dev/null; rm -rf $work' EXIT
git worktree add --quiet --detach $work/src HEAD
names_signer $work/src/$shipped_signers || fail "$shipped_signers names no signing key yet (it is a placeholder)"
version=$(plutil -extract CFBundleShortVersionString raw $work/src/Support/Info.plist)
readonly image=Tidemark-$version.dmg

(cd $work/src && RELEASE=1 scripts/build.sh)
mkdir $work/image
ditto $work/src/build/Tidemark.app $work/image/Tidemark.app
ln -s /Applications $work/image/Applications
rm -rf $out
mkdir -p $out
hdiutil create -quiet -volname Tidemark -srcfolder $work/image -fs HFS+ -format UDZO -ov $out/$image
(cd $out && shasum -a 256 $image > SHA256SUMS)

# The key: a file, or `key::` and a public key whose private key the SSH agent holds.
if [[ $key == key::* ]]; then
  print -r -- ${key#key::} > $work/signing.pub
  key=$work/signing.pub
fi
ssh-keygen -Y sign -q -n file -f ${~key} $out/SHA256SUMS || fail "could not sign SHA256SUMS with $key"
principal=$(ssh-keygen -Y find-principals -f $work/src/$shipped_signers -s $out/SHA256SUMS.sig 2>/dev/null | head -n 1)
[[ -n $principal ]] && ssh-keygen -Y verify -f $work/src/$shipped_signers -I $principal -n file \
  -s $out/SHA256SUMS.sig < $out/SHA256SUMS >/dev/null 2>&1 \
  || fail "the signature doesn't verify against $shipped_signers (namespaces must include \"file\"): nothing to publish"

say built "$out/$image"
say code "$(codesign -dvvv $work/src/build/Tidemark.app 2>&1 | awk -F= '/^CDHash=/ { print $2 }')"
say signed "SHA256SUMS, by $principal"
