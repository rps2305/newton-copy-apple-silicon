# Changelog

## 2026-12-07

- **Queue, then send**: edits and new notes, contacts, events and to-dos are saved and shown in the app at once (`pending.json`), then written together at one connection with **Send to Newton** in the sidebar. Unconfirmed items are not resent by themselves. Verified on hardware: an edited contact and a new note were written in one session.
- The app keeps the data of the last read (`NewtonBridge/Current/`) and shows it at start; written edits update it. Backups are not rewritten. **Wipe app data…** (Settings) clears that copy only.
- **Edit and write back** (`rete`, compare, `cent`, `rete` check) for contacts, calendar events, to-dos and unstyled typed notes in the internal store; refused if the Newton's copy differs or cannot be re-encoded faithfully. The NSOF encoder now keeps array classes and small rects.
- **Import .ics…** (Calendar) and **New to-do…** (Tasks). None of this has run on hardware yet.
- **Import vCard…** on the Contacts screen (writes): adds one chosen contact to the internal Names soup. The NSOF encoder now keeps a binary object's class (needed for phone types). Verified on hardware: the owner saw the contact on the Newton.
- **New note…** moved to the Notes screen and **Install package…** to the Storage screen.
- **New note…** (writes to the Newton): adds one plain-text note to the internal Notes soup (`ssou`, `adde` → `adid`). Needs the same recent full backup as install. Never changes or deletes entries. Verified on hardware: the owner found the note on a later read.
- Install check tightened: a backup's age counts from when it was started, and one with a skipped store does not qualify. Continue backup sets old partial files aside when a soup turns out empty.
- Review fixes: install no longer waits forever if the Newton only sends keep-alives; Continue backup refuses a backup without a serial number; an incomplete full backup is no longer reported as "Read complete".
- **Export all…** on a loaded backup with several stores writes one folder per store, and now includes NewtWorks databases as CSV.
- **Install package…** in the app (writes to the Newton): checks the package header, requires a complete full backup of the connected Newton (matched by serial number) from the last 7 days, and asks to confirm. No removal. Verified on hardware: Blunt installed and found in the internal Packages soup, filed under Extensions.
- **Documents screen**: lists NewtWorks documents; databases are shown as a table and exported to CSV. Paper text, spreadsheet cells and drawings are not decoded.
- Normal reads now save card entries in `store-<name>/`, like a full backup, instead of mixing them with the internal store. Older mixed folders are not changed.
- **Card data in loaded backups**: a picker on the Dashboard shows the internal store, a card, or the card's `BACKUP_` copies.
- **Full backup** (Dashboard button, read-only): reads every soup of every store, keeps non-internal stores in `store-<name>/`, carries on after a failed soup, and writes `backup-report.json` (saved, failed, not read, skipped stores). The stall limit now also resets while a large entry is still arriving. "Load backup…" shows the report but only lists the internal store. First hardware run (MessagePad, 20 MB card): all 30 internal soups and 18 card soups saved, then the Newton closed the link (MNP reason 130) after about 8.5 minutes and showed a not-enough-memory connection error; 32 card soups not saved. The report listed them correctly.
- **Continue backup**: reads only the missing soups into the same folder (same Newton only, checked by serial number); `BACKUP_…` soups are read last; an interrupted attempt is moved to `interrupted/`. Not verified on hardware.
- **Complete full backup verified** on the MessagePad with its 20 MB card: 80 soups, 522 entries, report matches the files on disk.
- **Patch 712000 installed** on the MessagePad (machine type 0x10003000) with `newtonbridge install` (`dres 0`), after the 6 Dec attempt failed with -10021 because of the send-side MNP bug. The owner reports that the author confirmed it for this Newton, and that the Newton shows 712000 afterwards. The Dock `name` packet's patchVersion field stays 1, so it does not show the patch level; reported RAM went from 933,888 to 925,696.

## 0.1.0 – 2026-12-06 (first working release, unsigned)

Verified against a real eMate 300 and a second Newton, via Keyspan USA-28X port 1 at 38400 baud.

