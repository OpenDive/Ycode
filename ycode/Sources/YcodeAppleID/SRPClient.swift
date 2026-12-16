// SRP-6a for the Apple Account sign-in (GrandSlam's "init"/"complete"
// exchange). Adapted from xtool (https://github.com/xtool-org/xtool),
// Sources/XKit/GrandSlam/Crypto/SRPClient.swift at a6373094: the 2048-bit
// group of RFC 5054 with SHA-256; the password turned into the SRP
// password by PBKDF2-SHA256 over SHA-256(password) (protocol "s2k") or
// over its lower-case hex digits ("s2k_fo") with the server's salt and
// iteration count; x = SHA-256(salt | SHA-256(":" | passkey)) (no user
// name in x); M1 = H(H(N) xor H(g) | H(I) | s | A | B | K) with g padded
// to the group's length; M2 = H(A | M1 | K); the negotiation proof as an
// HMAC under "HMAC key:"; the server's answer decrypted with AES-256-CBC
// under keys derived as HMAC(K, "extra data key:") and
// HMAC(K, "extra data iv:"). Copyright (c) 2024 Kabir Oberai, MIT
// License; see THIRD_PARTY_NOTICES.md. Ycode's changes: its own big
// integer (`BigUInt`) instead of the BigInt package, the generic SRP-6a
// steps split out (`SRP6a`) so RFC 5054's test vectors check them, and
// the password dropped as soon as the proof is made.
import _CryptoExtras
import Crypto
import Foundation

/// The SRP-6a steps of RFC 5054 §2.5–2.6, for any group and hash.
struct SRP6a {
    var N: BigUInt
    var g: BigUInt
    var hash: @Sendable ([UInt8]) -> [UInt8]

    var length: Int { (N.bitWidth + 7) / 8 }

    func H(_ parts: [UInt8]...) -> [UInt8] { hash(parts.flatMap { $0 }) }

    /// k = H(N | PAD(g)).
    var k: BigUInt { BigUInt(bytes: H(N.bytes, g.bytes(padded: length))) }

    /// u = H(PAD(A) | PAD(B)).
    func u(A: BigUInt, B: BigUInt) -> BigUInt { BigUInt(bytes: H(A.bytes(padded: length), B.bytes(padded: length))) }

    /// A = g^a mod N.
    func A(a: BigUInt) -> BigUInt { g.power(a, modulus: N) }

    /// The client's premaster secret S = (B - k·g^x) ^ (a + u·x) mod N.
    func clientSecret(B: BigUInt, a: BigUInt, x: BigUInt, u: BigUInt) -> BigUInt {
        let kgx = (k * g.power(x, modulus: N)) % N
        let base = ((B % N) + N - kgx) % N
        return base.power(a + u * x, modulus: N)
    }

    /// v = g^x mod N (the server keeps it; tests play the server).
    func verifier(x: BigUInt) -> BigUInt { g.power(x, modulus: N) }

    /// B = k·v + g^b mod N.
    func B(b: BigUInt, v: BigUInt) -> BigUInt { (k * v + g.power(b, modulus: N)) % N }

    /// The server's premaster secret S = (A · v^u) ^ b mod N.
    func serverSecret(A: BigUInt, b: BigUInt, v: BigUInt, u: BigUInt) -> BigUInt {
        ((A * v.power(u, modulus: N)) % N).power(b, modulus: N)
    }

    /// RFC 5054's 2048-bit group (Appendix A), generator 2, which GrandSlam uses.
    static let group2048 = BigUInt(hex: """
        AC6BDB41 324A9A9B F166DE5E 1389582F AF72B665 1987EE07 FC319294 3DB56050 A37329CB B4A099ED 8193E075 7767A13D
        D52312AB 4B03310D CD7F48A9 DA04FD50 E8083969 EDB767B0 CF609517 9A163AB3 661A05FB D5FAAAE8 2918A996 2F0B93B8
        55F97993 EC975EEA A80D740A DBF4FF74 7359D041 D5C33EA7 1D281E44 6B14773B CA97B43A 23FB8016 76BD207A 436C6481
        F1D2B907 8717461A 5B9D32E6 88F87748 544523B5 24B0D57D 5EA77A27 75D2ECFA 032CFBDB F52FB378 61602790 04E57AE6
        AF874E73 03CE5329 9CCC041C 7BC308D8 2A5698F3 A8D0C382 71AE35F8 E9DBFBB6 94B5C803 D89F7AE4 35DE236D 525F5475
        9B65E372 FCD68EF2 0FA7111F 9E4AFF73
        """)!

    static let sha256: @Sendable ([UInt8]) -> [UInt8] = { Array(SHA256.hash(data: $0)) }

    /// GrandSlam's parameters.
    static var grandSlam: SRP6a { SRP6a(N: group2048, g: BigUInt(2), hash: sha256) }
}

/// The password protocols GrandSlam offers ("ps") and picks from ("sp").
public enum GrandSlamPasswordProtocol: String, CaseIterable, Sendable {
    case s2k
    case s2k_fo   // swiftlint:disable:this identifier_name
}

