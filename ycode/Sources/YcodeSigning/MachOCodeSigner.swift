import Foundation

// Writes and reads the embedded code signature of Mach-O files (thin
// 64-bit, and universal files of them) without Apple's `codesign`, on
// macOS and Linux. Formats: CodeSignatureFormat.swift; Mach-O layout:
// Apple's open-source `<mach-o/loader.h>` and `<mach-o/fat.h>` (cctools,
// xnu). See specs/ide/signing.md §8 and docs/beta7/b7-signing.md.

/// Signs a code directory with a certificate (CMS, RFC 5652). Ad hoc
/// signing has no signer. `YcodeCodeSigner.CMSCodeSigner` implements it
/// with swift-crypto.
public protocol CodeSignatureSigner: Sendable {
    /// SHA-1 of the leaf certificate's DER (for the designated requirement).
    var leafCertificateSHA1: [UInt8] { get }
    /// The team: the leaf certificate's organizational unit.
    var teamIdentifier: String? { get }
    /// An upper bound on the size of the CMS signature `sign` returns.
    var maximumSignatureSize: Int { get }
    /// The CMS SignedData (DER) over the first code directory, with
    /// Apple's code-directory-hash attributes for all of them.
    func sign(codeDirectories: [[UInt8]], digests: SigningDigests) throws -> [UInt8]
}

/// What goes into one Mach-O file's signature besides its code.
public struct MachOSignatureInput: Sendable {
    public var identifier: String
    public var flags: CodeSignatureFlags
    public var entitlements: Entitlements?
    /// The bundle's Info.plist bytes (special slot 1), for a bundle's main executable.
    public var infoPlist: [UInt8]?
    /// The bundle's `_CodeSignature/CodeResources` bytes (special slot 3).
    public var codeResources: [UInt8]?

    public init(identifier: String, flags: CodeSignatureFlags = [], entitlements: Entitlements? = nil,
                infoPlist: [UInt8]? = nil, codeResources: [UInt8]? = nil) {
        self.identifier = identifier
        self.flags = flags
        self.entitlements = entitlements
        self.infoPlist = infoPlist
        self.codeResources = codeResources
    }
}

/// A signed Mach-O file and the hashes of its code directories.
public struct SignedMachO: Sendable {
    public var bytes: [UInt8]
    /// The code directory hash (SHA-256, the first 20 bytes) of each slice by CPU type.
    public var cdhashes: [(cpuType: UInt32, cdhash: [UInt8])]

    /// The slice a resource seal records for nested code: arm64, then
    /// x86_64, else the first.
    public var primaryCDHash: [UInt8] {
        (cdhashes.first { $0.cpuType == MachOLayout.cpuARM64 } ?? cdhashes.first { $0.cpuType == MachOLayout.cpuX86_64 } ?? cdhashes[0]).cdhash
    }
}

/// The parts of a thin 64-bit Mach-O that signing needs.
struct MachOLayout {
    static let magic64: UInt32 = 0xFEED_FACF
    static let fatMagic: UInt32 = 0xCAFE_BABE
    static let lcSegment64: UInt32 = 0x19
    static let lcCodeSignature: UInt32 = 0x1D
    static let mhExecute: UInt32 = 2
    static let cpuARM64: UInt32 = 0x0100_000C
    static let cpuX86_64: UInt32 = 0x0100_0007

    var cpuType: UInt32
    var fileType: UInt32
    var commandsEnd: Int
    /// Offset of the `__LINKEDIT` segment command, and its file range.
    var linkEditCommand: Int
    var linkEditFileOffset: UInt64
    var linkEditFileSize: UInt64
    var textFileOffset: UInt64 = 0
    var textFileSize: UInt64 = 0
    /// Offset of `LC_CODE_SIGNATURE`, and the signature's file range.
    var signatureCommand: Int?
    var signatureOffset: Int = 0
    var signatureSize: Int = 0
    /// The lowest file offset of a section's contents (room for load commands ends there).
    var firstSectionOffset: Int

