// Signing the app Run installs on a Ycode simulator (docs/E2E-LINUX.md):
// simulator apps are signed ad hoc ("Sign to Run Locally"). The build signs
// the app itself (swift-build's CodeSign task runs `ycode codesign` through
// B7-SIGNBUILD's CodesignHook); this step checks that signature and, for a
// build that did not sign, signs the product with B7-SIGNBUILD's
// `ProductSigner`, as the build's own Sign step would have.

import Foundation
import YcodeCodeSigner
import YcodeSigning

/// What signed an app, for the console.
public struct ShellIOSSignResult: Equatable, Sendable {
    /// The items signed, nested code first ("Frameworks/X.framework", then "").
    public var items: [String]
    /// The identity's name ("Sign to Run Locally" for ad hoc).
    public var identity: String
    /// The build had signed the app already.
    public var signedByBuild: Bool
}

/// Signs an app bundle for a run on a Ycode simulator.
public protocol ShellIOSAppSigner: Sendable {
    func sign(app: URL, settings: [String: String]) throws -> ShellIOSSignResult
}

/// An app whose signature already verifies (the build's Sign step) is left
/// as it is; any other goes through `ProductSigner` (ad hoc on a simulator SDK).
public struct ShellIOSProductSigner: ShellIOSAppSigner {
    public init() {}

    public func sign(app: URL, settings: [String: String]) throws -> ShellIOSSignResult {
        if SignatureVerifier.check(app).isValid {
            return ShellIOSSignResult(items: [], identity: ShellIOSSigning.adHocName, signedByBuild: true)
        }
        let r = ProductSigner().sign(ProductSigningRequest(product: app, settings: settings, debuggable: true))
        guard r.status == .signed else {
            let why = r.issues.map(\.message).joined(separator: "; ")
            throw ShellIOSSignFailure(description: "\(app.lastPathComponent) was not signed" + (why.isEmpty ? "" : ": " + why))
        }
        let check = SignatureVerifier.check(app)
        guard check.isValid else {
            throw ShellIOSSignFailure(description: "the signature of \(app.lastPathComponent) does not verify: " + check.problems.joined(separator: "; "))
        }
        return ShellIOSSignResult(items: r.items.map(\.path), identity: r.identityName ?? ShellIOSSigning.adHocName, signedByBuild: false)
    }
}

public struct ShellIOSSignFailure: Error, CustomStringConvertible, Sendable {
    public var description: String
}

public enum ShellIOSSigning {
    /// The ad hoc identity's name, as the build log shows it.
    public static let adHocName = "Sign to Run Locally"

    /// The signer Run uses.
    public static let signer: any ShellIOSAppSigner = ShellIOSProductSigner()

    /// The settings `ProductSigner` reads for a simulator app built from
    /// `project` (an `.xcodeproj` path); it defaults the others.
    public static func settings(app: URL, project: String, bundleID: String?) -> [String: String] {
        let projectURL = URL(fileURLWithPath: project)
        let dir = projectURL.deletingLastPathComponent().path
        var s = ["TARGET_NAME": app.deletingPathExtension().lastPathComponent,
                 "PROJECT_NAME": projectURL.deletingPathExtension().lastPathComponent,
                 "PROJECT_DIR": dir, "SRCROOT": dir,
                 "CODE_SIGNING_ALLOWED": "YES", "CODE_SIGN_IDENTITY": "-",
                 "SDK_NAME": "iphonesimulator", "PLATFORM_NAME": "iphonesimulator",
                 "PRODUCT_TYPE": "com.apple.product-type.application", "WRAPPER_EXTENSION": "app"]
        if let bundleID { s["PRODUCT_BUNDLE_IDENTIFIER"] = bundleID }
        return s
    }

    /// The console line for a result.
    public static func line(_ r: ShellIOSSignResult, app: String) -> String {
        r.signedByBuild ? "Signed \(app) (\(r.identity), by the build)\n" : "Signed \(app) (\(r.identity), \(r.items.count) item\(r.items.count == 1 ? "" : "s"))\n"
    }
}
