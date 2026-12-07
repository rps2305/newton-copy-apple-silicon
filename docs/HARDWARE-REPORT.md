# NewtonBridge – Hardware compatibility report (Phase 1)

Date: 2026-12-06 · Host: Apple Silicon (arm64), macOS 27.2.1, Xcode 27.2, Swift 6.4.2

## Measured facts (this machine)

| Item | Result |
|---|---|
| Keyspan on USB bus | **Yes** – `IOUSBHostDevice`, full speed, vendor `0x06CD` (Keyspan), product `0x0102`, bcdDevice `0x8001` |
| Serial nodes | **None.** Only `/dev/{cu,tty}.Bluetooth-Incoming-Port` and `debug-console` |
| System extensions | 0 installed (`systemextensionsctl list`) |
| Keyspan kext/dext | None loaded or present on disk |
| Generic USB serial | Only Apple `driverkit.serial` framework; no class driver matches this device |
| libusb | 1.0.30 installed (Homebrew, arm64) |

## Interpretation

Product ID `0x0102` is, per the Linux `keyspan` driver tables, the USA-28X in its
**pre-firmware ("cold") state**. The device is an EZ-USB (8051) part with no
firmware in ROM; the host must download firmware, after which it re-enumerates
(PID `0x0110`, confirmed on this machine) and exposes its two UART ports through bulk endpoints.
macOS has never shipped a driver for this, and Keyspan's legacy kext does not
load on Apple Silicon. Hence: **no serial ports, as observed.**
This is an inference from public driver tables and still has to be confirmed by
the firmware load.

## Options

1. **User-space driver via libusb (no kernel/SIP changes).** Load firmware
   (EZ-USB vendor request `0xA0`), then implement the USA-28X control/bulk
   protocol in the app. Needs the Keyspan firmware image (not on this Mac) and
   the protocol from the Linux driver (GPL – reimplementing from the spec vs.
   copying code has licensing consequences for the app). Highest effort and
   risk; works for this exact adapter.
2. **DriverKit dext.** Same protocol work, plus Apple entitlements and a
   developer-signed dext. Heavier than option 1.
3. **Replace the adapter (recommended for reliability).** An FTDI or
   Prolific-chipset USB-RS232 adapter works with macOS built-in/vendor drivers
   and appears as `/dev/cu.usbserial-*`. The Newton also needs a Newton-pinout
   MiniDIN-8 cable (Apple Newton Serial Cable / Mac printer-style
   cable with correct handshake pins); the adapter must be RS-232, not TTL.
4. Develop everything above the transport (protocol, NSOF, UI) now with a mock
   transport; it is transport-agnostic.

## Safety

No system settings were changed; SIP untouched. No Newton traffic has happened,
so **nothing has been verified against the eMate yet.**

## Update: firmware load (tools/keyspan_load.c)

`usa28x.fw` (linux-firmware, GPL-2.0-or-later, SHA-256 947fbe18…14ddf) was loaded
into adapter RAM via libusb. Result: the device re-enumerated from `06cd:0102`
to **`06cd:0110`**, and still exposes **no** `/dev/cu.*` node (no macOS driver).
Next: inspect the warm device's configuration/endpoints with libusb and
implement the Keyspan port protocol in user space. Replugging returns it to `0102`.
