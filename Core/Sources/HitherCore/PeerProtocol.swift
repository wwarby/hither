import CryptoKit
import Foundation

// The two Macs talk to each other only to say "let go of the keyboard" and
// "what do you have?". Every message is signed with a key both Macs derive
// from a one-time link code, so nobody else on the network (or in Bluetooth
// range) can make your Mac drop its keyboard. Nothing secret is ever sent:
// messages carry device addresses and Mac names, so they're signed, not
// encrypted.

/// The code one Mac shows and the owner types on the other: 16 Crockford
/// base32 characters (80 random bits), shown as XXXX-XXXX-XXXX-XXXX.
public struct LinkCode: Equatable, Sendable, CustomStringConvertible {
    public static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    /// The normalised 16 characters, no dashes.
    public let value: String

    public init?(_ typed: String) {
        var out = ""
        for ch in typed.uppercased() {
            switch ch {
            case "-", " ", "\t", "\n": continue
            case "O": out.append("0")
            case "I", "L": out.append("1")
            default:
                guard Self.alphabet.contains(ch) else { return nil }
                out.append(ch)
            }
        }
        guard out.count == 16 else { return nil }
        value = out
    }

    /// What the code field shows as someone types: capitals, look-alike
    /// letters as the digits they stand for, anything else dropped, at most
    /// 16 characters, and a dash after each group of four once the next
    /// group has started (so Delete never fights a trailing dash).
    public static func formatting(_ typed: String) -> String {
        var chars: [Character] = []
        for ch in typed.uppercased() where chars.count < 16 {
            switch ch {
            case "O": chars.append("0")
            case "I", "L": chars.append("1")
            default: if alphabet.contains(ch) { chars.append(ch) }
            }
        }
        var out = ""
        for (i, ch) in chars.enumerated() {
            if i > 0 && i % 4 == 0 { out.append("-") }
            out.append(ch)
        }
        return out
    }

    public static func random() -> LinkCode {
        var rng = SystemRandomNumberGenerator()
        return random(using: &rng)
    }

    public static func random<R: RandomNumberGenerator>(using rng: inout R) -> LinkCode {
        let chars = (0..<16).map { _ in alphabet[Int(rng.next(upperBound: UInt32(alphabet.count)))] }
        return LinkCode(String(chars))!
    }

    public var description: String {
        stride(from: 0, to: 16, by: 4).map { i in
            String(value[value.index(value.startIndex, offsetBy: i)..<value.index(value.startIndex, offsetBy: i + 4)])
        }.joined(separator: "-")
    }
}

/// The shared secret, and the public link ID both Macs use to find each
/// other (Bonjour service name, Bluetooth LE service UUID) without finding
/// anyone else's Hither.
public struct LinkKey: Equatable, Sendable {
    public let secret: Data

    public init(secret: Data) { self.secret = secret }

    public init(code: LinkCode) {
        let ikm = SymmetricKey(data: Data(code.value.utf8))
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: Data("hither.link.v1".utf8),
                                         info: Data("hmac".utf8), outputByteCount: 32)
        secret = key.withUnsafeBytes { Data($0) }
    }

    private func derive(_ info: String, bytes: Int) -> Data {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data("hither.id.v1".utf8),
                                         info: Data(info.utf8), outputByteCount: bytes)
        return key.withUnsafeBytes { Data($0) }
    }

    /// 12 hex characters, safe to show and to advertise.
    public var linkID: String { derive("link-id", bytes: 6).map { String(format: "%02x", $0) }.joined() }

    /// A version-4-shaped UUID unique to this link, for Bluetooth LE.
    public var serviceUUID: UUID {
        var b = [UInt8](derive("ble-service", bytes: 16))
        b[6] = (b[6] & 0x0F) | 0x40
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    public var symmetricKey: SymmetricKey { SymmetricKey(data: secret) }
}

public enum PeerOp: String, Codable, Sendable {
    /// Introduce yourself; swap device lists. Sent after linking and at launch.
    case hello
    /// What do you hold, and what are you trying to take?
    case status
    /// Let go of these devices now.
    case release
    /// I've let go of these; take them.
    case take
}

