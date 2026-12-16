import Foundation
import YcodeCodeSigner
import YcodeSigning

extension ExportSigningEnvironment {
    /// The user's identities and profiles for an export, from B7-SIGNBUILD's
    /// `ProductSigningEnvironment`: Ycode's identity store (both platforms,
    /// signed by Ycode's signer) and, on macOS, the keychain (signed by
    /// `codesign`); the installed profiles.
    public static func user(_ product: ProductSigningEnvironment = .user(), now: Date = Date()) -> ExportSigningEnvironment {
        let ids = product.signing.identities().map { id in
            ExportIdentity(identity: id, signer: try? product.loadSigner(id))
        }
        return ExportSigningEnvironment(identities: ids, profiles: product.signing.profiles(), digests: CodeSignerDigests.crypto, now: now)
    }
}
