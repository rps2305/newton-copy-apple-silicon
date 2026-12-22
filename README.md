<p align="center">
  <img src="assets/logo.png" width="180" alt="NewtonBridge logo">
</p>

<h1 align="center">NewtonBridge</h1>

<p align="center">
  Read your Apple Newton (MessagePad / eMate, Newton OS 2.x) from a modern Apple Silicon Mac over a serial USB adapter.
  Backup-first, read-only by design, with optional queued writes.
</p>

<p align="center">
  <a href="Package.swift"><img src="https://img.shields.io/badge/Swift-5.9-orange" alt="Swift 5.9"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-blue" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Newton%20OS-2.x-purple" alt="Newton OS 2.x">
  <img src="https://img.shields.io/badge/status-hardware%20verified-brightgreen" alt="Hardware verified">
  <a href="THIRD-PARTY.md"><img src="https://img.shields.io/badge/licence-see%20THIRD--PARTY.md-lightgrey" alt="Licence details"></a>
</p>

**Status (2026-12-06):** working on real hardware (eMate 300, Newton OS 2.1, and a second Newton) through a
Keyspan USA-28X, port 1, 38400 baud, 8N1. Nothing in this project reports simulated traffic as hardware traffic;
the automated tests use frames captured from a real Newton and a scripted Newton, and say so.

## Highlights

- **Read-only first.** Every read and full backup leaves your Newton untouched; every entry is saved byte-for-byte as `.nsof` before decoding, so nothing is lost when a decoder is incomplete.
- **Full backup with a report.** All soups of all stores, including card soups, plus `backup-report.json` listing saved, failed, not-read and skipped stores.
- **Useful exports.** vCard 3.0, CSV, iCalendar, Markdown (to-dos, notes, checklists), JSON, and a NewtWorks database table/CSV.
- **Local, queued writes.** New notes, contacts, events, to-dos and edits are saved locally and shown in the app immediately, then sent together in one connection. Internal store only; nothing is deleted.
- **Two interfaces.** A SwiftUI app for everyday use and a `newtonbridge` CLI for scripting, diagnostics and offline log replay.
- **No kernel driver.** The Keyspan USA-28X is driven from user space with libusb; no SIP or system-security changes.

## Requirements

- Apple Silicon Mac, macOS 13 or later, and Xcode command-line tools (Swift 5.9+).
- Homebrew `libusb`: `brew install libusb`.
- Keyspan USA-28X USB–serial adapter (tested on port 1) and a Newton serial cable (MiniDIN-8 to DB-9, RS-232).
- The adapter firmware `usa28x.fw` (GPL, from linux-firmware). It is **not bundled** with this project.

## Install

```bash
brew install libusb
git clone <your fork or this repository>
cd newton
swift build
swift test
./scripts/make-app.sh        # builds dist/NewtonBridge.app (bundles libusb, ad-hoc signed)
open dist/NewtonBridge.app
```

Copy `usa28x.fw` to `~/Library/Application Support/NewtonBridge/` (or keep it in `firmware/usa28x.fw` relative to the
working directory). The app looks in Settings → Adapter firmware first.

To build a DMG instead, run `./scripts/make-dmg.sh` (`dist/NewtonBridge.dmg`, unsigned, no firmware inside). See
[docs/INSTALL.md](docs/INSTALL.md) for signing, notarization and full troubleshooting.

## Using the app

1. Plug in the adapter. macOS shows no serial port for it — that is expected; the app loads the firmware itself.
2. On the Newton: **Extras › Dock › Serial › Connect** (not Auto, not Modem).
3. Press **Read from Newton** (or **Quick read** / **Full backup** on the Dashboard). A read takes about 20–90 s.
4. Find raw backups in `~/Library/Application Support/NewtonBridge/Backups/<timestamp>/<soup>/` and the last session log in `~/Library/Application Support/NewtonBridge/last-session.log`.

**Testing without hardware:** `--load-backup <folder>` loads a previous read from disk,
`--screen <Dashboard|Contacts|Calendar|Tasks|Notes|Checklists|…>` opens a screen, and `--auto-read` /
`--auto-quick-read` start reading immediately.

## What it reads

