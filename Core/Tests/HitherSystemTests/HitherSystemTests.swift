import Foundation
import HitherCore
import Testing
@testable import HitherSystem

final class Silent: EventLog, @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.withLock { _lines } }
    func log(_ message: String) { lock.withLock { _lines.append(message) } }
}

/// Two real LAN transports talking over loopback. Bonjour isn't needed:
/// each dials the other's remembered address, as on a network that drops
/// Bonjour. (Loopback needs no Local Network permission.)
@MainActor
struct LANLoopbackTests {
    static func pair(portA: UInt16, portB: UInt16) -> (LANTransport, LANTransport, UserDefaults, UserDefaults) {
        let da = UserDefaults(suiteName: "hither.test.a.\(portA)")!, db = UserDefaults(suiteName: "hither.test.b.\(portB)")!
        da.set("127.0.0.1 \(portB)", forKey: "lan.lastPartnerAddress")
        db.set("127.0.0.1 \(portA)", forKey: "lan.lastPartnerAddress")
        let a = LANTransport(instanceID: "aaaa", log: Silent(), defaults: da, port: portA)
        let b = LANTransport(instanceID: "bbbb", log: Silent(), defaults: db, port: portB)
        return (a, b, da, db)
    }

    @Test func exchangesOneLineEachWay() async throws {
        let (a, b, _, _) = Self.pair(portA: 52811, portB: 52812)
        b.onRequest = { data in Data("pong:".utf8) + data }
        a.start(linkID: "testlink0001", serviceUUID: UUID())
        b.start(linkID: "testlink0001", serviceUUID: UUID())
        defer { a.stop(); b.stop() }
        try await Task.sleep(for: .milliseconds(500))
        let reply = await a.exchange(Data("ping".utf8), timeout: 3)
        #expect(reply.map { String(decoding: $0, as: UTF8.self) } == "pong:ping")
    }

    @Test func noListenerMeansNoAnswerQuickly() async {
        let (a, _, _, _) = Self.pair(portA: 52813, portB: 52814)
        a.start(linkID: "testlink0002", serviceUUID: UUID())
        defer { a.stop() }
        let started = Date()
        let reply = await a.exchange(Data("ping".utf8), timeout: 2)
        #expect(reply == nil)
        #expect(Date().timeIntervalSince(started) < 4)
    }

    @Test func linksSignAndCheckEndToEnd() async throws {
        let (ta, tb, _, _) = Self.pair(portA: 52815, portB: 52816)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let code = LinkCode.random()
        let la = PeerLink(myName: "Air", instanceID: "aaaa", transports: [ta], store: LinkStore(directory: dir.appendingPathComponent("a")), log: Silent())
        let lb = PeerLink(myName: "Work", instanceID: "bbbb", transports: [tb], store: LinkStore(directory: dir.appendingPathComponent("b")), log: Silent())
        var asked: [PeerRequest] = []
        lb.onRequest = { req in
            asked.append(req)
            return PeerResponse(re: req.id, ok: true, from: "Work", ts: Date().timeIntervalSince1970, held: [], released: req.devices)
        }
        la.link(with: code)
        lb.link(with: code)
        defer { la.stop(); lb.stop(); try? FileManager.default.removeItem(at: dir) }
        try await Task.sleep(for: .milliseconds(500))

        let result = await la.send(.release, devices: ["aa-bb-cc-dd-ee-01"], known: nil, timeout: 3)
        guard case let .reply(response, via) = result else { Issue.record("no reply"); return }
        #expect(via == .network)
        #expect(response.released == ["aa-bb-cc-dd-ee-01"])
        #expect(asked.map(\.op) == [.release])
        #expect(la.peerName == "Work")
        #expect(lb.peerName == "Air")

        // A Mac with a different code is ignored.
        lb.link(with: LinkCode.random())
        try await Task.sleep(for: .milliseconds(500))
        let stranger = await la.send(.release, devices: ["aa-bb-cc-dd-ee-01"], known: nil, timeout: 2)
        #expect(stranger == .unreachable)
        #expect(asked.count == 1)
    }

    @Test func aTriedCodeIsSavedOnlyOnceTheOtherMacAnswers() async throws {
        let (ta, tb, _, _) = Self.pair(portA: 52819, portB: 52820)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storeA = LinkStore(directory: dir.appendingPathComponent("a"))
        let storeB = LinkStore(directory: dir.appendingPathComponent("b"))
        let la = PeerLink(myName: "Air", instanceID: "aaaa", transports: [ta], store: storeA, log: Silent())
        let lb = PeerLink(myName: "Work", instanceID: "bbbb", transports: [tb], store: storeB, log: Silent())
        lb.onRequest = { req in PeerResponse(re: req.id, ok: true, from: "Work", ts: Date().timeIntervalSince1970) }
        var linkedA: [String] = [], linkedB: [String] = []
        la.onLinked = { linkedA.append($0) }
        lb.onLinked = { linkedB.append($0) }
        defer { la.stop(); lb.stop(); try? FileManager.default.removeItem(at: dir) }

        // Showing a code and giving up saves nothing.
        lb.tryCode(LinkCode.random())
        #expect(lb.isTrying && lb.isLinked)
        lb.cancelTrying()
        #expect(!lb.isLinked && !lb.isTrying && storeB.load() == nil)

        // Shown on one, typed on the other: both save it when they hear each other.
        let code = LinkCode.random()
        lb.tryCode(code)
        la.tryCode(code)
        // B's listener restarts on the same fixed port and may first hit
        // "address in use"; it retries within half a second.
        var answered = false
        for _ in 0..<3 where !answered {
            if case .reply = await la.send(.hello, devices: [], known: nil, timeout: 2) { answered = true }
        }
        guard answered else { Issue.record("no reply"); return }
        #expect(!la.isTrying && !lb.isTrying)
        #expect(linkedA == ["Work"] && linkedB == ["Air"])
        #expect(storeA.load()?.secret == LinkKey(code: code).secret)
        #expect(storeB.load()?.peerName == "Air")

        // Trying another code and cancelling goes back to the saved link.
        lb.tryCode(LinkCode.random())
        lb.cancelTrying()
        #expect(lb.key == LinkKey(code: code) && lb.peerName == "Air")
    }

