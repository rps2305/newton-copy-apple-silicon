# Protocol notes (as observed on real devices)

## Keyspan USA-28X (user space)
- Cold `06cd:0102`; firmware via EZ-USB vendor request `0xA0` (CPUCS `0x7F92` hold, write records, release); then `06cd:0110`.
- Port 1: control OUT `0x05` (32-byte message: clocking/divisor, LCR `0x03` = 8N1, flow control off, rxOn, resetDataToggle),
  data IN `0x81`, data OUT `0x01`/`0x02` alternating, status IN `0x87`.
- Every IN packet starts with a port-status byte (stripped). OUT packets: byte 0 = 0, then up to 63 data bytes.
- Use continuous async reads; synchronous polling lost bytes.
- Message layout from the InnoSys header (BSD-style) and public driver tables; code written independently.

## MNP over serial
- Frame: `SYN DLE STX` body `DLE ETX` CRC16-LE over body+ETX; `DLE` doubled inside the body.
- Receiver (go-back-N): acknowledge only the frame whose sequence equals the expected one; a frame ahead of the expected number (an earlier
  frame was lost) is neither delivered nor acknowledged, so the Newton resends from the gap; a duplicate behind is re-acknowledged only.
  Acknowledging a frame after a gap makes the Newton believe the lost frame arrived (observed: link closed by the Newton 18 s later).
- The Newton starts: LR. We answer with an LR echoing its parameters, then it sends LA; data are LT frames
  (`[2,4,seq]+data`), acknowledged with LA (`[3,5,seq,credit]`). **Sequence numbers start at 1.** Max info length 256.

## Dock (`newtdock` + 4-char command + length (BE) + payload, padded to 4)
Handshake: `rtdk` → `dock` → `name` → `dinf` → `ninf` → `wicn` → `dres` → `stim` → `pass` → `dsnc` (desktop in control).
- Password step: DES-ECB (CommonCrypto) of the Newton key (bytes 4–12 of `ninf`) with the fixed Dock key; `stim` once.
- Error -28022 = bad password.
- Reading: `gsto` → `stor`; `ssto` (echo the store frame) → `dres`; `gets` → `soup`; `ssou` → `dres`; `snds` → `entr`… → `bsdn`;
  end with `opdn`, `disc`.
- The `stor` reply is large (~25 KB here) because the card slot's name is padded to ~13 KB; at 38400 baud it takes ~8–15 s.
  Selecting a store with no card returned -10021 and the Newton then dropped the link; the card slot is skipped by default.

## NSOF (version 2)
Types: 0 immediate, 1 char, 2 unichar, 3 binary, 4 array, 5 plain array, 6 frame, 7 symbol, 8 string (UTF-16BE), 9 precedent,
10 nil, 11 small rect (4 raw bytes, counted as a precedent), 12 large binary (compressed store object; kept raw, layout below).
Non-immediate objects are numbered as precedents in order. Many text fields are binaries whose class equals the field type,
holding NUL-terminated UTF-16BE.

## Data conventions seen in Names, Calendar, To Do List, Notes
- Time = minutes since 1904-01-01, wall clock, no time zone. Checked: untouched sample cards carry 1996-07-08 12:00.
- Notes (`paperroll`): `data` = paragraphs (`text`), `poly` shapes, `ink` items; or `topics` = outline lines (`text`, `level`,
  optional `mtgDone`: nil = unchecked, true = checked).
- `poly` `points` (observed, validated against `viewBounds`): big-endian Int16 `[1, count, (y,x)×count]`.
- `_uniqueID` is unique per store only.
- Remote call `cgfn` (symbol `Time`, empty args) is answered with `cres` error -48006 on the tested Newtons, so the clock
  cannot be read this way. The app compares the newest entry `_modTime` with the Mac clock instead (lower bound).
- Ink (`ink`, first byte `0x58`) is compressed handwriting; not decoded (see ROADMAP).

## Clock: what is and is not documented (checked 2026-12-06 against NewtonKit, MIT)
- There is **no documented Dock command that sets the Newton's clock**. `stme` (desktop → Newton) carries the *last sync time*
  in minutes; NewtonKit has it only as commented-out code. `time` (Newton → desktop) is the Newton's current time, which NewtonKit's
  comments say the Newton sends in reply to `stme`. Neither is implemented here: `stme` would store something on the Newton, so it is
  not read-only, and the reply was never verified on hardware.
- NewtonKit quotes NCX: the Newton counts seconds since 1993 in a 30-bit signed integer, which overflows in 2010; the Fix2010 patch
  rebases it on 16-year blocks (1993, 2009, 2025). An unpatched Newton therefore cannot hold 2010+; observed: setting 2026 fell back to 1992.
  Stored `_modTime` values are minutes since 1904 and are unaffected. Use the "years behind" offset in Settings.

## Package install (write; CLI only)
After the handshake and `dsnc`: `rins` (empty) -> `dres 0`; `lpkg` with the raw package bytes (padded to 4) -> `dres` (0 = installed); `opdn`.
Verified on a MessagePad (type 0x10003000) with an 8,356-byte package: both replies 0. A 60,184-byte system patch (patch 712000) transferred
completely (222 frames, no resend) but was answered `dres -10021` (`Communications problem (message timed out)`); nothing changed on the Newton.
Cause and fix: the sender ignored the Newton's MNP credit dropping to 0 — see [PATCH-712000.md](PATCH-712000.md).
MNP sender: window of 8 unacknowledged frames, cumulative acknowledgements, go-back-N resend after 3 s of silence (needed for large `lpkg`).
A Newton left in an earlier Dock session only sends `helo` keep-alives with old sequence numbers and no new LR; close Dock and start Connect again before a write.

## Hardware info in the `name` packet (verified 2026-12-06)
The info block is 72 bytes = 18 big-endian words: newtonID, manufacturer, machineType, ROMVersion, ROMStage, RAMSize, screenHeight, screenWidth,
patchVersion, NOSVersion, storeSignature, screenResolutionV/H, screenDepth, systemFlags, serial (2 words), one more word.
Checked against the Newton's own "Newton Gestalt" screen (photographed by the user) on a MessagePad 2000: machineType 268447744 (0x10003000),
ROMStage 32768, ROMVersion 131074 (0x20002), RAMSize 933888, screen 320×480, resolution 100/100, depth 4, patchVersion 1: all identical to the decoded packet.
That screen also shows ROMversionstring "2.1 (717260)", which is not in the `name` packet. Machine type names come from NewtonKit:
0x10003000 = MessagePad 2000, 0x10004000 = eMate.

## Type 12 (large binary) layout (measured 2026-12-06, 21 `Packages` entries)
`0x0C`, class symbol, compressed byte (1), length L (4 BE), K (4 BE, = length of the compressor name such as `TLZStoreDecompressor`), then L+K+8 more bytes;
the next object (a string tag `0x08`) follows. The payload is not decompressed. The `Packages` soup frame is `{pkgRef, packageName, _tagList, _uniqueID, _modTime}`;
`AutoEntry`/`FormEntry` frames in the same soup carry the same `packageName` without package data.
