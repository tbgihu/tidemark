# Tidemark design

How Tidemark reads, keeps and shows usage. The [README](README.md) is the guide to using it;
[SECURITY.md](SECURITY.md) lists what it reads and where it sends it, and [docs/providers.md](docs/providers.md) each
provider's details.

## The parts

- `Sources/Core`: the logic without a window, tested in `Tests/`.
- `Sources/Providers`: one folder per provider. A provider is a descriptor (`Provider`) with its ways to sign in
  (`Login`), each of which turns a credential into a `Snapshot`. Nothing else knows a provider by name.
- `Sources/App`: AppKit. `Model` owns the accounts and the one scheduler; the menu bar, the panel and Settings only show
  it.

## Snapshots

A snapshot is what a provider reported at one moment: meters (a limit, as a share used), money, a plan and who the
account is. A refresh replaces it whole, so a meter the provider no longer reports is no longer shown. Snapshots are
saved, so the menu bar has values the moment Tidemark opens.

## Refreshing

One scheduler staggers every account. An account is due one interval after its last attempt, or 2 to 10 seconds after
one of its limits resets, whichever comes first. A failed or refused request waits longer each time, and a provider's
`Retry-After` wins over both.

## Only what is still true

- A meter whose reset time has passed shows no value until it is read again.
- Data that missed a refresh is faded. Data older than two intervals, and at least ten minutes, is not shown.
- A response is read leniently: what Tidemark doesn't understand is left out, never guessed.

## Credentials

Each login has one Keychain item, created, read and deleted only by Apple's `/usr/bin/security`. Tidemark has no Apple
team, so an item made the usual way would belong to one exact build, and every update would ask for your password. The
cost is that any process of yours can read it the same way, which [SECURITY.md](SECURITY.md) explains.

A secret never appears on a command line: it reaches `security` through a pipe. That tool silently cuts long lines, so a
long value is split over several items behind a checksum, and every write is read back.

## History

One file per account, in records of 8 bytes: the time, up to three meters and a spare byte. It keeps every sample for 48
hours, the highest of each 5 minutes for 30 days and the highest of each hour after that, about 150 KB for a year. A torn
last record is skipped.

An organisation's costs are kept apart, in cents per UTC day over one unbroken range of days.

## Notifications

Each threshold notifies once per reset window, and only the highest when several are crossed at once: 75, 90 and 98 % for
a short window, and also 50 % for a day or longer.