    @Test func retriesAFailedListenerQuicklyAtFirst() {
        #expect(LANTransport.restartDelay(afterFailures: 1) == .milliseconds(500))
        #expect(LANTransport.restartDelay(afterFailures: 5) == .milliseconds(500))
        #expect(LANTransport.restartDelay(afterFailures: 6) == .seconds(10))
    }

    @Test func aMacIgnoresItsOwnRequests() async throws {
        let (ta, tb, _, _) = Self.pair(portA: 52817, portB: 52818)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let code = LinkCode.random()
        // Same instance ID on both ends: as if a Mac heard its own advert.
        let la = PeerLink(myName: "Air", instanceID: "same", transports: [ta], store: LinkStore(directory: dir.appendingPathComponent("a")), log: Silent())
        let lb = PeerLink(myName: "Air", instanceID: "same", transports: [tb], store: LinkStore(directory: dir.appendingPathComponent("b")), log: Silent())
        var asked = 0
        lb.onRequest = { req in asked += 1; return PeerResponse(re: req.id, ok: true, from: "Air", ts: 0) }
        la.link(with: code)
        lb.link(with: code)
        defer { la.stop(); lb.stop(); try? FileManager.default.removeItem(at: dir) }
        try await Task.sleep(for: .milliseconds(500))
        #expect(await la.send(.release, devices: [], known: nil, timeout: 2) == .unreachable)
        #expect(asked == 0)
    }
}

struct LinkStoreTests {
    @Test func savesPrivatelyAndForgets() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LinkStore(directory: dir)
        #expect(store.load() == nil)
        let stored = LinkStore.Stored(secret: Data(repeating: 7, count: 32), peerName: "Work")
        try store.save(stored)
        #expect(store.load() == stored)
        let perms = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
        try store.save(nil)
        #expect(store.load() == nil)
    }
}

struct BLEChunkTests {
    @Test func chunksCarryAMoreFlagAndReassemble() {
        let data = Data((0..<1000).map { UInt8($0 % 251) })
        let chunks = BLETransport.chunks(data, size: 185)
        #expect(chunks.allSatisfy { $0.count <= 185 })
        #expect(chunks.dropLast().allSatisfy { $0.first == 1 })
        #expect(chunks.last?.first == 0)
        #expect(Data(chunks.flatMap { $0.dropFirst() }) == data)
        #expect(BLETransport.chunks(Data(), size: 185) == [Data([0])])
        #expect(BLETransport.chunks(Data([9]), size: 5) == [Data([0, 9])])
    }
}

struct HelperRunnerTests {
    /// The helper contract, against a stand-in script: arguments go through,
    /// the last JSON line comes back.
    @MainActor
    @Test func runsTheHelperAndReadsItsJSON() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("fake-bt")
        let body = #"""
        #!/bin/sh
        echo noise
        printf '{"detail":"args=%s","milliseconds":5,"outcome":"connected"}\n' "$*"
        """#
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let bt = HelperBluetooth(helperURL: script, log: Silent(), isAuthorized: { true })
        let r = await bt.claim("aa-bb-cc-dd-ee-01", mode: .reconnect, answerWithin: 3)
        #expect(r.outcome == .connected)
        #expect(r.detail.contains("claim aa-bb-cc-dd-ee-01 --mode reconnect --answer-within 3.0"))
    }

    @MainActor
    @Test func aHungHelperIsStopped() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("hung-bt")
        try "#!/bin/sh\nsleep 100\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let bt = HelperBluetooth(helperURL: script, log: Silent(), isAuthorized: { true })
        let started = Date()
        let r = await bt.list(extra: [])  // 10 s budget
        #expect(r == nil)
        #expect(Date().timeIntervalSince(started) < 14)
    }

    @MainActor
    @Test func neverRunsTheHelperBeforeBluetoothIsAllowed() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hither-gate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("ran")
        let script = dir.appendingPathComponent("hither-bt")
        try "#!/bin/sh\ntouch '\(marker.path)'\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let bt = HelperBluetooth(helperURL: script, log: Silent(), isAuthorized: { false })
        let listed = await bt.list(extra: [])
        let claimed = await bt.claim("aa-bb-cc-dd-ee-01", mode: .pairFresh, answerWithin: 1)
        #expect(listed == nil)
        #expect(claimed.outcome == .failed)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @MainActor
    @Test func aMissingHelperFailsCleanly() async {
        let bt = HelperBluetooth(helperURL: URL(fileURLWithPath: "/nonexistent/hither-bt"), log: Silent(), isAuthorized: { true })
        let r = await bt.claim("aa-bb-cc-dd-ee-01", mode: .pairFresh, answerWithin: 1)
        #expect(r.outcome == .failed)
    }
}
