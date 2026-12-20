# Tidemark

Your AI usage limits and spend in the menu bar, for every account you use: Claude, OpenAI, Copilot, Cursor, xAI
and more. Native macOS, no dependencies.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img src="docs/hero-light.png" width="640" alt="The menu bar with Tidemark's item: three Claude accounts as small stacks of bars labelled 5h, w(A) and w(F) for the 5-hour, weekly and Fable limits, an API organisation's cost this month, a ChatGPT account, a Copilot account and an OpenCode account's credit balance, each with a thin line in its provider's colour down its left; the Claude items are highlighted. Below it, Tidemark's panel with tabs for Claude, OpenAI, Copilot and OpenCode, each with its logo: Jane Doe's current session 48% used, resetting in 2 hours 13 minutes, the weekly limit 64% used, the Fable limit 75% used in orange, and extra usage of €12.40 of a €50.00 monthly limit.">
</picture>

- **Every limit at a glance.** Each account's limits as small bars labelled by their window (`5h`, `w`, `mo`…) that
  turn orange, then red, as a limit runs low. Percentages too, or instead, as you like; a balance or spend where there
  are no limits.
- **Compact in the menu bar.** Every account side by side in one item, by provider, or, if you prefer, an item per
  account to ⌘-drag where you like. With accounts of more than one provider, each has a thin line in its provider's
  colour down its left, terracotta for Claude.
- **As many accounts as you use.** Each signs in on its own: personal and work, side by side.
- **The full picture on click.** How much is used, when each limit resets, extra usage, and a history of how it got
  there.
- **API organisations.** What an organisation spent this month and today, and its daily costs.
- **Notifications** as a limit runs low, once per threshold and reset.

## Requirements

macOS 27 or later, on an Apple silicon Mac.

## Install

