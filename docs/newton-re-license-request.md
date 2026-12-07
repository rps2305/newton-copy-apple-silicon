# Draft GitHub issue for MatthiasWM/newton-re (not posted)

**Title:** License / reuse question: CIC ink codec (src/ink, docs/ink)

---

Hello, and thank you for newton-re. It is an impressive piece of work.

I am building a small open-source macOS tool that reads data from a real Newton over the Dock protocol
(MessagePad and eMate, read-only, MIT-licensed). So far it decodes NSOF, names, dates, notes and checklists.

Notes that contain handwriting come across as `ink` binaries (they start with byte `0x58`). `docs/ink/README.md`
explains the CIC format very clearly, but the repository has no LICENSE file, so I understand that all rights are
reserved by default and I do not want to port `CICDecoder.cpp`, `CICCodec.h` or `CICTables.cpp` without asking.

Questions:

1. Would you be willing to add a license to the repository, or at least to `src/ink` and `docs/ink`
   (for example MIT or BSD-2-Clause)?
2. If not for the whole repository, may I port the decoder side only (ink bits to points, read-only,
   no encoder) into an MIT-licensed Swift package, with attribution to newton-re?
3. The code books originate from the Apple ROM. Do you consider them redistributable, or would you rather I ask
   users to extract them from their own ROM or device locally?

If the answer to any of these is no, that is completely fine and I will leave ink as a placeholder.
Thanks for your time.