    init(_ b: [UInt8]) throws {
        guard b.count >= 32, b.le32(0) == Self.magic64 else {
            if b.count >= 4, b.le32(0) == 0xFEED_FACE { throw CodeSignatureError.unsupported("32-bit Mach-O files") }
            throw CodeSignatureError.malformed("Mach-O header")
        }
        cpuType = b.le32(4)
        fileType = b.le32(12)
        let ncmds = Int(b.le32(16)), sizeofcmds = Int(b.le32(20))
        commandsEnd = 32 + sizeofcmds
        guard commandsEnd <= b.count else { throw CodeSignatureError.malformed("Mach-O load commands") }
        var linkEdit: (Int, UInt64, UInt64)?
        var firstSection = b.count
        var at = 32
        for _ in 0..<ncmds {
            guard at + 8 <= commandsEnd else { throw CodeSignatureError.malformed("Mach-O load command") }
            let cmd = b.le32(at), size = Int(b.le32(at + 4))
            guard size >= 8, at + size <= commandsEnd else { throw CodeSignatureError.malformed("Mach-O load command size") }
            if cmd == Self.lcSegment64 {
                let name = String(decoding: b[(at + 8)..<(at + 24)].prefix { $0 != 0 }, as: UTF8.self)
                let fileoff = b.le64(at + 40), filesize = b.le64(at + 48)
                if name == "__LINKEDIT" { linkEdit = (at, fileoff, filesize) }
                if name == "__TEXT" { textFileOffset = fileoff; textFileSize = filesize }
                let nsects = Int(b.le32(at + 64))
                for s in 0..<nsects {
                    let sect = at + 72 + s * 80
                    guard sect + 80 <= at + size else { break }
                    let offset = Int(b.le32(sect + 48))
                    let type = b.le32(sect + 64) & 0xFF
                    // Zero-fill sections (1, 12, 18) have no file contents.
                    if offset > 0 && ![1, 12, 18].contains(type) { firstSection = min(firstSection, offset) }
                }
            } else if cmd == Self.lcCodeSignature {
                signatureCommand = at
                signatureOffset = Int(b.le32(at + 8))
                signatureSize = Int(b.le32(at + 12))
            }
            at += size
        }
        guard let linkEdit else { throw CodeSignatureError.malformed("Mach-O file without __LINKEDIT") }
        (linkEditCommand, linkEditFileOffset, linkEditFileSize) = linkEdit
        firstSectionOffset = firstSection
    }

    /// Where the code ends and the signature starts.
    var codeLimit: Int {
        if signatureCommand != nil { return signatureOffset }
        return Int((linkEditFileOffset + linkEditFileSize + 15) / 16 * 16)
    }
}

public enum MachOCodeSigner {
    static let pageSize = 4096

    /// Signs a Mach-O file (thin or universal) and returns the new bytes.
    public static func sign(_ file: [UInt8], input: MachOSignatureInput, signer: CodeSignatureSigner?,
                            digests: SigningDigests = .builtIn) throws -> SignedMachO {
        guard file.count >= 8 else { throw CodeSignatureError.malformed("Mach-O header") }
        if file.be32(0) == MachOLayout.fatMagic { return try signUniversal(file, input: input, signer: signer, digests: digests) }
        let (bytes, cdhash, cpu) = try signThin(file, input: input, signer: signer, digests: digests)
        return SignedMachO(bytes: bytes, cdhashes: [(cpu, cdhash)])
    }

    /// The slices of a universal file: (cputype, cpusubtype, offset, size, align).
    static func slices(_ b: [UInt8]) throws -> [(cpu: UInt32, sub: UInt32, offset: Int, size: Int, align: UInt32)] {
        let n = Int(b.be32(4))
        guard n > 0, 8 + n * 20 <= b.count else { throw CodeSignatureError.malformed("universal header") }
        return try (0..<n).map { i in
            let at = 8 + i * 20
            let offset = Int(b.be32(at + 8)), size = Int(b.be32(at + 12))
            guard offset + size <= b.count else { throw CodeSignatureError.malformed("universal slice") }
            return (b.be32(at), b.be32(at + 4), offset, size, b.be32(at + 16))
        }
    }

    static func signUniversal(_ file: [UInt8], input: MachOSignatureInput, signer: CodeSignatureSigner?, digests: SigningDigests) throws -> SignedMachO {
        let parts = try slices(file)
        var signed: [(cpu: UInt32, sub: UInt32, bytes: [UInt8], align: UInt32)] = []
        var hashes: [(UInt32, [UInt8])] = []
        for p in parts {
            let (bytes, cdhash, _) = try signThin(Array(file[p.offset..<(p.offset + p.size)]), input: input, signer: signer, digests: digests)
            signed.append((p.cpu, p.sub, bytes, p.align))
            hashes.append((p.cpu, cdhash))
        }
        var w = BlobWriter()
        w.u32(MachOLayout.fatMagic)
        w.u32(UInt32(signed.count))
        var offset = max(parts.map(\.offset).min() ?? 0, 8 + 20 * signed.count)
        var offsets: [Int] = []
        for s in signed {
            let alignment = 1 << Int(min(s.align, 20))
            offset = (offset + alignment - 1) / alignment * alignment
            offsets.append(offset)
            w.u32(s.cpu); w.u32(s.sub); w.u32(UInt32(offset)); w.u32(UInt32(s.bytes.count)); w.u32(s.align)
            offset += s.bytes.count
        }
        var out = w.bytes
        for (i, s) in signed.enumerated() {
            if out.count < offsets[i] { out += [UInt8](repeating: 0, count: offsets[i] - out.count) }
            out += s.bytes
        }
        return SignedMachO(bytes: out, cdhashes: hashes)
    }

