# Changelog

All notable changes to Tidemark are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Tidemark uses
[Semantic Versioning](https://semver.org/).

## 0.1.0 - 2026-12-20

### Added

- Usage limits and spend in the menu bar for Claude, OpenAI, Copilot, Cursor, Antigravity, Kiro, xAI, OpenRouter,
  Warp, DeepSeek, Kimi, z.ai, MiniMax, Ollama, OpenCode and ElevenLabs: every account side by side in one item, or an
  item per account.
- Per account: labels, progress bars and percentages in the menu bar, each optional; a thin line in the provider's
  colour once more than one provider is set up.
- A Liquid Glass panel with a tab per provider, keyboard shortcuts to switch tabs, and every account of the shown
  provider highlighted in the menu bar.
- History of limits and daily costs over 24 hours, a week, a month, a year or all of it.
- API organisations' costs with an admin or management key.
- Notifications as limits run low.
- Independent sign-in per account, credentials in the login keychain.
- Self-updates, automatically, download only or manually.
- `make uninstall`, which removes Tidemark, everything it stored and then the clone, after listing it all.
- A disk image for each release, to drag to Applications, with a `SHA256SUMS` file signed with the publisher's SSH
  key. A copy installed from it updates itself from GitHub releases, in place, and never to an older version.
- One place for Tidemark, `/Applications/Tidemark.app`, for the disk image and `make install` alike (in
  `~/Applications` only where an account can't write to `/Applications`), where no copy is replaced with an older one
  unasked; a copy in `~/Applications` moves there by itself; opened from the disk image, Tidemark offers Move to
  Applications. One copy is kept, with one login item, and your data stays.
- One kind installed at a time, the release or a build from source, recorded with the app and shown in Settings as
  **Installed from**. `make install` replaces a release only with `make install SWITCH=1`, and a release opened over
  a build from source asks once, **Switch to Release** or **Keep Source Build**
  ([One copy at a time](https://github.com/tbgihu/tidemark#one-copy-at-a-time)).
- A guided sheet for permissions given in System Settings, such as approving the login item or turning
  notifications back on: step by step, a button to the exact pane, Tidemark's icon to drag into the list, and it
  closes by itself once the permission is given.
- Warning and error text that reads at WCAG AA contrast in light and dark mode.
- Updates install only what the publisher signed, checked against keys pinned at install: a release's checksums for
  a copy from the disk image, every new commit for one built from source. Anything else is refused with "Update not
  installed: not signed by a trusted key".
