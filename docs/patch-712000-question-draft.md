# DRAFT – not sent. Question to the author of patch 712000 (40hz.org)

Subject: Patch 712000 – error -10021 when installing via the Dock `lpkg` command on a MessagePad 2000/2100 (US ROM 717260)

Hello,

I am trying to install Patch 712000 on a MessagePad with ROM "2.1 (717260)" and would like to check two things before I try again.

**1. Is this Newton a supported model?**
The Newton Gestalt screen shows: machineType 268447744 (0x10003000), ROMStage 32768, ROMVersion 131074, RAMSize 933888,
screen 320 x 480, patchVersion 1, ROMversionstring "2.1 (717260)". [Owner: please state here whether the case label says MP2000 or MP2100.]
The web page for patch 712000 says "US MessagePad 2000 and 2100", while the README inside Patch-712000.zip says
"only works on the US MessagePad 2100". Which one is current?

**2. What does error -10021 mean for this package?**
I install packages with my own Dock implementation (MNP link, then `rins`, then `lpkg` with the raw package bytes, as in NewtonKit's DockPackageLayer).
- `Y2010 Diagnostic.pkg` (8,356 bytes) installed fine this way: `rins` -> `dres 0`, `lpkg` -> `dres 0`.
- `Patch.pkg` (60,184 bytes, from Patch-712000.zip, SHA-256 f21414d1f9202cb24c1167f3f70e1b8cccf6f620f6b9819da3453554891015af):
  `rins` -> `dres 0`, the whole package was transferred without retransmissions, then `lpkg` -> `dres -10021`.
  The Newton did not ask for a restart and nothing else changed.
- Preparation: backup made, PC card removed, no Fix2010 / older Y2010 patch visible in Extras. [Owner: confirm whether applications were frozen.]

Questions:
- What does -10021 mean here (not enough free memory, wrong store, patch already present, something else)?
- Does the patch need a different install route than a normal package (for example a specific Dock session type, or an installer that sets something first)?
- Is there anything on the Newton I should check or clear first?

I have not retried and will not send anything else to the Newton until I know.

Thank you,
[name]