1. **Download.** Open [the latest release](https://github.com/tbgihu/tidemark/releases/latest) and, under
   **Assets**, click `Tidemark-<version>.dmg`. It goes to your Downloads folder.
2. **Open the disk image.** Double-click the downloaded file. A window opens with Tidemark and an Applications
   folder.
3. **Copy Tidemark.** Drag Tidemark onto the Applications folder in that window. Then eject the disk image: click ⏏
   next to Tidemark in the sidebar of a Finder window.
4. **Open Tidemark once.** In your Applications folder, double-click Tidemark. macOS says **“Tidemark” Not Opened**,
   as it does the first time for an app from outside the App Store that it hasn't checked itself, with **Done** and
   **Move to Trash**. Click **Done**.
5. **Allow it.** Open **System Settings › Privacy & Security** and scroll down to **Security**, where it says
   **“Tidemark” was blocked to protect your Mac.** Click **Open Anyway** and confirm with Touch ID or your password.
   macOS asks once more: click **Open Anyway**. Tidemark opens, and from now on it opens like any other app.
6. **What to expect.** Tidemark appears in the menu bar, with no Dock icon. macOS may show a notification that
   Tidemark was added to your login items: it opens at login, which you can turn off in its Settings. If macOS holds
   it for your approval, Tidemark opens a sheet that walks you through it: **Open Login Items Settings** goes to the
   right place in System Settings, and the sheet closes by itself once Tidemark is allowed. The first time you turn
   on notifications, macOS asks: click **Allow**.

If you open Tidemark straight from the disk image or your Downloads folder, it offers **Move to Applications**: it
copies itself there, checks the copy's signature and opens it.

### Verify the download (optional)

Each release has a `SHA256SUMS` file, signed with the publisher's SSH key, whose public half is in this
repository's `Support/allowed_signers`. In Terminal, in the folder holding the disk image:

```sh
base=https://github.com/tbgihu/tidemark/releases/latest/download
curl -fL -O $base/SHA256SUMS -O $base/SHA256SUMS.sig
curl -fL https://raw.githubusercontent.com/tbgihu/tidemark/main/Support/allowed_signers -o allowed_signers
ssh-keygen -Y verify -f allowed_signers -n file -s SHA256SUMS.sig \
  -I "$(ssh-keygen -Y find-principals -f allowed_signers -s SHA256SUMS.sig)" < SHA256SUMS
shasum -a 256 -c SHA256SUMS
```

It says `Good "file" signature`, then `Tidemark-<version>.dmg: OK`. Anything else: don't open it.

### Build from source

With the Xcode Command Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/tbgihu/tidemark && cd tidemark && make install
```

This builds Tidemark from source, signs it with a certificate created for this Mac only, and installs it to
`/Applications/Tidemark.app`, where a copy from the disk image goes too. An administrator account can write there
without `sudo`; on an account that can't, it installs to `~/Applications/Tidemark.app` instead and says how to have
it in `/Applications`. Keep the folder you cloned: a copy built from it updates from it.

### One copy at a time

Tidemark lives at `/Applications/Tidemark.app`, however you install it, and one kind is installed at a time: the
release from the disk image, or a build from source. Switching between them is something you choose, and it leaves
one copy, one login item, and your accounts, settings, history and pinned signing key as they were. Settings says
which kind is installed, as **Installed from a release on GitHub** or **Installed from a source build in** the
clone, next to where updates come from.

- Where a release is installed, `make install` stops, says so and installs nothing. `make install SWITCH=1` switches
  to the build from source: it replaces the release, whatever its version, and updates from the clone from then on.
- A release opened where a build from source is installed (from the disk image, or dragged into Applications) asks
  once: **Switch to Release** or **Keep Source Build**. Switch quits the build from source and takes its place, with
  its login item; Keep quits the release and moves it to the Trash, or leaves it on the disk image when it was opened
  there. The two never run together.
- `make install` replaces the copy there and any other copy (such as `Tidemark 2.app`, or one in `~/Applications`):
  each goes to the Trash with its login item, and the new one opens at login if one of them did. It never replaces a
  newer build from source with an older one: it says which copy is newer, and installs nothing. Update the clone with
  `git pull` and install again, or run `make install DOWNGRADE=1` to install it anyway.
- A copy in `~/Applications` moves to `/Applications` by itself the next time it opens or updates, and takes its
  login item with it.
- When Tidemark opens and finds another copy, the one of the kind installed is kept; between copies of one kind, the
  newest, and between copies as new, the one in `/Applications`. The other hands over its login item and goes to the
  Trash, and Tidemark says so in one sentence. A clone a copy was built from stays where it is. A copy only an
  administrator can remove is named, to drag to the Trash in Finder.

## Use

- Click Tidemark in the menu bar, then **Add Account…** and a provider, and sign in or paste a key in the sheet that
  opens. Add as many accounts as you like.
- Click an account in the menu bar to see its provider's accounts; every account of that provider lights up there.
  Once you have several providers, the panel has a tab for each: `⌘1`…`⌘9` pick one, `⌃Tab` and `⌃⇧Tab` (or `⌘⇧]`
  and `⌘⇧[`) step through them. Click again, press `Esc` or click elsewhere to close it.
- The gear in the panel opens **Settings**: reorder accounts by dragging, choose what each account shows in the menu
  bar (labels, progress bars, percentages; with neither bars nor percentages, only the panel shows it), give each
  account a menu bar item of its own, choose how often to refresh, turn on notifications, and quit Tidemark.
- Tidemark refreshes every 5 minutes by default. Faster is possible, down to 15 seconds, but providers rate-limit
  frequent polling, and Settings says so below a safe interval. When a provider asks it to slow down, Tidemark waits
  longer.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/history-dark.png">
  <img src="docs/history-light.png" width="828" alt="Two History charts for the last week, each day labelled. Left, a Claude account's 5-hour, weekly and Fable limits, each in a lane of its own and a colour of its own (blue, purple and teal), the 5-hour limit rising and resetting several times a day and the other two climbing slowly, with their latest values 45%, 26% and 35% and their peaks: 5h 49%, weekly 26%, fable 35%. Right, an API organisation's daily costs as bars, today's lighter, with a total of $167.17 and a peak of $49.39 on 7 December.">
</picture>

History is Tidemark's own record, kept from the moment you add an account, over 24 hours, a week, a month, a year
or all of it.

## Providers

- **Claude**: accounts' 5-hour (`5h`), weekly (`w(A)`) and weekly Fable (`w(F)`) limits and extra usage; Console
  organisations' costs, with an Admin API key.
- **OpenAI**: ChatGPT accounts' Codex limits (`5h`, `w`) and credits, signed in with a code; API organisations' costs,
  with an Admin API key.
- **Copilot**: monthly premium requests (`mo`), chat and code completion quotas, signed in with GitHub.
- **Cursor**: included usage this billing cycle (`mo`) and on-demand spending, signed in on cursor.com.
- **Antigravity**: each model group's 5-hour and weekly limits (`5h(G)`, `w(G)` for Gemini, `w(C)` for Claude and GPT)
  and AI credits, read through Antigravity's `agy` command line tool. If you use only the Antigravity app, install
  `agy` too and sign in once in Terminal.
- **Kiro**: the plan's credits this month (`mo`), trial credits (`tr`), bonus credits left and overage, signed in with
  AWS Builder ID, Google or GitHub.
- **xAI**: an API team's prepaid credits, spend against its monthly limit (`mo`) and daily costs, with a management
  key.
- **OpenRouter**: a key's spending limit (`day`, `w`, `mo` or `key`) and spend today, this week and this month; the
  credit balance with a management key.
- **Warp**: AI credits used until the next refresh (`mo`) and bonus credits left.
- **DeepSeek**: the account's balance in each currency.
- **Kimi**: Kimi Code's 5-hour, weekly and monthly limits (`5h`, `w`, `mo`); a Moonshot API account's balance.
- **z.ai**: the GLM Coding Plan's 5-hour and weekly limits (`5h`, `w`) and monthly MCP calls (`mcp`).
- **MiniMax**: the Coding Plan's 5-hour and weekly limits (`5h`, `w`), and any other model's windows.
- **Ollama**: Ollama Cloud's included usage (`mo`) and purchased credits.
- **OpenCode**: OpenCode Go's 5-hour, weekly and monthly limits (`5h`, `w`, `mo`), and pay-as-you-go credits: the
  balance left and the last 30 days' spend.
- **ElevenLabs**: credits used this billing period (`mo`) and the subscription's tier.

Unless noted, an account is added with the provider's API key. Costs follow each provider's billing in UTC days and
lag a few hours, so organisations refresh at most every 5 minutes. Admin and management keys carry broad rights,
though Tidemark only reads with them: use a dedicated key with an expiry, and revoke it when you no longer need it.

Each provider is a folder of its own; see [docs/providers.md](docs/providers.md) to add one.

## Updates

Tidemark updates itself, in one of three modes chosen in **Settings › Updates**: a copy installed from the disk
image from the newest GitHub release, one built from source from the clone it was built from. Settings says which,
as **Updates from signed releases on GitHub** or **Updates from signed commits of** the clone.

- **Automatically** checks every 2 hours, downloads or builds what is new and installs it at once, never during a sign-in.
- **Download Only** checks and downloads or builds the same way, then installs when you click **Restart to Update**.
- **Manually** checks only when you click **Check for Updates**.

In a clone, `make update` updates at once.

Every update is checked before any of it is used. A copy from the disk image installs a release only when it is
newer, never an older one, its `SHA256SUMS` is signed by a key of the signers file it pinned on its first update,
and the disk image matches it. A copy built from source installs only commits signed by such a key, pinned by `make
install`. Anything else is refused, and Settings says **Update not installed: not signed by a trusted key**.

## Privacy and security

Tidemark signs in on its own, in a private browser window or sign-in sheet: it never reads the credentials of other
apps or browsers. It keeps your sign-ins and admin keys in your login keychain, created and read only through Apple's
`/usr/bin/security`, so no rebuild or update ever asks for your password. The trade-off: any process running as you
can read them the same way, as with other command-line tools that keep tokens in the Keychain. While the login
keychain is locked, Tidemark waits and never asks.

It talks only to the providers of the accounts you add and, for updates, to GitHub (the newest release) or the git
remote you cloned from. It collects nothing and sends nothing anywhere else. See [SECURITY.md](SECURITY.md) for the
details and [DESIGN.md](DESIGN.md) for how it works.

For several providers, Tidemark reads the same usage endpoints as their own apps. These aren't official, documented
APIs and may change; Tidemark reads them leniently and shows only what it understands, and only values that are still
true: a limit that has reset, or data that is too old, shows no value until Tidemark has read it again.

## Uninstall

For a copy from the disk image, run in Terminal:

```sh
/Applications/Tidemark.app/Contents/Resources/scripts/uninstall.sh
```

For a copy built from source, in the clone:

```sh
make uninstall
```

removes Tidemark, any other copy of it, and everything it stored: your accounts' Keychain items, settings, history, the signing identity,
web sign-in sessions, privacy permissions, caches and logs, then this clone, to the Trash. It lists all of it and asks
you to type `uninstall` first. A clone holding work that isn't on GitHub is kept, and it says what. Tidemark's entry
in System Settings › Notifications can only be removed by hand.

Both do the same; the one inside the app has no clone to remove.

## License

[Apache License 2.0](LICENSE). Provider logos are their owners' trademarks; see
[third-party notices](THIRD-PARTY-NOTICES.md).
