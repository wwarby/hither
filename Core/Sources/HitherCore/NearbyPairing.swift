import CryptoKit
import Foundation

// Linking without typing a code. While the link window is open on both Macs,
// each advertises a public "pairing" service (Bonjour and Bluetooth LE) and
// says hello with a fresh Curve25519 public key. Both work out the same
// link key from the two keys, and both show a six-digit number derived from
// it. If the numbers match, nobody sat in the middle; the owner clicks Link
// on both Macs, and from then on the Macs talk exactly as if they'd been
// linked with a typed code.

/// The public meeting place for Macs that are linking right now.
public enum PairingRendezvous {
    public static let linkID = "pairing"
    public static let serviceUUID = UUID(uuidString: "6D1F00A0-5C3B-4B8F-9E2A-48495448C0DE")!
}

/// What a linking Mac says (and answers) on the pairing service.
public struct PairingHello: Codable, Equatable, Sendable {
    public var v = 1
    public var instance: String
    public var name: String
    public var publicKey: Data
    /// The owner clicked Link for this peer (by instance ID) here.
    public var confirmed: String?

    public init(instance: String, name: String, publicKey: Data, confirmed: String?) {
        self.instance = instance
        self.name = name
        self.publicKey = publicKey
        self.confirmed = confirmed
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data) -> PairingHello? {
        guard data.count < 4096, let hello = try? JSONDecoder().decode(PairingHello.self, from: data),
              hello.v == 1, hello.publicKey.count == 32, !hello.instance.isEmpty else { return nil }
        return hello
    }
}

/// One side of a code-free link: a fresh key pair per linking session.
public struct PairingSecret: Sendable {
    public let privateKey: Curve25519.KeyAgreement.PrivateKey
    public var publicKey: Data { privateKey.publicKey.rawRepresentation }

    public init(privateKey: Curve25519.KeyAgreement.PrivateKey = .init()) { self.privateKey = privateKey }

    /// The link key and the six-digit check both Macs show, or nil for a bad key.
    public func agree(with peerPublicKey: Data) -> (key: LinkKey, check: String)? {
        guard let peer = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey),
              let shared = try? privateKey.sharedSecretFromKeyAgreement(with: peer) else { return nil }
        // Both keys, in a fixed order, so both Macs derive the same thing.
        let keys = [publicKey, peerPublicKey].sorted { $0.lexicographicallyPrecedes($1) }
        let context = keys[0] + keys[1]
        let secret = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("hither.pair.v1".utf8),
                                                    sharedInfo: Data("link".utf8) + context, outputByteCount: 32)
        let checkKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("hither.pair.v1".utf8),
                                                      sharedInfo: Data("check".utf8) + context, outputByteCount: 8)
        let n = checkKey.withUnsafeBytes { raw in raw.reduce(UInt64(0)) { $0 << 8 | UInt64($1) } } % 1_000_000
        let digits = String(format: "%06llu", n)
        let check = "\(digits.prefix(3)) \(digits.suffix(3))"
        return (LinkKey(secret: secret.withUnsafeBytes { Data($0) }), check)
    }
}