### Added
- User-space driver for the Keyspan USA-28X (cold PID 0x0102 → firmware load → warm PID 0x0110), async RX.
- MNP link (V.42 Annex A) in the responder role; Dock handshake including the DES password step.
- Store, soup and entry reading (read-only), NSOF decoder/encoder.
- Exporters: vCard, iCalendar, Markdown (to-dos, notes, checklists), CSV, JSON.
- CLI (`newtonbridge`) and SwiftUI app: Dashboard, Connection, Device, Storage, Contacts, Calendar, Tasks, Notes, Checklists, Diagnostics, Settings.
- Notes: text blocks, outlines with indent levels, check boxes, drawn `poly` shapes.
- Optional PC-card slot reading (Settings).
- "Load backup…" and `--load-backup`/`--screen` launch options.
- Checklists screen (check boxes from outline notes) and Markdown export.
- **Quick read** (contacts, calendar, to-dos only; ~7 s measured) and per-soup read toggles in Settings; read duration shown on the Dashboard.
- `newtonbridge scan-baud`: passive listener that reports which baud rate yields valid MNP frames. Measured on a real Newton at Connect: only 38400 gave valid frames (57600/115200 none).
- Search in Calendar, Tasks and Notes; **Export all…** (vCard, CSV, iCalendar, Markdown for to-dos, notes, checklists) into one folder.
- `scripts/make-dmg.sh` builds `dist/NewtonBridge.dmg` (unsigned, not notarized, no firmware inside).
- **Clock check (read-only, automatic after every read)**: compares the newest `_modTime` on the Newton with the Mac clock (Device Information, Dashboard, session log). It is only a lower bound unless an item was just created on the Newton. The Newton clock cannot be read directly: the Dock call `cgfn Time()` is rejected (error -48006; `newtonbridge clock`). Setting the clock is not implemented.
- **Clock check refinements**: per-soup "Latest created" lines (highest `_uniqueID`, i.e. the item you just made), and a Settings option "Newton clock is set N years behind this Mac" (0–40) used only for the comparison. Verified live on an eMate 300: after setting the clock by hand, a new item carried 6 Dec 1993 21:29 against Mac 21:31 (offset 33).
- **Optional raw save of other soups** (Settings › Other soups, full read only): Calls, Cities, Prefs, Library, OutBox, SpellWorks etc. from the internal store as raw NSOF. Packages (apps/extensions), System, caches and the card are skipped. Storage screen shows the saved count per soup. Verified live: full read incl. these soups in 199 s, 0 bad frames.
- **Device hardware** (Device Information): model, machine type, ROM/patch (raw), RAM, screen and serial decoded from the `name` packet; checked against the Newton's own Gestalt screen on a MessagePad 2000. Machine type 0x10003000 is labelled "MessagePad 2000 / 2100" because NewtonKit names it only "MessagePad 2000".
- Backups now include `device-info.json` (the raw 72-byte info block); "Load backup…" shows the Hardware section again. Checked in the app against a real Newton's data.
- **Package install (WRITES, CLI only)**: `newtonbridge install <file.pkg> --yes-install --backup-done [--require-machine-type 0x…]`. Refuses without the flags, validates the package header, checks the machine type before sending anything. Uses `rins` then `lpkg` as in NewtonKit. The app's read path never uses it. Verified on hardware with the 8 KB "Y2010 Diagnostic.pkg" (installed, result 0).
- **MNP send window and resend** (go-back-N, window 8, resend after 3 s without acknowledgement), needed for large writes; reads unaffected (quick read re-checked live: 17 s, 0 bad frames).
- **Signing**: `scripts/sign-notarize.sh` (hardened runtime, libusb signed first, no --deep; ad-hoc mode without hardened runtime, because library validation makes an ad-hoc hardened app crash at launch). 9 more tests for the app's model layer (34 in total; also fixed a double count of undecodable entries in soups the app does not decode).

- **Dashboard cleaned up**: header shows "Backup on disk" vs. "Newton of …" with the model, one "About this app" box replaces the Safety/Not-implemented boxes, last read shows a short folder button.

- **Installed-package list**: the NSOF decoder now reads type-12 (compressed large binary) objects structurally (class, flag, length L, K, then L+K+8 bytes; verified on 21 real Packages entries, all end on the next string tag) and keeps them raw. A backup's `Packages` folder now decodes completely (21 packages: Newton Internet Enabler, NIE modules, EnRoute, newtWorks, …) and Storage shows names and sizes. Names only, nothing decompressed. The backup used predates the Y2010 Diagnostic install, so it lists no patches.

### Fixed during bring-up (see docs/PROTOCOL.md)
- **MNP receiver acknowledged frames after a gap.** A frame with a bad checksum was dropped, but the next frame was acknowledged, so the Newton never resent the lost one and closed the link ~18 s later (seen at 445 s of a long read). The receiver now only acknowledges frames in sequence, ignores frames ahead of a gap and re-acknowledges duplicates. Test: scripted Newton replaying this case (not hardware).
- The read deadline was a fixed 240 s after connecting; it is now a 90 s stall limit reset on every received packet.
- Wrong warm PID assumption; MNP sequence numbers must start at 1; the password reply must encrypt the Newton key from `ninf`, and `stim` must be sent once.
- Lost RX bytes with synchronous reads → continuous async transfers.
- The card-slot store frame is ~13 KB; selecting an empty slot made the Newton drop the link → skipped by default.
- Newton times are wall-clock minutes without a time zone; the UI no longer shifts them to local time.
- `_uniqueID` repeats between stores; list ids are made unique.
- Checklist boxes use `mtgDone` = nil (unchecked) / true (checked).
- The app finds the adapter firmware in Application Support when launched from Finder.

### Known limitations
- The Newton clock cannot be set from the Mac (no documented Dock command; `cgfn Time()` is rejected). Set it on the Newton (Extras › Settings › Date & Time). The tested Newton, without the Fix2010 patch, cannot hold years after 2009: 2026 fell back to 1992, and a new item was stamped 1993.
- Ink strokes and NewtWorks (type-12 compressed binaries) are not decoded.
- Baud rates above 38400 are offered but the tested Newtons only answer at 38400 in Dock › Connect.
- No Xcode project, Developer-ID signing or notarization yet (the DMG is unsigned: right-click › Open).
