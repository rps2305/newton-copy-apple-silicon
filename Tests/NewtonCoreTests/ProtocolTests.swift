import XCTest
@testable import NewtonCore

private func hex(_ s: String) -> Data {
    let c = Array(s.filter { !$0.isWhitespace })
    return Data(stride(from: 0, to: c.count, by: 2).map { UInt8(String(c[$0...$0 + 1]), radix: 16)! })
}

/// Fixtures are bytes captured from a real Apple eMate 300 on 2026-12-06 (38400 8N1).
enum Capture {
    static let linkRequestFrame = hex("161002 26010201060100000000ff0201020301080402400008010309010 10e04030400fac506010400 00e100 1003 b9bf")
    static let linkResponseFrame = hex("161002 17010201060100000000ff02010203010804024000080103 1003 f04b")
    static let linkAckFrame = hex("161002 03050008 1003 030d")
    static let rtdkTransferFrame = hex("161002 020401 6e657774646f636b72 74646b 00000004 00000009 1003 b489")
}

final class ProtocolTests: XCTestCase {
    func testCRCMatchesCapturedFrame() {
        let body = [UInt8](Capture.linkRequestFrame.dropFirst(3).dropLast(4))
        XCTAssertEqual(CRC16.update(CRC16.checksum(body), 0x03), 0xBFB9)
    }

    func testDecodesCapturedFramesAcrossArbitraryChunking() {
        var dec = MNPFrameDecoder()
        var frames: [[UInt8]] = []
        let stream = Capture.linkRequestFrame + Capture.linkAckFrame + Capture.rtdkTransferFrame
        for chunk in stride(from: 0, to: stream.count, by: 7) {
            for o in dec.push(stream[chunk..<min(chunk + 7, stream.count)]) {
                guard case .frame(let f) = o else { return XCTFail("bad CRC") }
                frames.append(f)
            }
        }
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(MNPPacket(body: frames[1]), .linkAcknowledgement(sequence: 0, credit: 8))
    }

    func testCorruptedFrameIsReported() {
        var bad = [UInt8](Capture.linkAckFrame); bad[bad.count - 1] ^= 0xff
        var dec = MNPFrameDecoder()
        XCTAssertEqual(dec.push(Data(bad)).count, 1)
        if case .badChecksum = dec.push(Data(bad)).first {} else { XCTFail() }
    }

    func testLinkRequestResponseMatchesRealCapture() throws {
        var dec = MNPFrameDecoder()
        guard case .frame(let body)? = dec.push(Capture.linkRequestFrame).first,
              case .linkRequest(let req)? = MNPPacket(body: body) else { return XCTFail() }
        XCTAssertEqual(req.maxOutstanding, 8)
        XCTAssertTrue(req.fixedFieldFrames)
        let out = MNPLink().handle(.linkRequest(req)).outgoing
        XCTAssertEqual(out, [Capture.linkResponseFrame])
    }

    func testDockPacketRoundTripAndRtdk() {
        var dec = MNPFrameDecoder()
        guard case .frame(let body)? = dec.push(Capture.rtdkTransferFrame).first,
              case .linkTransfer(let seq, let data)? = MNPPacket(body: body) else { return XCTFail() }
        XCTAssertEqual(seq, 1)
        var asm = DockPacketAssembler()
        let pk = asm.push(data)
        XCTAssertEqual(pk, [DockPacket(command: .requestToDock, payload: Data([0, 0, 0, 9]))])
        XCTAssertEqual(pk[0].encoded(), data)
    }

    func testDESVectorFromRealSession() {
        XCTAssertEqual(DockCrypto.encrypt(block: hex("ffc0d14dffab5bc0")), hex("204e53780006461c"))
        // The Newton's own `pass` was DES(desktop key) with the same key:
        XCTAssertEqual(DockCrypto.encrypt(block: hex("6423ef02fbcdc5a5")), hex("cb97b5f9e9108c5b"))
    }

    func testNewtonNameParsing() {
        var payload = Data([0, 0, 0, 8]) + Data(repeating: 0xAA, count: 8)
        for u in "Test Owner".utf16 { payload.append(UInt8(u >> 8)); payload.append(UInt8(u & 0xff)) }
        payload += Data([0, 0])
        XCTAssertEqual(NewtonName(payload: payload)?.ownerName, "Test Owner")
    }

    /// Scripted Newton against the sans-IO session: full handshake without hardware.
    /// (Mock traffic only – this proves protocol logic, NOT communication with a device.)
    func testFullHandshakeAgainstScriptedNewton() {
        let session = DockSession()
        var seq: UInt8 = 1
        func lt(_ p: DockPacket) -> Data {
            defer { seq += 1 }
            return MNPFrame.encode(body: MNPPacket.linkTransfer(sequence: seq, data: p.encoded()).encodedBody()!)
        }
        var sentCommands: [String] = []
        func feed(_ d: Data) -> DockSession.Output {
            let o = session.receive(d)
            var dec = MNPFrameDecoder(); var asm = DockPacketAssembler()
            for f in o.toSend { for case .frame(let b) in dec.push(f) {
                if case .linkTransfer(_, let data)? = MNPPacket(body: b) { sentCommands += asm.push(data).map { $0.command.code } } } }
            return o
        }
        _ = feed(Capture.linkRequestFrame)
        XCTAssertTrue(feed(Capture.linkAckFrame).events.contains(.linkEstablished))
        _ = feed(lt(DockPacket(command: .requestToDock, payload: Data([0, 0, 0, 9]))))
        let nameBody = Data([0, 0, 0, 4, 1, 2, 3, 4, 0, 0x41, 0, 0])
        _ = feed(lt(DockPacket(command: .newtonName, payload: nameBody)))
        let key = hex("ffc0d14dffab5bc0")
        _ = feed(lt(DockPacket(command: .newtonInfo, payload: Data([0, 0, 0, 10]) + key)))
        _ = feed(lt(DockPacket(command: .result, payload: Data(count: 4))))
        _ = feed(lt(DockPacket(command: .result, payload: Data(count: 4))))   // duplicate must not re-send stim
        let done = feed(lt(DockPacket(command: .password, payload: hex("cb97b5f9e9108c5b"))))
        XCTAssertEqual(sentCommands, ["dock", "dinf", "wicn", "stim", "pass"])
        XCTAssertTrue(done.events.contains(.handshakeComplete(owner: "A")))
        XCTAssertTrue(session.isReady)
    }

