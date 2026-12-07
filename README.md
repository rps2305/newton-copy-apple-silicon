# NewtonBridge

Read your Apple Newton (MessagePad / eMate, Newton OS 2.x) from a modern Apple Silicon Mac, over a serial
USB adapter. Read-only by design.

**Status (2026-12-06):** working on real hardware (eMate 300, Newton OS 2.1, and a second Newton) through a
Keyspan USA-28X, port 1, 38400 baud, 8N1. Nothing in this project reports simulated traffic as hardware traffic;
the automated tests use frames captured from a real Newton and a scripted Newton, and say so.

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
| Package install (**writes**) | CLI `install` verified with a small package and system patch 712000; app button **Install package…** (needs a complete full backup from the last 7 days) verified on hardware (Blunt, confirmed by reading the Packages soup) |
| **New note…** (**writes**): add a plain-text note | verified on hardware: the note is there on a later read (editing on the Newton and restart not yet confirmed) |
| **Import vCard…** (**writes**, Contacts screen): add one contact | verified on hardware: the contact shows on the Newton (sorting, labels, editing and restart not yet confirmed) |
| **Edit…** (**writes**): change contacts, events, to-dos, typed notes and write back | verified on hardware (contact edit and new note sent together in one connection); calendar, to-do and note edits not yet; internal store only |
| **Import .ics…**, **New to-do…** (**writes**) | **not yet run on hardware**; single timed events; to-dos only on a day without any |
| Deleting entries, restore, set date/time | **not implemented** |

Every entry is first saved byte-for-byte as `.nsof` under
`~/Library/Application Support/NewtonBridge/Backups/<timestamp>/<soup>/entry-NNNN.nsof`, so nothing is lost when a
decoder is incomplete.

## Safety

- Reading and backup are read-only. There are two writes: **New note…** (on the Notes screen; adds one note; needs a recent full backup of that Newton) and installing a package, with the app's **Install package…** (confirmation plus recent full backup of that Newton) or the CLI `install` command (`--yes-install --backup-done`).
- Read-only: only `gsto`, `ssto`, `gets`, `ssou`, `snds` queries are used, plus the handshake and `opdn`/`disc`.
  No add/delete/empty commands exist in the code (`DockExplorer`).
- Packets are validated (CRC-16, framing, lengths); bad frames are dropped and logged.
- No SIP or system-security changes. The adapter is driven in user space with libusb.

## Layout

- `Sources/NewtonCore` – CRC, MNP framing and link, Dock protocol, DES password step, NSOF decoder/encoder, explorer, exporters, models. No hardware access.
- `Sources/KeyspanTransport` – libusb user-space driver for the Keyspan USA-28X (macOS has no driver for it).
- `Sources/newtonbridge` – command-line tool.
- `Sources/NewtonBridgeApp` – SwiftUI app.
- `Tests/NewtonCoreTests`, `Tests/NewtonBridgeAppTests` – 45 core + 20 app-layer tests.
- `tools/` – the C proof-of-concept programs used for first bring-up.
- `docs/` – [INSTALL](docs/INSTALL.md), [ARCHITECTURE](docs/ARCHITECTURE.md), [PROTOCOL](docs/PROTOCOL.md), [HARDWARE-REPORT](docs/HARDWARE-REPORT.md).

## Quick start

```bash
brew install libusb
swift build
swift test
./scripts/make-app.sh        # builds dist/NewtonBridge.app (ad-hoc signed)
open dist/NewtonBridge.app
```

On the Newton: **Extras › Dock › Serial › Connect**, then press **Read from Newton** in the app.
Details and troubleshooting: [docs/INSTALL.md](docs/INSTALL.md).

### Command line

```bash
.build/debug/newtonbridge devices
.build/debug/newtonbridge load-firmware firmware/usa28x.fw      # once per plug-in
.build/debug/newtonbridge dock --log session.log
.build/debug/newtonbridge soups
.build/debug/newtonbridge dump Internal Names,Calendar --out export/
.build/debug/newtonbridge convert <dir> vcard|ics|md|notes|csv|json [--out file]
.build/debug/newtonbridge scan-baud [--seconds 12 --rates 38400]    # passive, sends nothing
.build/debug/newtonbridge replay <session.log>                  # offline analysis of a captured log
```

### App options for testing without a Newton

`--load-backup <folder>` loads a previous read from disk, `--screen <Dashboard|Contacts|Calendar|Tasks|Notes|Checklists|…>`
opens a screen, `--auto-read` / `--auto-quick-read` start reading immediately.

## Licences

See [THIRD-PARTY.md](THIRD-PARTY.md). The adapter firmware is GPL and is **not** bundled.