/// The client side of GrandSlam's SRP exchange.
struct GrandSlamSRPClient {
    enum SRPError: Error, Equatable, CustomStringConvertible {
        case badServerKey
        case notProcessed
        case serverProofMismatch

        var description: String {
            switch self {
            case .badServerKey: "Apple's sign-in server sent an unusable key."
            case .notProcessed: "The sign-in exchange is incomplete."
            case .serverProofMismatch: "Apple's sign-in server could not be verified."
            }
        }
    }

    let srp = SRP6a.grandSlam
    let a: BigUInt
    let A: BigUInt
    /// The transcript the negotiation proof covers (protocols, choice, answers).
    private var transcript = SHA256()
    private(set) var sessionKey: SymmetricKey?
    private var expectedM2: [UInt8]?

    /// `privateKey` is for tests; by default 32 random bytes.
    init(privateKey: [UInt8]? = nil) {
        let bytes = privateKey ?? SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) }
        a = BigUInt(bytes: bytes)
        A = SRP6a.grandSlam.A(a: a)
    }

    var publicKey: Data { Data(A.bytes) }

    mutating func add(string: String) { transcript.update(data: Data(string.utf8)) }

    /// A length-prefixed block (32-bit length in the machine's order, as xtool does: little-endian).
    mutating func add(data: Data) {
        var n = UInt32(data.count).littleEndian
        withUnsafeBytes(of: &n) { transcript.update(bufferPointer: $0) }
        transcript.update(data: data)
    }

    /// The password's SRP form: PBKDF2-SHA256 over SHA-256(password), or its hex digits for "s2k_fo".
    static func passkey(password: String, salt: Data, iterations: Int, protocol proto: GrandSlamPasswordProtocol) throws -> [UInt8] {
        let digest = Array(SHA256.hash(data: Data(password.utf8)))
        let input = proto == .s2k_fo ? Array(digest.map { String(format: "%02x", $0) }.joined().utf8) : digest
        return try KDF.Insecure.PBKDF2.deriveKey(from: input, salt: salt, using: .sha256, outputByteCount: 32,
                                                 unsafeUncheckedRounds: iterations).withUnsafeBytes { Array($0) }
    }

    /// x = SHA-256(salt | SHA-256(":" | passkey)).
    static func x(salt: Data, passkey: [UInt8]) -> BigUInt {
        BigUInt(bytes: Array(SHA256.hash(data: Array(salt) + Array(SHA256.hash(data: Array(":".utf8) + passkey)))))
    }

    /// Answers the server's challenge with M1. `appleID` must be lower-case (GrandSlam's rule).
    mutating func respond(appleID: String, password: String, salt: Data, iterations: Int, protocol proto: GrandSlamPasswordProtocol,
                          serverPublicKey rawB: Data) throws -> Data {
        let B = BigUInt(bytes: rawB)
        guard !(B % srp.N).isZero else { throw SRPError.badServerKey }
        let x = Self.x(salt: salt, passkey: try Self.passkey(password: password, salt: salt, iterations: iterations, protocol: proto))
        let u = srp.u(A: A, B: B)
        guard !u.isZero else { throw SRPError.badServerKey }
        let S = srp.clientSecret(B: B, a: a, x: x, u: u)
        let K = Array(SHA256.hash(data: S.bytes))
        sessionKey = SymmetricKey(data: K)
        let hN = Array(SHA256.hash(data: srp.N.bytes))
        let hg = Array(SHA256.hash(data: srp.g.bytes(padded: srp.length)))
        let xor = zip(hN, hg).map { $0 ^ $1 }
        let hI = Array(SHA256.hash(data: Data(appleID.utf8)))
        let m1 = Array(SHA256.hash(data: xor + hI + Array(salt) + A.bytes + Array(rawB) + K))
        expectedM2 = Array(SHA256.hash(data: A.bytes + m1 + K))
        return Data(m1)
    }

    func derivedKey(_ label: String) throws -> SymmetricKey {
        guard let sessionKey else { throw SRPError.notProcessed }
        return SymmetricKey(data: HMAC<SHA256>.authenticationCode(for: Data(label.utf8), using: sessionKey))
    }

    /// Checks the server's proof (M2) and its negotiation proof over the transcript.
    func verify(m2: Data, negotiationProof: Data) throws {
        guard let expectedM2, Array(m2) == expectedM2 else { throw SRPError.serverProofMismatch }
        let digest = Data(transcript.finalize())
        let mac = HMAC<SHA256>.authenticationCode(for: digest, using: try derivedKey("HMAC key:"))
        guard Data(mac) == negotiationProof else { throw SRPError.serverProofMismatch }
    }

    /// Decrypts the server's encrypted answer ("spd").
    func decrypt(_ data: Data) throws -> Data {
        let key = try derivedKey("extra data key:")
        let iv = try derivedKey("extra data iv:").withUnsafeBytes { try AES._CBC.IV(ivBytes: Array($0.prefix(16))) }
        return try AES._CBC.decrypt(data, using: key, iv: iv)
    }
}
