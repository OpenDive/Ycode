import Foundation

// The embedded code signature of a Mach-O file: a SuperBlob of blobs (code
// directory, requirements, entitlements, CMS signature), all big-endian.
// Layouts and constants: Apple's open-source xnu `osfmk/kern/cs_blobs.h`
// and Security `requirement.h`/`reqreader`, TN3126 "Inside Code Signing:
// Hashes", TN3127 "Inside Code Signing: Requirements", and lld's
// open-source ad hoc signer (`lld/MachO/SyntheticSections.cpp`,
// Apache-2.0 WITH LLVM-exception). See specs/ide/signing.md §8.

public enum CodeSignatureMagic {
    public static let requirement: UInt32 = 0xFADE_0C00
    public static let requirements: UInt32 = 0xFADE_0C01
    public static let codeDirectory: UInt32 = 0xFADE_0C02
    public static let embeddedSignature: UInt32 = 0xFADE_0CC0
    public static let entitlements: UInt32 = 0xFADE_7171
    public static let derEntitlements: UInt32 = 0xFADE_7172
    public static let blobWrapper: UInt32 = 0xFADE_0B01
}

/// Slots of the SuperBlob index; the special slots 1–7 are also the
/// negative hash slots of the code directory.
public enum CodeSignatureSlot {
    public static let codeDirectory: UInt32 = 0
    public static let infoPlist: UInt32 = 1
    public static let requirements: UInt32 = 2
    public static let resourceDirectory: UInt32 = 3
    public static let application: UInt32 = 4
    public static let entitlements: UInt32 = 5
    public static let derEntitlements: UInt32 = 7
    public static let alternateCodeDirectory: UInt32 = 0x1000
    public static let signature: UInt32 = 0x10000
}

/// Code directory flags (`CS_*` in cs_blobs.h).
public struct CodeSignatureFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let adhoc = CodeSignatureFlags(rawValue: 0x0002)
    public static let hard = CodeSignatureFlags(rawValue: 0x0100)
    public static let kill = CodeSignatureFlags(rawValue: 0x0200)
    public static let expires = CodeSignatureFlags(rawValue: 0x0400)
    public static let restrict = CodeSignatureFlags(rawValue: 0x0800)
    public static let enforcement = CodeSignatureFlags(rawValue: 0x1000)
    public static let libraryValidation = CodeSignatureFlags(rawValue: 0x2000)
    /// The hardened runtime (`codesign --options runtime`).
    public static let runtime = CodeSignatureFlags(rawValue: 0x10000)
    public static let linkerSigned = CodeSignatureFlags(rawValue: 0x20000)

    /// From `codesign --options` names.
    public init(options: [String]) {
        var f = CodeSignatureFlags()
        for o in options {
            switch o {
            case "runtime": f.insert(.runtime)
            case "kill": f.insert(.kill)
            case "hard": f.insert(.hard)
            case "expires": f.insert(.expires)
            case "restrict": f.insert(.restrict)
            case "library": f.insert(.libraryValidation)
            default: break
            }
        }
        self = f
    }
}

/// Big-endian byte writer.
struct BlobWriter {
    var bytes: [UInt8] = []
    mutating func u8(_ v: UInt8) { bytes.append(v) }
    mutating func u32(_ v: UInt32) { bytes += [UInt8(v >> 24), UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)] }
    mutating func u64(_ v: UInt64) { u32(UInt32(v >> 32)); u32(UInt32(truncatingIfNeeded: v)) }
    mutating func append(_ b: [UInt8]) { bytes += b }
}

extension Array where Element == UInt8 {
    func be32(_ at: Int) -> UInt32 {
        UInt32(self[at]) << 24 | UInt32(self[at + 1]) << 16 | UInt32(self[at + 2]) << 8 | UInt32(self[at + 3])
    }
    func be64(_ at: Int) -> UInt64 { UInt64(be32(at)) << 32 | UInt64(be32(at + 4)) }
    func le32(_ at: Int) -> UInt32 {
        UInt32(self[at]) | UInt32(self[at + 1]) << 8 | UInt32(self[at + 2]) << 16 | UInt32(self[at + 3]) << 24
    }
    func le64(_ at: Int) -> UInt64 { UInt64(le32(at)) | UInt64(le32(at + 4)) << 32 }
    mutating func setLE32(_ at: Int, _ v: UInt32) {
        self[at] = UInt8(truncatingIfNeeded: v); self[at + 1] = UInt8(truncatingIfNeeded: v >> 8)
        self[at + 2] = UInt8(truncatingIfNeeded: v >> 16); self[at + 3] = UInt8(truncatingIfNeeded: v >> 24)
    }
    mutating func setLE64(_ at: Int, _ v: UInt64) { setLE32(at, UInt32(truncatingIfNeeded: v)); setLE32(at + 4, UInt32(v >> 32)) }
    mutating func setBE32(_ at: Int, _ v: UInt32) {
        self[at] = UInt8(v >> 24); self[at + 1] = UInt8(truncatingIfNeeded: v >> 16)
        self[at + 2] = UInt8(truncatingIfNeeded: v >> 8); self[at + 3] = UInt8(truncatingIfNeeded: v)
    }
}

