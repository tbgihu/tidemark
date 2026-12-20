# Security

## Reporting a vulnerability

Please report a vulnerability privately through
[GitHub's security advisories](https://github.com/tbgihu/tidemark/security/advisories/new), not in a public issue.
Include what you found, how to reproduce it, and the commit you tested.

## Supported versions

Only the newest release, and the newest commit on `main`, which Tidemark updates itself to.

## What Tidemark holds

- **OAuth tokens** for each Claude account you add, in your login keychain (service `io.github.tbgihu.tidemark`,
  account `oauth-tokens`, split over `oauth-tokens#1`… when longer than one item holds). They are never written
  anywhere else, never logged, and only sent to Anthropic.
- **Admin API keys** for each API organisation you add, in a second item of the same service (account
  `admin-api-keys`). They too are never written anywhere else, never logged, and only sent to `api.anthropic.com`.
  An admin key has full admin rights over its organisation, though Tidemark only calls two read-only endpoints with
  it (`/v1/organizations/me` and `/v1/organizations/cost_report`). Use a dedicated key with an expiry, and revoke it
  in the Claude Console when you no longer need it: removing the organisation from Tidemark deletes the key from this
  Mac but doesn't revoke it.
- **Usage data** (percentages and reset times), names and email addresses, organisation names and daily costs in
  `~/Library/Application Support/Tidemark`.
- Each provider's credentials in an item of their own in the same service, one per way of signing in (see
  `Login.secretItem`), held to the same rules: never written anywhere else, never logged, sent only to that provider.
  A provider that signs in on its website keeps its session in a web data store of the account's own, isolated from
  Safari and every other account, and deleted with the account.

### Who can read the Keychain items

Tidemark creates, reads and deletes its items only through Apple's `/usr/bin/security`, so their access list names
that tool, not one build of Tidemark. That is what lets every rebuild and update read them without asking, whether
Tidemark was built from source or installed from a release: macOS would otherwise tie the items to Tidemark's exact
build. The cost is that **any process running as you can read them without a prompt**, by running `security
find-generic-password` the same way. This is the same trust boundary as command-line tools that keep tokens in the
Keychain (`gh`, for one): it protects the secrets at rest and from other users, not from software you already run.

Secrets never appear in a process's arguments: they reach `security` on its standard input. Tidemark never hands a
locked keychain to the tool (it would ask for your password); it waits until the keychain is unlocked. Each item
carries a marker, and Tidemark never reads, overwrites or deletes an item it didn't write.

## Where Tidemark connects

Tidemark talks only to the providers of the accounts you add, and only to read: a few requests per refresh, and one
a day to check whom a credential belongs to, each to that provider's own hosts:

- **Claude**: `api.anthropic.com` (`/api/oauth/usage` and `/api/oauth/profile`; for Console organisations,
  `/v1/organizations/me` and `/v1/organizations/cost_report`), `platform.claude.com` (tokens) and, while you sign in,
  `claude.com`/`claude.ai`.
- **OpenAI**: `chatgpt.com` (`/backend-api/wham/usage`) and `auth.openai.com` (device-code sign-in and token
  refresh) for ChatGPT accounts; `api.openai.com` (`/v1/organization/costs`) for API organisations. It keeps a
  ChatGPT account's tokens and the claims it needs from the ID token (ids, name, email), never the ID token itself.
- **Copilot**: `github.com` (device sign-in and token refresh, with Tidemark's own OAuth App and the `read:user`
  scope) and `api.github.com` (`/user` and `/copilot_internal/user`).
- **Cursor**: `cursor.com` (`/api/usage-summary` and `/api/auth/me`) with the session cookie. While you sign in, the
  sheet shows Cursor's own sign-in pages (`authenticator.cursor.sh`, WorkOS) and whichever identity provider you
  choose there, and never leaves the account's isolated data store.