public struct PeerRequest: Codable, Equatable, Sendable {
    public var dir = "req"
    public var id: String
    public var op: PeerOp
    public var devices: [String]
    /// Mac name, for the menu.
    public var from: String
    /// Seconds since 1970, for the replay window.
    public var ts: Double
    /// The sender's managed devices (hello only).
    public var known: [ManagedDevice]?
    /// The sender's install, so a Mac that hears its own request (its own
    /// Bluetooth advertisement, say) never acts on it.
    public var instance: String?

    public init(op: PeerOp, devices: [String] = [], from: String, ts: Double, known: [ManagedDevice]? = nil,
                instance: String? = nil, id: String = UUID().uuidString) {
        self.id = id
        self.instance = instance
        self.op = op
        self.devices = devices
        self.from = from
        self.ts = ts
        self.known = known
    }
}

public struct PeerResponse: Codable, Equatable, Sendable {
    public var dir = "res"
    /// The request this answers.
    public var re: String
    public var ok: Bool
    public var from: String
    public var ts: Double
    /// Devices paired and connected there after handling the request.
    public var held: [String]
    /// Devices it let go of for this request.
    public var released: [String]
    /// Devices it's trying to take right now.
    public var claiming: [String]
    public var known: [ManagedDevice]?
    public var error: String?

    public init(re: String, ok: Bool, from: String, ts: Double, held: [String] = [], released: [String] = [],
                claiming: [String] = [], known: [ManagedDevice]? = nil, error: String? = nil) {
        self.re = re
        self.ok = ok
        self.from = from
        self.ts = ts
        self.held = held
        self.released = released
        self.claiming = claiming
        self.known = known
        self.error = error
    }
}

public enum PeerWireError: Error, Equatable {
    case malformed, badSignature, wrongDirection, stale, replayed, mismatchedReply
}

/// Signs and checks messages. On the wire a message is one line of JSON:
/// {"b": base64(body), "m": base64(HMAC-SHA256(key, body))}.
public struct PeerSigner: Sendable {
    public let key: LinkKey
    public init(key: LinkKey) { self.key = key }

    private struct Envelope: Codable { var b: Data; var m: Data }

    public func seal<T: Encodable>(_ message: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = try encoder.encode(message)
        let mac = Data(HMAC<SHA256>.authenticationCode(for: body, using: key.symmetricKey))
        return try JSONEncoder().encode(Envelope(b: body, m: mac))
    }

    /// Checks the signature (in constant time) before decoding anything.
    public func open<T: Decodable>(_ data: Data, as type: T.Type) throws -> T {
        let line = data.last == UInt8(ascii: "\n") ? data.dropLast() : data[...]
        guard let env = try? JSONDecoder().decode(Envelope.self, from: Data(line)) else { throw PeerWireError.malformed }
        guard HMAC<SHA256>.isValidAuthenticationCode(env.m, authenticating: env.b, using: key.symmetricKey) else {
            throw PeerWireError.badSignature
        }
        guard let value = try? JSONDecoder().decode(T.self, from: env.b) else { throw PeerWireError.malformed }
        return value
    }

    public func openRequest(_ data: Data) throws -> PeerRequest {
        let r = try open(data, as: PeerRequest.self)
        guard r.dir == "req" else { throw PeerWireError.wrongDirection }
        return r
    }

    public func openResponse(_ data: Data, to request: PeerRequest) throws -> PeerResponse {
        let r = try open(data, as: PeerResponse.self)
        guard r.dir == "res" else { throw PeerWireError.wrongDirection }
        guard r.re == request.id else { throw PeerWireError.mismatchedReply }
        return r
    }
}

/// Refuses a request seen before, or one too far from now: a recorded
/// "release" can't be played back later to take your keyboard away.
public struct ReplayGuard: Sendable {
    public var window: TimeInterval
    private var seen: [String: Double] = [:]

    public init(window: TimeInterval = 120) { self.window = window }

    public mutating func check(_ request: PeerRequest, now: Double) throws {
        seen = seen.filter { now - $0.value <= window * 2.5 }
        guard abs(now - request.ts) <= window else { throw PeerWireError.stale }
        guard seen[request.id] == nil else { throw PeerWireError.replayed }
        seen[request.id] = now
    }

    public var rememberedCount: Int { seen.count }
}