/// A code directory (`CS_CodeDirectory`, version 0x20400: scatter, team
/// identifier, 64-bit code limit, executable segment).
public struct CodeDirectory: Equatable, Sendable {
    public static let version: UInt32 = 0x20400
    /// `CS_HASHTYPE_SHA1` = 1, `CS_HASHTYPE_SHA256` = 2.
    public enum HashType: UInt8, Sendable { case sha1 = 1, sha256 = 2
        public var size: Int { self == .sha1 ? 20 : 32 }
    }
    /// `CS_EXECSEG_MAIN_BINARY`, `CS_EXECSEG_ALLOW_UNSIGNED` (get-task-allow).
    public static let execSegMainBinary: UInt64 = 0x1
    public static let execSegAllowUnsigned: UInt64 = 0x10

    public var identifier: String
    public var teamIdentifier: String?
    public var flags: CodeSignatureFlags
    public var hashType: HashType = .sha256
    public var pageSizeLog2: UInt8 = 12
    public var codeLimit: UInt64
    public var execSegBase: UInt64 = 0
    public var execSegLimit: UInt64 = 0
    public var execSegFlags: UInt64 = 0
    /// Special slot hashes by slot number (1 = Info.plist, …).
    public var specialSlots: [UInt32: [UInt8]] = [:]
    /// One hash per page of the code, up to `codeLimit`.
    public var codeHashes: [[UInt8]] = []

    public init(identifier: String, teamIdentifier: String? = nil, flags: CodeSignatureFlags, codeLimit: UInt64) {
        self.identifier = identifier
        self.teamIdentifier = teamIdentifier
        self.flags = flags
        self.codeLimit = codeLimit
    }

    /// The highest special slot in use.
    public var specialSlotCount: Int { Int(specialSlots.keys.max() ?? 0) }

    public func encoded() -> [UInt8] {
        let headerSize = 88
        let ident = Array(identifier.utf8) + [0]
        let team = teamIdentifier.map { Array($0.utf8) + [0] } ?? []
        let nSpecial = specialSlotCount
        let identOffset = headerSize
        let teamOffset = team.isEmpty ? 0 : identOffset + ident.count
        let hashOffset = identOffset + ident.count + team.count + nSpecial * hashType.size
        let length = hashOffset + codeHashes.count * hashType.size
        var w = BlobWriter()
        w.u32(CodeSignatureMagic.codeDirectory)
        w.u32(UInt32(length))
        w.u32(Self.version)
        w.u32(flags.rawValue)
        w.u32(UInt32(hashOffset))
        w.u32(UInt32(identOffset))
        w.u32(UInt32(nSpecial))
        w.u32(UInt32(codeHashes.count))
        w.u32(codeLimit > UInt64(UInt32.max) ? UInt32.max : UInt32(codeLimit))
        w.u8(UInt8(hashType.size))
        w.u8(hashType.rawValue)
        w.u8(0) // platform
        w.u8(pageSizeLog2)
        w.u32(0) // spare2
        w.u32(0) // scatterOffset
        w.u32(UInt32(teamOffset))
        w.u32(0) // spare3
        w.u64(codeLimit > UInt64(UInt32.max) ? codeLimit : 0)
        w.u64(execSegBase)
        w.u64(execSegLimit)
        w.u64(execSegFlags)
        w.append(ident)
        w.append(team)
        // Special slots are stored in reverse: slot n sits n hashes before hashOffset.
        for slot in stride(from: nSpecial, through: 1, by: -1) {
            w.append(specialSlots[UInt32(slot)] ?? [UInt8](repeating: 0, count: hashType.size))
        }
        for h in codeHashes { w.append(h) }
        return w.bytes
    }