    func testNSOFDecodesFrameWithStringAndInt() throws {
        // version 2, frame {name: "Hi", n: 7}  (7 encoded as immediate 7<<2 = 28)
        let data = Data([2, 6, 2, 7, 4] + Array("name".utf8) + [7, 1] + Array("n".utf8)
                         + [8, 6, 0, 0x48, 0, 0x69, 0, 0] + [0, 28])
        let v = try NSOFDecoder.decode(data)
        XCTAssertEqual(v["name"], .string("Hi"))
        XCTAssertEqual(v["n"], .int(7))
    }

    func testNSOFEncoderRoundTripIncludingSmallRectPrecedent() throws {
        let v = NSOFValue.frame([("name", .string("Internal")), ("signature", .int(27599024)), ("neg", .int(-5)), ("none", .null)])
        XCTAssertEqual(try NSOFDecoder.decode(NSOFEncoder.encode(v)), v)
        // frame {a: smallRect, b: symbol "x", c: precedent->symbol "x"}; the rect occupies a precedent slot:
        // precedents: 0 frame, 1 sym a, 2 sym b, 3 sym c, 4 rect, 5 sym x -> reference index 5
        let data = Data([2, 6, 3, 7, 1, 0x61, 7, 1, 0x62, 7, 1, 0x63, 11, 1, 2, 3, 4, 7, 1, 0x78, 9, 5])
        let r = try NSOFDecoder.decode(data)
        XCTAssertEqual(r["a"], .binary(Data([1, 2, 3, 4]), classSymbol: "smallRect"))
        XCTAssertEqual(r["c"], .symbol("x"))
    }

    func testNotesParagraphsAndOutline() throws {
        let para = NSOFValue.frame([("class", .symbol("paperroll")), ("title", .string("Quiz")), ("_uniqueID", .int(7)),
            ("data", .array([.frame([("text", .string("Eerste\rTweede\r"))])], classSymbol: nil))])
        let n1 = try XCTUnwrap(NewtonNote(para))
        XCTAssertEqual(n1.title, "Quiz"); XCTAssertEqual(n1.body, "Eerste\nTweede")
        let outline = NSOFValue.frame([("title", .string("Lijst")), ("topics", .array([
            .frame([("text", .string("Boven")), ("level", .int(1))]),
            .frame([("text", .string("Onder")), ("level", .int(2))])], classSymbol: nil))])
        let n2 = try XCTUnwrap(NewtonNote(outline))
        XCTAssertEqual(n2.paragraphs, ["- Boven", "  - Onder"])
        XCTAssertTrue(Exporters.notesMarkdown([para]).contains("## Quiz"))
    }

    func testNoteShapeFromRealEllipse() throws {
        let b64 = "AAEAGQAYAKkAEgCmAAwAngAHAJAAAwB/AAEAagAAAFQAAQA+AAMAKgAHABkADAALABIAAwAYAAAAHgADACQACwApABkALQAqAC8APgAwAFQALwBqAC0AfwApAJAAJACeAB4ApgAYAKk="
        let bounds = NSOFValue.frame([("bottom", .int(62)), ("left", .int(253)), ("right", .int(422)), ("top", .int(14))])
        let item = NSOFValue.frame([("points", .binary(Data(base64Encoded: b64)!, classSymbol: nil)), ("viewBounds", bounds)])
        let sh = try XCTUnwrap(NoteShape(item))
        XCTAssertEqual(sh.points.count, 25)
        XCTAssertEqual(sh.points.map { $0.x }.max(), 169)       // width == right-left
        XCTAssertEqual(sh.points.map { $0.y }.max(), 48)        // height == bottom-top
        XCTAssertNil(NoteShape(.frame([("points", .binary(Data([0, 2, 0, 1]), classSymbol: nil)), ("viewBounds", bounds)])))
    }

    func testChecklistLines() throws {
        let note = NSOFValue.frame([("title", .string("T")), ("topics", .array([
            .frame([("text", .string("open")), ("level", .int(1)), ("mtgDone", .null)]),
            .frame([("text", .string("done")), ("level", .int(1)), ("mtgDone", .bool(true))]),
            .frame([("text", .string("plain")), ("level", .int(2))])], classSymbol: nil))])
        let n = try XCTUnwrap(NewtonNote(note))
        XCTAssertEqual(n.lines.map { $0.done }, [false, true, nil])
        XCTAssertEqual(n.paragraphs, ["- [ ] open", "- [x] done", "  - plain"])
        XCTAssertEqual(n.checklistItems.count, 2)
    }
}