    static func signThin(_ original: [UInt8], input: MachOSignatureInput, signer: CodeSignatureSigner?,
                         digests: SigningDigests) throws -> (bytes: [UInt8], cdhash: [UInt8], cpu: UInt32) {
        let layout = try MachOLayout(original)
        let codeLimit = layout.codeLimit
        // Linker-signed and earlier signatures are replaced; the linker flag never carries over.
        var flags = input.flags.subtracting(.linkerSigned)
        if signer == nil { flags.insert(.adhoc) }
        let team = signer?.teamIdentifier
        var cd = CodeDirectory(identifier: input.identifier, teamIdentifier: team, flags: flags, codeLimit: UInt64(codeLimit))
        cd.execSegBase = layout.textFileOffset
        cd.execSegLimit = layout.textFileSize
        if layout.fileType == MachOLayout.mhExecute { cd.execSegFlags |= CodeDirectory.execSegMainBinary }
        let getTaskAllow = input.entitlements.map { $0["get-task-allow"]?.boolValue == true || $0["com.apple.security.get-task-allow"]?.boolValue == true } ?? false
        if getTaskAllow { cd.execSegFlags |= CodeDirectory.execSegAllowUnsigned }

        // The blobs other than the code directory and the CMS signature.
        let designated = signer.map { CodeRequirement.identifierAndLeaf(identifier: input.identifier, leafSHA1: $0.leafCertificateSHA1) }
        let requirements = CodeRequirement.requirementsSet(designated: designated)
        var blobs: [(slot: UInt32, blob: [UInt8])] = [(CodeSignatureSlot.requirements, requirements)]
        if let e = input.entitlements, !e.isEmpty {
            blobs.append((CodeSignatureSlot.entitlements, try EntitlementsBlob.xml(e)))
            blobs.append((CodeSignatureSlot.derEntitlements, EntitlementsBlob.der(e)))
        }
        for (slot, blob) in blobs { cd.specialSlots[slot] = digests.sha256(blob) }
        if let info = input.infoPlist { cd.specialSlots[CodeSignatureSlot.infoPlist] = digests.sha256(info) }
        if let resources = input.codeResources { cd.specialSlots[CodeSignatureSlot.resourceDirectory] = digests.sha256(resources) }
        let pages = (codeLimit + pageSize - 1) / pageSize
        cd.codeHashes = [[UInt8]](repeating: [UInt8](repeating: 0, count: 32), count: pages)
        let cdSize = cd.encoded().count

        // Room for the signature: the SuperBlob index, the blobs, and the CMS wrapper.
        let cmsRoom = signer?.maximumSignatureSize ?? 0
        let estimated = 12 + 8 * (blobs.count + 2) + cdSize + blobs.reduce(0) { $0 + $1.blob.count } + 8 + cmsRoom
        let reserved = (estimated + 15) / 16 * 16

        // Header changes: the signature command and __LINKEDIT's sizes.
        var b = Array(original.prefix(codeLimit))
        if b.count < codeLimit { b += [UInt8](repeating: 0, count: codeLimit - b.count) }
        if let at = layout.signatureCommand {
            b.setLE32(at + 12, UInt32(reserved))
        } else {
            guard layout.commandsEnd + 16 <= layout.firstSectionOffset else {
                throw CodeSignatureError.noSpace("the Mach-O header has no room for a signature load command; link with -headerpad")
            }
            let at = layout.commandsEnd
            b.setLE32(at, MachOLayout.lcCodeSignature)
            b.setLE32(at + 4, 16)
            b.setLE32(at + 8, UInt32(codeLimit))
            b.setLE32(at + 12, UInt32(reserved))
            b.setLE32(16, b.le32(16) + 1)
            b.setLE32(20, b.le32(20) + 16)
        }
        let linkEditSize = UInt64(codeLimit + reserved) - layout.linkEditFileOffset
        let segmentPage: UInt64 = layout.cpuType == MachOLayout.cpuARM64 ? 0x4000 : 0x1000
        b.setLE64(layout.linkEditCommand + 48, linkEditSize)
        b.setLE64(layout.linkEditCommand + 32, (linkEditSize + segmentPage - 1) / segmentPage * segmentPage)

        // Page hashes over the final header and code.
        cd.codeHashes = (0..<pages).map { p in
            digests.sha256(Array(b[(p * pageSize)..<min((p + 1) * pageSize, codeLimit)]))
        }
        let cdBlob = cd.encoded()
        let cms = try signer?.sign(codeDirectories: [cdBlob], digests: digests) ?? []
        guard cms.count <= cmsRoom else { throw CodeSignatureError.noSpace("the CMS signature is larger than estimated") }
        let superBlob = SuperBlob.encode([(CodeSignatureSlot.codeDirectory, cdBlob)] + blobs + [(CodeSignatureSlot.signature, SuperBlob.wrapper(cms))])
        precondition(superBlob.count <= reserved, "signature size estimate")
        b += superBlob
        b += [UInt8](repeating: 0, count: reserved - superBlob.count)
        return (b, Array(digests.sha256(cdBlob).prefix(20)), layout.cpuType)
    }
}