- **Antigravity**: nothing directly. Tidemark runs Antigravity's own command line tool, `agy -p /usage` and `agy -p
  /credits`, in plan mode, sandboxed, in an empty folder and without a `PATH`, and reads what it prints; `agy`
  answers from Google with its own sign-in. Tidemark never reads Antigravity's files or credentials, stores nothing
  for it, and stops a reading that asks to sign in.
- **Kiro**: `codewhisperer.us-east-1.amazonaws.com` or `q.eu-central-1.amazonaws.com` (`GetUsageLimits`), by the
  region of the account's Kiro profile. To sign in with AWS Builder ID, `oidc.us-east-1.amazonaws.com`: Tidemark
  registers a client of its own for each sign-in, whose id and secret it keeps with the tokens, since refreshing them
  needs both. To sign in with Google or GitHub, `prod.us-east-1.auth.desktop.kiro.dev`, with the client id of Kiro's
  command line tool. Both sign in with a code you enter in your browser, and refresh their tokens there.
- **xAI**: `management-api.x.ai` (the team's prepaid balance, invoice preview and daily usage).
- **OpenRouter**: `openrouter.ai` (`/api/v1/key`, and `/api/v1/credits` with a management key).
- **Warp**: `app.warp.dev` (`/graphql/v2`), whose edge requires a Warp-like User-Agent.
- **DeepSeek**: `api.deepseek.com` (`/user/balance`).
- **Kimi**: `api.kimi.ai` or `api.kimi.com` (Kimi Code usage), `api.moonshot.ai` or `api.moonshot.cn` (Moonshot API
  balance), by the region chosen.
- **z.ai**: `api.z.ai` or `open.bigmodel.cn` (GLM Coding Plan quota), by the region chosen.
- **MiniMax**: `api.minimax.io` or `api.minimaxi.com` (Coding Plan remains), by the region chosen.
- **Ollama**: `ollama.com` (`/api/balance`), at most once a minute, inside its documented 10 requests a minute.
- **OpenCode**: `opencode.ai` (`/zen/go/v1/usage`, and the Console's `/console/api/billing/status` and
  `/console/api/usage/summary`).
- **ElevenLabs**: `api.elevenlabs.io` (`/v1/user/subscription`), with a key that needs only Read access to User.

It never reads the credentials, cookies or files of the providers' own apps or of any browser.

Besides these, it checks for updates (below). During an OAuth sign-in it listens on a random port of
`127.0.0.1`/`::1` for the redirect, rejects any request whose `state` doesn't match, and stops listening once the
sign-in ends.

## Updates

Tidemark updates itself every 2 hours unless updates are set to Manually, and when you click **Check for Updates**,
and only to what the publisher signed:

- A copy installed from the disk image fetches the newest release's `SHA256SUMS` and its signature from GitHub
  (`github.com`, and the download host it redirects to). On its first update it pins the signers file inside its
  bundle to `~/Library/Application Support/Tidemark/allowed_signers`, yours and writable by you alone. From then on
  it takes a release only when `ssh-keygen` verifies that signature against the pinned copy, for files, the release
  is newer than itself, and the disk image it downloads matches the signed checksum and holds Tidemark at that
  version with a valid code signature. It then replaces itself in place.
- A copy built from source runs `git fetch` in its clone. `make install` pins the clone's `Support/allowed_signers`
  the same way, and an update builds and installs only when every new commit verifies against the pinned copy with
  git's own SSH signature support, with no settings from the clone or what it fetched, and none changes the signers
  file.
- Anything else is refused before any of it is built or opened, and Settings says **Update not installed: not signed
  by a trusted key**. No update changes the pinned copy: only removing it and installing again pins another.

Both kinds install to `/Applications/Tidemark.app` and share the pinned copy, which stays when one kind replaces the
other there. One kind is installed at a time, recorded in the copy's `Info.plist` and in
`~/Library/Application Support/Tidemark/install-channel`, and only you switch it: `make install` replaces a release
only with `SWITCH=1`, and a release opened where a build from source is installed asks before it replaces it. Each prepares its updates in a folder of its own, `~/Library/Caches/Tidemark/update-source` or
`update-release`. Move to Applications, offered when Tidemark runs from the disk image, checks its copy with
`codesign --verify --strict` before it opens it, and clears the quarantine flag of that copy only.

A release is signed ad hoc, with the hardened runtime, and the same commit builds the same app: at a release's
commit, with the same Xcode, `RELEASE=1 scripts/build.sh` builds `build/Tidemark.app` with the same `CDHash` that
`codesign -dvvv` prints for the one in the disk image.