| Data | Status |
|---|---|
| Owner name, Dock protocol version, stores, soup names | works |
| Contacts (Names soup) → vCard 3.0, CSV | works |
| Calendar → iCalendar | works (times shown as stored; the Newton has no time zone) |
| To Do List → Markdown | works |
| Notes: text, outlines, checkbox lists → Markdown | works |
| Checklists (outline lines with check boxes) | works (own screen + Markdown export) |
| Note shapes (`poly`: ellipses etc.) | drawn in the app |
| Note handwriting (`ink`) | **not decoded** – kept in the backup, shown as a marker (see ROADMAP) |
| NewtWorks databases → table, CSV | works from a backup; checked against nearly empty databases only |
| NewtWorks paper text, spreadsheet cells, drawings / large binaries (type 12, compressed) | **not decoded** – listed by title, raw bytes kept (installed-package names shown in Storage) |
| PC card slot | optional (Settings), off by default – see Troubleshooting |
| Clock check (latest created item vs Mac clock, automatic per read, optional year offset) | works, indirect; needs a freshly made item |
| Other soups (Calls, Cities, Prefs, …) | optional raw save in Settings, not decoded |
| Device model/ROM/RAM (Device Information) | works (verified against the Newton's Gestalt screen) |
| Full backup: every soup, including Packages and System, with a report (`backup-report.json`) | verified on hardware: 30 internal and 50 card soups; the Newton can run out of memory partway (Continue backup not verified on hardware); card only if enabled in Settings; no restore |
| Package install (**writes**) | CLI `install` verified with a small package and system patch 712000 (see [PATCH-712000.md](docs/PATCH-712000.md) for the `-10021` MNP flow-control cause and fix); app button **Install package…** (needs a complete full backup from the last 7 days) verified on hardware (Blunt, confirmed by reading the Packages soup) |
| **New note…** (**writes**): add a plain-text note | verified on hardware: the note is there on a later read (editing on the Newton and restart not yet confirmed) |
| **Import vCard…** (**writes**, Contacts screen): add one contact | verified on hardware: the contact shows on the Newton (sorting, labels, editing and restart not yet confirmed) |
| **Edit…** (**writes**): change contacts, events, to-dos, typed notes and write back | verified on hardware (contact edit and new note sent together in one connection); calendar, to-do and note edits not yet; internal store only |
| **Import .ics…**, **New to-do…** (**writes**) | **not yet run on hardware**; single timed events; to-dos only on a day without any |
| Deleting entries, restore, set date/time | **not implemented** |

Every entry is first saved byte-for-byte as `.nsof` under
`~/Library/Application Support/NewtonBridge/Backups/<timestamp>/<soup>/entry-NNNN.nsof`, so nothing is lost when a
decoder is incomplete.

## Safety and writing to your Newton

- **Reading and backup are read-only.** The read-only explorer (`DockExplorer`) uses only `gsto`, `ssto`, `gets`, `ssou`, `snds` queries, plus the handshake and `opdn`/`disc`. No add/delete/empty commands exist there.
- **Writes are deliberate and queued locally.** New notes, contacts, events, to-dos and edits are stored in the app (`pending.json`) and shown immediately, then sent together at one connection with **Send to Newton** in the sidebar. Unconfirmed items are not resent on their own. The Newton's data is kept on your Mac; written edits update that local copy, never the saved backups. See [CLAUDE.md](CLAUDE.md) for product conventions.
- **Backup first.** Writes require a recent complete full backup of the connected Newton (matched by serial number, from the last 7 days) and explicit confirmation in the app; CLI `install` requires `--yes-install --backup-done`. Only the internal store is written; there is no deletion or restore.
- **Hardware verification is explicit.** Actions are marked above as verified or not yet run on real hardware; see [CHANGELOG.md](CHANGELOG.md) for the exact test notes.
- Packets are validated (CRC-16, framing, lengths); bad frames are dropped and logged.
- No SIP or system-security changes. The adapter is driven in user space with libusb.

## Command line

```bash
.build/debug/newtonbridge devices
.build/debug/newtonbridge load-firmware firmware/usa28x.fw      # once per plug-in
.build/debug/newtonbridge dock --log session.log
.build/debug/newtonbridge soups
.build/debug/newtonbridge dump Internal Names,Calendar --out export/
.build/debug/newtonbridge clock                                  # read-only clock comparison
.build/debug/newtonbridge convert <dir> vcard|ics|md|notes|csv|json [--out file]
.build/debug/newtonbridge scan-baud [--seconds 12 --rates 38400]    # passive, sends nothing
.build/debug/newtonbridge replay <session.log>                  # offline analysis of a captured log
.build/debug/newtonbridge install <file.pkg> --yes-install --backup-done   # WRITES to the Newton
```

## Layout

- `Sources/NewtonCore` – CRC, MNP framing and link, Dock protocol, DES password step, NSOF decoder/encoder, explorer, exporters, models. No hardware access.
- `Sources/KeyspanTransport` – libusb user-space driver for the Keyspan USA-28X (macOS has no driver for it).
- `Sources/newtonbridge` – command-line tool.
- `Sources/NewtonBridgeApp` – SwiftUI app.
- `Tests/NewtonCoreTests`, `Tests/NewtonBridgeAppTests` – 45 core + 20 app-layer tests.
- `tools/` – the C proof-of-concept programs used for first bring-up.
- `scripts/` – app bundle, DMG and signing/notarization scripts.
- `docs/` – guides and hardware notes (see below).

## Development and tests

```bash
swift build
swift test
```

Unit tests cover protocol framing, NSOF encoding/decoding, exporters, the local change queue and the app's model layer; they use frames captured from a real Newton and a scripted Newton rather than pretending to be hardware traffic. SwiftUI views are checked by screenshots. `newtonbridge replay <session.log>` analyses a captured session offline.

## Documentation

- [Install and troubleshooting](docs/INSTALL.md) – requirements, firmware, DMG, signing, common problems
- [Architecture](docs/ARCHITECTURE.md) – how the pieces fit together
- [Protocol](docs/PROTOCOL.md) – MNP, Dock and NSOF notes
- [Hardware report](docs/HARDWARE-REPORT.md) – findings from real Newton hardware
- [Notarization](docs/NOTARIZE.md) – signing and distribution notes
- [Patch 712000 / Y2010](docs/PATCH-712000.md) – model support, `-10021` cause and verified install steps
- [Changelog](CHANGELOG.md) – release history and hardware verification details
- [Roadmap](ROADMAP.md) – planned work, including ink decoding
- [Third-party material](THIRD-PARTY.md) – attributions and licensing constraints

## Contributing

Issues and pull requests are welcome. When reporting a hardware problem, include the Newton model and OS version, adapter/port/baud rate, and the session log (check it for personal data first). Please keep simulated and captured-hardware results clearly distinguished.

## Licences

See [THIRD-PARTY.md](THIRD-PARTY.md). The adapter firmware is GPL and is **not** bundled. There is no top-level project licence file yet; check the third-party notes before redistributing.
