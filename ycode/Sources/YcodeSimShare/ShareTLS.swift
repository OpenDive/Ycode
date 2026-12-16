// A TLS 1.3 server (RFC 8446) for the share server's links off this machine,
// with swift-crypto's primitives: one full handshake, no resumption, no
// early data, no client certificates. What it offers: TLS_AES_128_GCM_SHA256
// and TLS_CHACHA20_POLY1305_SHA256, the x25519 group, an ECDSA P-256
// certificate (ecdsa_secp256r1_sha256), ALPN http/1.1, KeyUpdate. Every
// browser and TLS 1.3 library supports that set; a client that does not
// send an x25519 key share is refused (no HelloRetryRequest).

import Crypto
import Foundation

public struct ShareTLSError: Error, CustomStringConvertible, Sendable {
    public let alert: UInt8
    public let description: String
    init(_ alert: UInt8, _ d: String) { self.alert = alert; description = d }

    static func decode(_ d: String) -> ShareTLSError { ShareTLSError(50, d) }
    static let closed = ShareTLSError(0, "the connection closed")
}

enum TLSKeySchedule {
    static func hash(_ b: [UInt8]) -> [UInt8] { Array(SHA256.hash(data: b)) }

    static func hmac(key: [UInt8], _ data: [UInt8]) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    static func extract(salt: [UInt8], ikm: [UInt8]) -> [UInt8] { hmac(key: salt, ikm) }

    static func expand(_ prk: [UInt8], info: [UInt8], length: Int) -> [UInt8] {
        var out: [UInt8] = [], t: [UInt8] = []
        var i: UInt8 = 1
        while out.count < length {
            t = hmac(key: prk, t + info + [i])
            out += t
            i += 1
        }
        return Array(out.prefix(length))
    }

    /// HKDF-Expand-Label (RFC 8446 §7.1).
    static func expandLabel(_ secret: [UInt8], _ label: String, _ context: [UInt8], _ length: Int) -> [UInt8] {
        let full = Array("tls13 ".utf8) + Array(label.utf8)
        let info = [UInt8(length >> 8), UInt8(length & 0xFF), UInt8(full.count)] + full + [UInt8(context.count)] + context
        return expand(secret, info: info, length: length)
    }

    static func deriveSecret(_ secret: [UInt8], _ label: String, _ transcriptHash: [UInt8]) -> [UInt8] {
        expandLabel(secret, label, transcriptHash, 32)
    }
}

enum TLSCipherSuite: UInt16 {
    case aes128GCM = 0x1301
    case chacha20Poly1305 = 0x1303

    var keyLength: Int { self == .aes128GCM ? 16 : 32 }
}

/// One direction's traffic key (RFC 8446 §5.3, §7.3).
struct TLSTrafficKey {
    let suite: TLSCipherSuite
    let secret: [UInt8]
    let key: SymmetricKey
    let iv: [UInt8]
    var sequence: UInt64 = 0

    init(suite: TLSCipherSuite, secret: [UInt8]) {
        self.suite = suite
        self.secret = secret
        key = SymmetricKey(data: TLSKeySchedule.expandLabel(secret, "key", [], suite.keyLength))
        iv = TLSKeySchedule.expandLabel(secret, "iv", [], 12)
    }

    /// The key after a KeyUpdate.
    func updated() -> TLSTrafficKey {
        TLSTrafficKey(suite: suite, secret: TLSKeySchedule.expandLabel(secret, "traffic upd", [], 32))
    }

    private func nonce() -> [UInt8] {
        var n = iv
        for i in 0..<8 { n[11 - i] ^= UInt8((sequence >> (8 * UInt64(i))) & 0xFF) }
        return n
    }

    mutating func seal(_ plaintext: [UInt8], aad: [UInt8]) throws -> [UInt8] {
        defer { sequence += 1 }
        switch suite {
        case .aes128GCM:
            let box = try AES.GCM.seal(plaintext, using: key, nonce: try AES.GCM.Nonce(data: nonce()), authenticating: aad)
            return Array(box.ciphertext) + Array(box.tag)
        case .chacha20Poly1305:
            let box = try ChaChaPoly.seal(plaintext, using: key, nonce: try ChaChaPoly.Nonce(data: nonce()), authenticating: aad)
            return Array(box.ciphertext) + Array(box.tag)
        }
    }