/// The signature of one slice, as read back.
public struct MachOSignatureInfo: Sendable {
    public var cpuType: UInt32
    public var codeDirectory: CodeDirectory
    public var codeDirectoryBlob: [UInt8]
    public var blobs: [UInt32: [UInt8]]
    /// The CMS signature (empty for ad hoc code).
    public var cms: [UInt8]
    public var cdhash: [UInt8]
    /// Pages whose hash does not match the code (empty when intact).
    public var badPages: [Int]

    public var entitlements: Entitlements? {
        guard let blob = blobs[CodeSignatureSlot.entitlements], blob.count > 8 else { return nil }
        return try? Entitlements.fromPropertyList(Data(blob[8...]))
    }

    /// Whether a special slot's hash matches `bytes`.
    public func slotMatches(_ slot: UInt32, _ bytes: [UInt8], digests: SigningDigests = .builtIn) -> Bool {
        codeDirectory.specialSlots[slot] == digests.sha256(bytes)
    }
}

public enum MachOSignatureReader {
    /// The signature of each slice, with its page hashes checked.
    public static func read(_ file: [UInt8], digests: SigningDigests = .builtIn) throws -> [MachOSignatureInfo] {
        guard file.count >= 8 else { throw CodeSignatureError.malformed("Mach-O header") }
        if file.be32(0) == MachOLayout.fatMagic {
            return try MachOCodeSigner.slices(file).map { try readThin(Array(file[$0.offset..<($0.offset + $0.size)]), digests: digests) }
        }
        return [try readThin(file, digests: digests)]
    }

    static func readThin(_ b: [UInt8], digests: SigningDigests) throws -> MachOSignatureInfo {
        let layout = try MachOLayout(b)
        guard layout.signatureCommand != nil, layout.signatureOffset + layout.signatureSize <= b.count else {
            throw CodeSignatureError.malformed("Mach-O file without a code signature")
        }
        let blobs = try SuperBlob.decode(Array(b[layout.signatureOffset..<(layout.signatureOffset + layout.signatureSize)]))
        guard let cdBlob = blobs[CodeSignatureSlot.codeDirectory] else { throw CodeSignatureError.malformed("signature without a code directory") }
        let cd = try CodeDirectory(blob: cdBlob)
        let page = 1 << Int(cd.pageSizeLog2)
        let limit = Int(cd.codeLimit)
        var bad: [Int] = []
        for (i, h) in cd.codeHashes.enumerated() {
            let start = i * page, end = min(start + page, limit)
            guard start < end, end <= b.count else { bad.append(i); continue }
            let bytes = Array(b[start..<end])
            let actual = cd.hashType == .sha256 ? digests.sha256(bytes) : digests.sha1(bytes)
            if actual != h { bad.append(i) }
        }
        let wrapper = blobs[CodeSignatureSlot.signature] ?? []
        let hash = cd.hashType == .sha256 ? digests.sha256(cdBlob) : digests.sha1(cdBlob)
        return MachOSignatureInfo(cpuType: layout.cpuType, codeDirectory: cd, codeDirectoryBlob: cdBlob, blobs: blobs,
                                  cms: wrapper.count > 8 ? Array(wrapper[8...]) : [], cdhash: Array(hash.prefix(20)), badPages: bad)
    }
}
