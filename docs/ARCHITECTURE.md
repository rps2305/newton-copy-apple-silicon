# Architecture

```
SwiftUI app / CLI
   │  events, callbacks
SessionRunner (background thread)  ── ProcessInfo activity (no App Nap)
   │
DockExplorer      goals: listSoups, dumpSoups (read-only commands only)
DockSession       handshake state machine; builds/decodes Dock packets
MNPLink           MNP framing, sequence numbers, acks
Transport         protocol (write/read)
   ├── KeyspanTransport (libusb, user space)   ← real hardware
   └── MockTransport / scripted Newton          ← tests only, never shown as hardware
```

## Principles
- **Sans-IO core.** `DockSession`, `MNPLink` and `DockExplorer` take bytes in and return bytes/events out. They never touch USB, so they are tested with frames captured from a real Newton.
- **Raw first.** Every received entry is written unchanged as `.nsof` before any decoding.
- **Read-only.** Only query commands are constructed; no add/delete/empty commands exist.
- **Honest labels.** Undecodable data (ink, type-12 binaries) is kept and marked, never guessed.

## Modules
- `CRC16`, `MNPFrame`, `MNPPacket`, `MNPLink` – link layer (responder role).
- `Dock`, `DockSession`, `DockCrypto` – `newtdock` commands, handshake, DES password step.
- `NSOF`, `NSOFEncoder` – object format decoder/encoder (precedents, small rects).
- `NewtonModels`, `Exporters` – Contact, CalendarItem, TodoItem, NewtonNote (text, outline lines, check boxes, shapes), vCard/ICS/Markdown/CSV/JSON.
- `KeyspanTransport` – firmware parser/loader, USA-26 style control message, async bulk reads (status byte stripped), 63-byte writes.
- `NewtonBridgeApp` – `AppModel` (@MainActor state), `SessionRunner`, views.

## Tests
13 XCTest cases: CRC against a capture, chunked decoding, bad CRC, LR response equal to the real capture, `rtdk` packet,
DES vectors, name parsing, scripted-Newton handshake, NSOF decoding, encoder round trip, notes, note shapes, checklists.
App-layer (SwiftUI) tests do not exist yet.