    mutating func open(_ record: [UInt8], aad: [UInt8]) throws -> [UInt8] {
        guard record.count >= 16 else { throw ShareTLSError(20, "a record too short to hold its tag") }
        defer { sequence += 1 }
        let ct = record.prefix(record.count - 16), tag = record.suffix(16)
        do {
            switch suite {
            case .aes128GCM:
                let box = try AES.GCM.SealedBox(nonce: try AES.GCM.Nonce(data: nonce()), ciphertext: ct, tag: tag)
                return Array(try AES.GCM.open(box, using: key, authenticating: aad))
            case .chacha20Poly1305:
                let box = try ChaChaPoly.SealedBox(nonce: try ChaChaPoly.Nonce(data: nonce()), ciphertext: ct, tag: tag)
                return Array(try ChaChaPoly.open(box, using: key, authenticating: aad))
            }
        } catch {
            throw ShareTLSError(20, "a record failed authentication")
        }
    }
}

/// What the server reads from a ClientHello.
struct TLSClientHello {
    var sessionID: [UInt8] = []
    var suites: [UInt16] = []
    var versions: [UInt16] = []
    var keyShares: [(group: UInt16, key: [UInt8])] = []
    var signatureSchemes: [UInt16] = []
    var alpn: [String] = []

    /// Parses a ClientHello's body (after the 4-byte handshake header).
    init(_ b: [UInt8]) throws {
        var r = TLSByteReader(b)
        _ = try r.u16()
        _ = try r.bytes(32)
        sessionID = try r.vector8()
        guard sessionID.count <= 32 else { throw ShareTLSError.decode("a session id longer than 32 bytes") }
        var s = TLSByteReader(try r.vector16())
        while !s.atEnd { suites.append(try s.u16()) }
        _ = try r.vector8()
        guard !r.atEnd else { return }
        var e = TLSByteReader(try r.vector16())
        while !e.atEnd {
            let type = try e.u16()
            var x = TLSByteReader(try e.vector16())
            switch type {
            case 43:  // supported_versions
                var v = TLSByteReader(try x.vector8())
                while !v.atEnd { versions.append(try v.u16()) }
            case 51:  // key_share
                var k = TLSByteReader(try x.vector16())
                while !k.atEnd {
                    let g = try k.u16()
                    keyShares.append((g, try k.vector16()))
                }
            case 13:  // signature_algorithms
                var v = TLSByteReader(try x.vector16())
                while !v.atEnd { signatureSchemes.append(try v.u16()) }
            case 16:  // application_layer_protocol_negotiation
                var v = TLSByteReader(try x.vector16())
                while !v.atEnd { alpn.append(String(decoding: try v.vector8(), as: UTF8.self)) }
            default:
                break
            }
        }
    }
}

struct TLSByteReader {
    let b: [UInt8]
    var at = 0
    init(_ b: [UInt8]) { self.b = b }
    var atEnd: Bool { at >= b.count }

    mutating func bytes(_ n: Int) throws -> [UInt8] {
        guard n >= 0, at + n <= b.count else { throw ShareTLSError.decode("a truncated handshake message") }
        defer { at += n }
        return Array(b[at..<(at + n)])
    }

    mutating func u8() throws -> Int { Int(try bytes(1)[0]) }
    mutating func u16() throws -> UInt16 { let x = try bytes(2); return UInt16(x[0]) << 8 | UInt16(x[1]) }
    mutating func vector8() throws -> [UInt8] { try bytes(try u8()) }
    mutating func vector16() throws -> [UInt8] { try bytes(Int(try u16())) }
}