    /// Decodes a code directory blob.
    public init(blob b: [UInt8]) throws {
        guard b.count >= 44, b.be32(0) == CodeSignatureMagic.codeDirectory else { throw CodeSignatureError.malformed("code directory") }
        let version = b.be32(8)
        let hashOffset = Int(b.be32(16)), identOffset = Int(b.be32(20))
        let nSpecial = Int(b.be32(24)), nCode = Int(b.be32(28))
        let size = Int(b[36])
        guard let type = HashType(rawValue: b[37]), size == type.size else { throw CodeSignatureError.malformed("code directory hash type") }
        func cString(_ at: Int) -> String {
            guard at > 0, at < b.count else { return "" }
            let end = b[at...].firstIndex(of: 0) ?? b.count
            return String(decoding: b[at..<end], as: UTF8.self)
        }
        identifier = cString(identOffset)
        flags = CodeSignatureFlags(rawValue: b.be32(12))
        hashType = type
        pageSizeLog2 = b[39]
        codeLimit = UInt64(b.be32(32))
        if version >= 0x20200, b.count >= 52 {
            let t = Int(b.be32(48))
            teamIdentifier = t == 0 ? nil : cString(t)
        }
        if version >= 0x20300, b.count >= 64, b.be64(56) != 0 { codeLimit = b.be64(56) }
        if version >= 0x20400, b.count >= 88 {
            execSegBase = b.be64(64); execSegLimit = b.be64(72); execSegFlags = b.be64(80)
        }
        guard hashOffset + nCode * size <= b.count, hashOffset - nSpecial * size >= 0 else { throw CodeSignatureError.malformed("code directory hashes") }
        for slot in 1...max(nSpecial, 1) where slot <= nSpecial {
            let at = hashOffset - slot * size
            let h = Array(b[at..<(at + size)])
            if h.contains(where: { $0 != 0 }) { specialSlots[UInt32(slot)] = h }
        }
        codeHashes = (0..<nCode).map { Array(b[(hashOffset + $0 * size)..<(hashOffset + ($0 + 1) * size)]) }
    }
}

public enum CodeSignatureError: Error, Equatable, CustomStringConvertible {
    case malformed(String)
    case unsupported(String)
    case noSpace(String)
    case io(String)

    public var description: String {
        switch self {
        case .malformed(let what): "malformed \(what)"
        case .unsupported(let what): "unsupported: \(what)"
        case .noSpace(let what): "no room: \(what)"
        case .io(let what): what
        }
    }
}

/// Code requirements (TN3127): the designated requirement Ycode writes and
/// its text form, which a bundle's resource seal records for nested code.
public enum CodeRequirement {
    // Expression operators (Security `requirement.h`).
    static let opIdent: UInt32 = 2
    static let opAnchorHash: UInt32 = 4
    static let opAnd: UInt32 = 6
    static let opCDHash: UInt32 = 8
    /// `kSecDesignatedRequirementType`.
    static let designatedType: UInt32 = 3
    /// Certificate slots: the leaf is 0, the anchor −1.
    static let leafSlot: Int32 = 0

    static func data(_ d: [UInt8]) -> [UInt8] {
        var w = BlobWriter()
        w.u32(UInt32(d.count))
        w.append(d)
        while w.bytes.count % 4 != 0 { w.u8(0) }
        return w.bytes
    }

    /// One requirement blob around an expression.
    static func requirement(_ expression: [UInt8]) -> [UInt8] {
        var w = BlobWriter()
        w.u32(CodeSignatureMagic.requirement)
        w.u32(UInt32(12 + expression.count))
        w.u32(1) // kind: expression
        w.append(expression)
        return w.bytes
    }

    /// `identifier "<id>" and certificate leaf = H"<sha1 of the leaf>"`.
    public static func identifierAndLeaf(identifier: String, leafSHA1: [UInt8]) -> [UInt8] {
        var w = BlobWriter()
        w.u32(opAnd)
        w.u32(opIdent)
        w.append(data(Array(identifier.utf8)))
        w.u32(opAnchorHash)
        w.u32(UInt32(bitPattern: leafSlot))
        w.append(data(leafSHA1))
        return requirement(w.bytes)
    }

    /// A requirements set (`CSMAGIC_REQUIREMENTS`); empty for ad hoc code.
    public static func requirementsSet(designated: [UInt8]?) -> [UInt8] {
        var w = BlobWriter()
        w.u32(CodeSignatureMagic.requirements)
        guard let designated else {
            w.u32(12); w.u32(0)
            return w.bytes
        }
        w.u32(UInt32(12 + 8 + designated.count))
        w.u32(1)
        w.u32(designatedType)
        w.u32(20)
        w.append(designated)
        return w.bytes
    }

