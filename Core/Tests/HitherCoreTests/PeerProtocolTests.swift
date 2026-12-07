import Foundation
import Testing
@testable import HitherCore

struct LinkCodeTests {
    @Test func randomCodesAreValidAndDistinct() {
        var seen = Set<String>()
        for _ in 0..<500 {
            let code = LinkCode.random()
            #expect(code.value.count == 16)
            #expect(code.value.allSatisfy { LinkCode.alphabet.contains($0) })
            seen.insert(code.value)
        }
        #expect(seen.count == 500)
    }

    @Test func displaysInGroupsAndParsesWhatPeopleType() {
        let code = LinkCode("ABCD-EFGH-JKMN-PQRS")!
        #expect(code.description == "ABCD-EFGH-JKMN-PQRS")
        #expect(LinkCode("abcd efgh jkmn pqrs") == code)
        #expect(LinkCode("abcdefghjkmnpqrs") == code)
        // Easily confused letters map to the digits they look like.
        #expect(LinkCode("OOOO-IIII-LLLL-0000")?.value == "0000111111110000")
    }

    @Test(arguments: ["", "ABCD", "ABCD-EFGH-JKMN-PQR", "ABCD-EFGH-JKMN-PQRST", "ABCD-EFGH-JKMN-PQRU", "ABCD_EFGH_JKMN_PQRS"])
    func rejectsBadCodes(typed: String) {
        #expect(LinkCode(typed) == nil)
    }
}

struct LinkKeyTests {
    let code = LinkCode("ABCD-EFGH-JKMN-PQRS")!

    @Test func bothMacsDeriveTheSameKeyAndIDs() {
        let a = LinkKey(code: code), b = LinkKey(code: LinkCode("abcd efgh jkmn pqrs")!)
        #expect(a == b)
        #expect(a.secret.count == 32)
        #expect(a.linkID == b.linkID)
        #expect(a.linkID.count == 12)
        #expect(a.serviceUUID == b.serviceUUID)
    }

    @Test func differentCodesGiveUnrelatedKeys() {
        let a = LinkKey(code: code), b = LinkKey(code: LinkCode("ABCD-EFGH-JKMN-PQRT")!)
        #expect(a.secret != b.secret)
        #expect(a.linkID != b.linkID)
        #expect(a.serviceUUID != b.serviceUUID)
    }

    @Test func serviceUUIDLooksLikeVersion4() {
        let s = LinkKey(code: code).serviceUUID.uuidString
        let chars = Array(s)
        #expect(chars[14] == "4")
        #expect("89AB".contains(chars[19]))
    }

    @Test func linkIDDoesNotRevealTheSecret() {
        let key = LinkKey(code: code)
        let hex = key.secret.map { String(format: "%02x", $0) }.joined()
        #expect(!hex.contains(key.linkID))
    }
}

struct PeerSignerTests {
    let signer = PeerSigner(key: LinkKey(code: LinkCode("ABCD-EFGH-JKMN-PQRS")!))
    let stranger = PeerSigner(key: LinkKey(code: LinkCode("ZZZZ-EFGH-JKMN-PQRS")!))

    @Test func requestRoundTrips() throws {
        let req = PeerRequest(op: .release, devices: [keyboard.address], from: "Air", ts: 100)
        let data = try signer.seal(req)
        #expect(try signer.openRequest(data) == req)
        #expect(try signer.openRequest(data + Data("\n".utf8)) == req)
    }

    @Test func responseMustAnswerThatRequest() throws {
        let req = PeerRequest(op: .status, from: "Air", ts: 100)
        let res = PeerResponse(re: req.id, ok: true, from: "Work", ts: 101, held: [keyboard.address])
        #expect(try signer.openResponse(signer.seal(res), to: req) == res)
        let other = PeerRequest(op: .status, from: "Air", ts: 100)
        #expect(throws: PeerWireError.mismatchedReply) { try signer.openResponse(signer.seal(res), to: other) }
    }

    @Test func strangersCannotSign() throws {
        let req = PeerRequest(op: .release, devices: [keyboard.address], from: "Mallory", ts: 100)
        #expect(throws: PeerWireError.badSignature) { try signer.openRequest(stranger.seal(req)) }
    }

    @Test func tamperingIsCaught() throws {
        let req = PeerRequest(op: .status, from: "Air", ts: 100)
        var text = String(decoding: try signer.seal(req), as: UTF8.self)
        // Re-encode a different body under the old signature.
        let forged = try JSONEncoder().encode(PeerRequest(op: .release, devices: [keyboard.address], from: "Air", ts: 100, id: req.id))
        let envelope = try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: String]
        text = String(decoding: try JSONSerialization.data(withJSONObject: ["b": forged.base64EncodedString(), "m": envelope["m"]!]), as: UTF8.self)
        #expect(throws: PeerWireError.badSignature) { try signer.openRequest(Data(text.utf8)) }
    }

    @Test func aResponseCannotBePassedOffAsARequest() throws {
        let res = PeerResponse(re: "x", ok: true, from: "Work", ts: 1)
        #expect(throws: (any Error).self) { try signer.openRequest(signer.seal(res)) }
    }

    @Test func garbageIsMalformed() {
        #expect(throws: PeerWireError.malformed) { try signer.openRequest(Data("hello".utf8)) }
        #expect(throws: PeerWireError.malformed) { try signer.openRequest(Data()) }
    }
}

struct ReplayGuardTests {
    @Test func acceptsFreshRequestsOnce() throws {
        var guardian = ReplayGuard(window: 120)
        let req = PeerRequest(op: .release, from: "W", ts: 1000)
        try guardian.check(req, now: 1001)
        #expect(throws: PeerWireError.replayed) { try guardian.check(req, now: 1002) }
    }

    @Test func refusesRequestsOutsideTheWindow() {
        var guardian = ReplayGuard(window: 120)
        #expect(throws: PeerWireError.stale) { try guardian.check(PeerRequest(op: .release, from: "W", ts: 1000), now: 1200) }
        #expect(throws: PeerWireError.stale) { try guardian.check(PeerRequest(op: .release, from: "W", ts: 1300), now: 1000) }
    }

    @Test func forgetsOldIDsSoMemoryStaysSmall() throws {
        var guardian = ReplayGuard(window: 10)
        for i in 0..<50 { try guardian.check(PeerRequest(op: .status, from: "W", ts: Double(i * 10)), now: Double(i * 10)) }
        #expect(guardian.rememberedCount < 5)
    }
}
