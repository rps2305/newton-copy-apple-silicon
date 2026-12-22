# Install and troubleshooting

## Requirements
- Apple Silicon Mac, macOS 13 or later, Xcode command-line tools (Swift).
- Homebrew `libusb` (`brew install libusb`).
- Keyspan USA-28X USB-serial adapter (tested, port 1) and a Newton serial cable (MiniDIN-8 to the adapter's DB-9, RS-232).
- The adapter firmware `usa28x.fw` (GPL, from the linux-firmware project). It is not bundled.

## Install
```bash
swift build && swift test
./scripts/make-app.sh                  # dist/NewtonBridge.app, bundles libusb, ad-hoc signed
mkdir -p ~/Library/Application\ Support/NewtonBridge
cp firmware/usa28x.fw ~/Library/Application\ Support/NewtonBridge/
open dist/NewtonBridge.app
```
The app looks for the firmware in Settings → Adapter firmware, then `firmware/usa28x.fw` (relative to the working
directory), then `~/Library/Application Support/NewtonBridge/usa28x.fw`.

### Or from the DMG
`./scripts/make-dmg.sh` creates `dist/NewtonBridge.dmg`. Drag the app to Applications and open it with right-click › Open the first
time (unsigned). Still copy `usa28x.fw` to Application Support yourself; it is GPL and not in the DMG.

### Signing and notarization
```bash
SIGN_IDENTITY="Developer ID Application: <name> (<TEAMID>)" ./scripts/sign-notarize.sh        # sign + DMG, not notarized
xcrun notarytool store-credentials <profile> --apple-id <id> --team-id <TEAMID>               # once; asks for an app-specific password
SIGN_IDENTITY="…" NOTARY_PROFILE=<profile> ./scripts/sign-notarize.sh                         # sign, DMG, notarize, staple
```
`SIGN_IDENTITY=-` makes an ad-hoc local build (no hardened runtime; cannot be notarized).

## Use
1. Plug in the adapter. macOS shows no serial port for it; that is expected (no driver exists). It appears as `06cd:0102`
   (no firmware). The app loads the firmware itself and the adapter re-enumerates as `06cd:0110`.
2. On the Newton: **Extras › Dock › Serial › Connect** (not Auto, not Modem).
3. In the app press **Read from Newton**. The status line shows progress; a read takes about 20–90 s.
4. Raw backups: `~/Library/Application Support/NewtonBridge/Backups/<timestamp>/`. Session log:
   `~/Library/Application Support/NewtonBridge/last-session.log`.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| "No Keyspan adapter found" | Unplug and replug the adapter; wait a few seconds. After a crash or a forced quit the adapter can be gone from the bus. `newtonbridge devices` shows what libusb sees. |
| "The adapter needs its firmware" | `usa28x.fw` not found; copy it to Application Support (see Install). |
| Stays at "Waiting for Newton" | Dock must be on **Serial › Connect**. The Newton starts the link; the app only answers. Cable on adapter port 1. |
| Read stops after listing stores, "The Newton closed the connection" | Seen when selecting an empty card slot (its store frame is ~13 KB and takes ~8 s at 38400). Keep **Also read the PC card slot** off unless a card is inserted. If it still happens, press Connect again. |
| No `stor` for ~10 s after `gsto` | Normal: the store list is ~25 KB. Do not resend. |
| "Password not accepted" (error -28022) | A Dock password is set on the Newton; password entry is not supported in the UI yet. |
| Appointments not found on the Newton | The Date Book opens at the Newton's own clock. Navigate to the appointment's date. Times in the app are as stored, without time zone. |
| Names/notes missing | A PC card may hold them: enable the card-slot option with a card inserted. |
| Notes with drawings look incomplete | Shapes are drawn, handwriting (ink) is not decoded yet; originals are in the backup. |
| Clock check says days or years off | The Newton clock is wrong or set to an old year. Newton OS 2.x without the Fix2010 patch cannot hold years after 2009 (2026 falls back to 1992/1993). Set date and time on the Newton, create a new item, read again, and use Settings › Clock check › "years behind" (for 1993: 33). The app never sets the clock. |
| Link closed by the Newton after ~10 s, "serial port already in use" on the Newton | A previous Dock session is still open on the Newton. Close Dock, open Connect again, wait ~10 s, then start the read. |
| `newtonbridge install` waits, then "link closed (reason 128)" | The Newton is still in an earlier Dock session (only `helo` keep-alives arrive). Close Dock and open Connect again, then rerun. Nothing was sent. |
| Package install fails with `-10021` | Newton OS "Communications problem (message timed out)" — check MNP credit/flow control in the sender on large `lpkg` transfers; on an MP2000 also freeze applications and remove cards to free RAM. Details and captured packet logs: [PATCH-712000.md](PATCH-712000.md). |
| Newton reboots or hangs | Not caused by the app's reads in testing, but if it happens, reconnect and read again; nothing is written to the Newton. |

## Uninstall
Delete `dist/NewtonBridge.app` and `~/Library/Application Support/NewtonBridge/` (this also deletes your backups).
