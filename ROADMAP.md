# Roadmap

## Next
1. **Ink** – handwriting in notes. Needs the CIC codec; the only detailed description (newton-re) has no licence yet
   (see `docs/newton-re-license-request.md`). Until then ink is kept as raw bytes and shown as a marker.
2. **NewtWorks / type-12 binaries** – compressed with `TLZStoreCompander`; format undocumented here.
3. **More soups** – Newton Works, Calls, Cities, Prefs, etc.; list and raw export at least.
4. **Faster serial** – 57600/115200 baud selection verified per device.
5. **Device information** – model/OS/ROM version (only owner, Dock version and stores are shown now).

## Later (each needs explicit user approval and a backup first)
- Package listing and install.
- Backup (already stored as raw NSOF) and **restore**.
- Writing to the Newton, including setting date and time. Researched 2026-12-06: no documented Dock command sets the clock (see docs/PROTOCOL.md);
  setting it needs a verified method, explicit approval and a backup.
- Package install: in the app and CLI; the app button still needs a hardware run. Removing packages: not planned.

## Distribution
- `scripts/sign-notarize.sh` signs (inside-out, hardened runtime) and builds the DMG; notarization runs when `NOTARY_PROFILE` is set. Signed once with the Developer ID of Twence BV at the owner's request (app and DMG verified; Gatekeeper says "Unnotarized Developer ID"). Still open: notarization (needs notarytool credentials stored by the owner), Xcode project.
- Bundling libusb is done; the GPL firmware needs a licensing decision before it can ship.
- App tests for the SwiftUI layer.