    /// The text of the designated requirement, as a resource seal records
    /// it for nested code: by certificate when signed with an identity,
    /// else by code directory hash.
    public static func text(identifier: String, leafSHA1: [UInt8]?, cdhash: [UInt8]) -> String {
        if let leafSHA1 {
            let escaped = identifier.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "identifier \"\(escaped)\" and certificate leaf = H\"\(leafSHA1.hexString)\""
        }
        return "cdhash H\"\(cdhash.hexString)\""
    }
}

/// Entitlements blobs: the XML property list and its DER form (Apple's
/// "DER entitlements": `[APPLICATION 16] { INTEGER 1, dictionary }` where a
/// dictionary is `[CONTEXT 16]` holding `SEQUENCE { UTF8String key, value }`
/// pairs sorted by key, arrays are SEQUENCEs, and booleans, integers and
/// strings use the universal types).
public enum EntitlementsBlob {
    public static func xml(_ e: Entitlements) throws -> [UInt8] {
        let plist = try [UInt8](e.xmlPropertyList())
        return wrap(CodeSignatureMagic.entitlements, plist)
    }

    public static func der(_ e: Entitlements) -> [UInt8] {
        wrap(CodeSignatureMagic.derEntitlements, derBody(e))
    }

    static func wrap(_ magic: UInt32, _ body: [UInt8]) -> [UInt8] {
        var w = BlobWriter()
        w.u32(magic)
        w.u32(UInt32(8 + body.count))
        w.append(body)
        return w.bytes
    }

    public static func derBody(_ e: Entitlements) -> [UInt8] {
        DER.tlv(0x70, DER.integer(1) + derDictionary(e))
    }

    static func derDictionary(_ d: [String: EntitlementValue]) -> [UInt8] {
        let pairs = d.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }.map { key in
            DER.sequence([DER.utf8String(key), derValue(d[key]!)])
        }
        return DER.tlv(0xB0, pairs.flatMap { $0 })
    }

    static func derValue(_ v: EntitlementValue) -> [UInt8] {
        switch v {
        case .string(let s): DER.utf8String(s)
        case .bool(let b): DER.boolean(b)
        case .integer(let i): DER.integer(i)
        case .real(let r): DER.utf8String(String(r))
        case .date(let d): DER.utf8String(ISO8601DateFormatter().string(from: d))
        case .data(let d): DER.octetString([UInt8](d))
        case .array(let a): DER.sequence(a.map(derValue))
        case .dictionary(let d): derDictionary(d)
        }
    }
}

/// The embedded signature SuperBlob.
public enum SuperBlob {
    public static func encode(_ blobs: [(slot: UInt32, blob: [UInt8])]) -> [UInt8] {
        var w = BlobWriter()
        let header = 12 + 8 * blobs.count
        let total = header + blobs.reduce(0) { $0 + $1.blob.count }
        w.u32(CodeSignatureMagic.embeddedSignature)
        w.u32(UInt32(total))
        w.u32(UInt32(blobs.count))
        var offset = header
        for b in blobs {
            w.u32(b.slot)
            w.u32(UInt32(offset))
            offset += b.blob.count
        }
        for b in blobs { w.append(b.blob) }
        return w.bytes
    }

    /// The blobs of a SuperBlob by slot.
    public static func decode(_ b: [UInt8]) throws -> [UInt32: [UInt8]] {
        guard b.count >= 12, b.be32(0) == CodeSignatureMagic.embeddedSignature else { throw CodeSignatureError.malformed("signature SuperBlob") }
        let count = Int(b.be32(8))
        guard 12 + count * 8 <= b.count else { throw CodeSignatureError.malformed("signature index") }
        var out: [UInt32: [UInt8]] = [:]
        for i in 0..<count {
            let slot = b.be32(12 + i * 8), offset = Int(b.be32(16 + i * 8))
            guard offset + 8 <= b.count else { throw CodeSignatureError.malformed("signature blob offset") }
            let length = Int(b.be32(offset + 4))
            guard length >= 8, offset + length <= b.count else { throw CodeSignatureError.malformed("signature blob length") }
            out[slot] = Array(b[offset..<(offset + length)])
        }
        return out
    }

    /// A CMS signature wrapped in a blob (empty for ad hoc code).
    public static func wrapper(_ cms: [UInt8]) -> [UInt8] { EntitlementsBlob.wrap(CodeSignatureMagic.blobWrapper, cms) }
}
