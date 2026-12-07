# Third-party material
- **usa28x.fw** (firmware, `firmware/`): from linux-firmware, GPL-2.0-or-later (WHENCE). Loaded onto the user's own adapter; do not bundle in a distributed app without resolving the licence.
- **Keyspan USA-26 message format / endpoint map**: InnoSys `usa26msg.h` (BSD-style licence, copyright 1998-2000 InnoSys Incorporated) and public Linux `keyspan.c` tables, used as specification; code written independently.
- **NewtonKit** (turbolent, MIT) and **zdcl** (ekoeppen, MIT): consulted for MNP/dock handshake details (DES key, desktop-info payload).
- **newton-connection / NCX** (Newton Research, no licence stated): `DockProtocol.h` and the add-entry call were *read* for the command codes `adde`/`adid`, `rete`, `cent` and their order. No code or text from it is used.
- **libusb** (LGPL-2.1): dynamically linked via Homebrew.
- **newton-re** (MatthiasWM/newton-re, no licence stated): `docs/ink/README.md` was *read* to learn that Newton ink is compressed in the CIC format. No code, tables or text from it are used in this project. A licence request is drafted in `docs/newton-re-license-request.md`; until it is answered, ink stays undecoded.
- **App icon** (`assets/`): provided by the project owner.