private func u16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
private func u24(_ v: Int) -> [UInt8] { [UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
private func handshakeMessage(_ type: UInt8, _ body: [UInt8]) -> [UInt8] { [type] + u24(body.count) + body }

/// A TLS 1.3 server connection over a TCP stream.
public final class ShareTLSStream: ShareByteStream, @unchecked Sendable {
    let raw: ShareByteStream
    let reader: ShareReader
    let identity: ShareTLSIdentity
    private var readKey: TLSTrafficKey?
    private var writeKey: TLSTrafficKey?
    private let writeLock = NSLock()
    private var handshakeBuffer: [UInt8] = []
    private var pending: [UInt8] = []
    private var finished = false
    private var closeLock = NSLock()
    private var closed = false
    /// The application protocol both sides agreed on (nil: none offered).
    public private(set) var alpn: String?
    /// The suite in use.
    public private(set) var cipherSuite: UInt16 = 0

    public init(raw: ShareByteStream, identity: ShareTLSIdentity) {
        self.raw = raw
        reader = ShareReader(raw)
        self.identity = identity
    }

    // MARK: Records

    private func readRecord() throws -> (type: UInt8, body: [UInt8])? {
        guard let h = reader.take(5) else { return nil }
        guard h[1] == 3 else { throw ShareTLSError(70, "not a TLS record (an http:// request on an https:// port?)") }
        let length = Int(h[3]) << 8 | Int(h[4])
        guard length <= 16384 + 256 else { throw ShareTLSError(22, "a record over the size limit") }
        guard let body = reader.take(length) else { return nil }
        if h[0] == 23, readKey != nil {
            var inner = try readKey!.open(body, aad: h)
            while let last = inner.last, last == 0 { inner.removeLast() }
            guard let type = inner.popLast() else { throw ShareTLSError(10, "a record with no content type") }
            guard inner.count <= 16384 else { throw ShareTLSError(22, "a record over the size limit") }
            return (type, inner)
        }
        guard h[0] == 22 || h[0] == 20 || h[0] == 21 else { throw ShareTLSError(10, "an unexpected record (\(h[0]))") }
        if h[0] == 22, readKey != nil { throw ShareTLSError(10, "an unprotected handshake record after the keys changed") }
        return (h[0], body)
    }

    private func sendRecord(_ type: UInt8, _ content: [UInt8]) throws {
        var at = 0
        var out: [UInt8] = []
        repeat {
            let chunk = Array(content[at..<min(content.count, at + 16384)])
            at += chunk.count
            if writeKey != nil {
                let length = chunk.count + 1 + 16
                let header: [UInt8] = [23, 3, 3] + u16(length)
                out += header + (try writeKey!.seal(chunk + [type], aad: header))
            } else {
                out += [type, 3, 3] + u16(chunk.count) + chunk
            }
        } while at < content.count
        try raw.write(out)
    }

    private func alert(_ description: UInt8) {
        writeLock.withLock { try? sendRecord(21, [description == 0 ? 1 : 2, description]) }
    }

    /// The next whole handshake message (type, the whole message with its header).
    private func nextHandshakeMessage() throws -> (type: UInt8, message: [UInt8]) {
        while true {
            if handshakeBuffer.count >= 4 {
                let n = Int(handshakeBuffer[1]) << 16 | Int(handshakeBuffer[2]) << 8 | Int(handshakeBuffer[3])
                guard n <= 1 << 16 else { throw ShareTLSError.decode("a handshake message over 64 KB") }
                if handshakeBuffer.count >= 4 + n {
                    let m = Array(handshakeBuffer[0..<(4 + n)])
                    handshakeBuffer.removeFirst(4 + n)
                    return (m[0], m)
                }
            }
            guard let r = try readRecord() else { throw ShareTLSError.closed }
            switch r.type {
            case 22: handshakeBuffer += r.body
            case 20: continue  // middlebox compatibility (RFC 8446 §D.4)
            case 21: throw ShareTLSError(0, "the client sent alert \(r.body.last ?? 0)")
            default: throw ShareTLSError(10, "application data during the handshake")
            }
        }
    }

    // MARK: Handshake

    /// Runs the server's side of the handshake (blocking). Sends an alert and
    /// throws when it fails.
    public func handshake() throws {
        do {
            try runHandshake()
        } catch let e as ShareTLSError {
            if e.alert != 0 { alert(e.alert) }
            throw e
        }
    }

    private func runHandshake() throws {
        let first = try nextHandshakeMessage()
        guard first.type == 1 else { throw ShareTLSError(10, "the first message was not a ClientHello") }
        let hello = try TLSClientHello(Array(first.message.dropFirst(4)))
        guard hello.versions.contains(0x0304) else { throw ShareTLSError(70, "the client does not offer TLS 1.3") }
        guard let suite = [TLSCipherSuite.aes128GCM, .chacha20Poly1305].first(where: { hello.suites.contains($0.rawValue) }) else {
            throw ShareTLSError(40, "no cipher suite in common")
        }
        guard hello.signatureSchemes.contains(0x0403) else { throw ShareTLSError(40, "the client does not accept ECDSA P-256 signatures") }
        guard let share = hello.keyShares.first(where: { $0.group == 0x001D }), share.key.count == 32 else {
            throw ShareTLSError(40, "the client sent no x25519 key share")
        }
        if !hello.alpn.isEmpty {
            guard hello.alpn.contains("http/1.1") else { throw ShareTLSError(120, "the client does not speak http/1.1") }
            alpn = "http/1.1"
        }
        cipherSuite = suite.rawValue
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let peer: Curve25519.KeyAgreement.PublicKey
        do { peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: share.key) } catch { throw ShareTLSError(47, "a bad x25519 key share") }
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: peer).withUnsafeBytes { Array($0) }
        guard shared.contains(where: { $0 != 0 }) else { throw ShareTLSError(47, "a low-order x25519 key share") }

        var random = [UInt8](repeating: 0, count: 32)
        var g = SystemRandomNumberGenerator()
        for i in random.indices { random[i] = UInt8.random(in: 0...255, using: &g) }
        var extensions: [UInt8] = [0x00, 0x2B, 0x00, 0x02, 0x03, 0x04, 0x00, 0x33]
        extensions += u16(36)
        extensions += [0x00, 0x1D]
        extensions += u16(32)
        extensions += Array(ephemeral.publicKey.rawRepresentation)
        var helloBody: [UInt8] = [3, 3]
        helloBody += random
        helloBody.append(UInt8(hello.sessionID.count))
        helloBody += hello.sessionID
        helloBody += u16(Int(suite.rawValue))
        helloBody.append(0)
        helloBody += u16(extensions.count)
        helloBody += extensions
        let serverHello = handshakeMessage(2, helloBody)
        var transcript = first.message + serverHello
        try writeLock.withLock {
            try sendRecord(22, serverHello)
            try raw.write([20, 3, 3, 0, 1, 1])
        }

        let zeros = [UInt8](repeating: 0, count: 32)
        let early = TLSKeySchedule.extract(salt: zeros, ikm: zeros)
        let handshakeSecret = TLSKeySchedule.extract(salt: TLSKeySchedule.deriveSecret(early, "derived", TLSKeySchedule.hash([])), ikm: shared)
        let helloHash = TLSKeySchedule.hash(transcript)
        let clientHS = TLSKeySchedule.deriveSecret(handshakeSecret, "c hs traffic", helloHash)
        let serverHS = TLSKeySchedule.deriveSecret(handshakeSecret, "s hs traffic", helloHash)
        readKey = TLSTrafficKey(suite: suite, secret: clientHS)

        var encryptedExtensions: [UInt8] = []
        if let p = alpn {
            let name = [UInt8(p.utf8.count)] + Array(p.utf8)
            encryptedExtensions += [0x00, 0x10] + u16(name.count + 2) + u16(name.count) + name
        }
        let ee = handshakeMessage(8, u16(encryptedExtensions.count) + encryptedExtensions)
        var certificateBody: [UInt8] = [0]
        certificateBody += u24(identity.certificate.count + 5)
        certificateBody += u24(identity.certificate.count)
        certificateBody += identity.certificate
        certificateBody += [0, 0]
        let certificate = handshakeMessage(11, certificateBody)
        transcript += ee + certificate
        var signed = [UInt8](repeating: 0x20, count: 64)
        signed += Array("TLS 1.3, server CertificateVerify".utf8)
        signed.append(0)
        signed += TLSKeySchedule.hash(transcript)
        let signature = Array(try identity.key.signature(for: signed).derRepresentation)
        let verify = handshakeMessage(15, [0x04, 0x03] + u16(signature.count) + signature)
        transcript += verify
        let serverFinishedKey = TLSKeySchedule.expandLabel(serverHS, "finished", [], 32)
        let finishedMessage = handshakeMessage(20, TLSKeySchedule.hmac(key: serverFinishedKey, TLSKeySchedule.hash(transcript)))
        transcript += finishedMessage
        let master = TLSKeySchedule.extract(salt: TLSKeySchedule.deriveSecret(handshakeSecret, "derived", TLSKeySchedule.hash([])), ikm: zeros)
        let serverHash = TLSKeySchedule.hash(transcript)
        try writeLock.withLock {
            writeKey = TLSTrafficKey(suite: suite, secret: serverHS)
            try sendRecord(22, ee + certificate + verify + finishedMessage)
            writeKey = TLSTrafficKey(suite: suite, secret: TLSKeySchedule.deriveSecret(master, "s ap traffic", serverHash))
        }

        let clientFinished = try nextHandshakeMessage()
        guard clientFinished.type == 20 else { throw ShareTLSError(10, "expected the client's Finished") }
        let expected = TLSKeySchedule.hmac(key: TLSKeySchedule.expandLabel(clientHS, "finished", [], 32), serverHash)
        let got = Array(clientFinished.message.dropFirst(4))
        var diff: UInt8 = 0
        for (a, b) in zip(got, expected) { diff |= a ^ b }
        guard got.count == expected.count, diff == 0 else {
            throw ShareTLSError(51, "the client's Finished does not verify")
        }
        guard handshakeBuffer.isEmpty else { throw ShareTLSError(10, "handshake data after Finished in the same flight") }
        readKey = TLSTrafficKey(suite: suite, secret: TLSKeySchedule.deriveSecret(master, "c ap traffic", serverHash))
        finished = true
    }

    // MARK: Application data

    public func read(max: Int) -> [UInt8]? {
        guard finished else { return nil }
        while pending.isEmpty {
            do {
                guard let r = try readRecord() else { return nil }
                switch r.type {
                case 23: pending = r.body
                case 22:
                    handshakeBuffer += r.body
                    try postHandshake()
                case 21:
                    if r.body.count == 2, r.body[1] == 0 { alert(0) }
                    return nil
                default:
                    alert(10)
                    return nil
                }
            } catch let e as ShareTLSError {
                if e.alert != 0 { alert(e.alert) }
                return nil
            } catch {
                return nil
            }
        }
        let n = min(max, pending.count)
        let out = Array(pending.prefix(n))
        pending.removeFirst(n)
        return out
    }

    /// KeyUpdate (RFC 8446 §4.6.3); anything else after the handshake is an error.
    private func postHandshake() throws {
        while handshakeBuffer.count >= 4 {
            let n = Int(handshakeBuffer[1]) << 16 | Int(handshakeBuffer[2]) << 8 | Int(handshakeBuffer[3])
            guard handshakeBuffer.count >= 4 + n else { return }
            let m = Array(handshakeBuffer[0..<(4 + n)])
            handshakeBuffer.removeFirst(4 + n)
            guard m[0] == 24, n == 1, m[4] <= 1 else { throw ShareTLSError(10, "an unexpected handshake message after the handshake") }
            readKey = readKey?.updated()
            if m[4] == 1 {
                try writeLock.withLock {
                    try sendRecord(22, handshakeMessage(24, [0]))
                    writeKey = writeKey?.updated()
                }
            }
        }
    }

    public func write(_ bytes: [UInt8]) throws {
        guard finished else { throw ShareTLSError(80, "the handshake has not finished") }
        try writeLock.withLock { try sendRecord(23, bytes) }
    }

    public func close() {
        let first = closeLock.withLock { () -> Bool in
            defer { closed = true }
            return !closed
        }
        guard first else { return }
        if finished { alert(0) }
        raw.close()
    }
}
