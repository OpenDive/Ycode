import Foundation
import YcodeSigning

// Signing a built product as a build step (specs/ide/signing.md §10,
// docs/beta7/b7-signbuild.md "Contract"). One call takes the product,
// the target's expanded build settings and its entitlements, chooses the
// identity and profile with `ProvisioningResolver` (signing.md §2–§4),
// signs nested code first and the product last, embeds the profile, and
// returns the build log's Sign step and its issues.
//
// Where it runs:
// - Linux, swift-build engine: swift-build plans the signing tasks itself
//   and runs `$(CODESIGN)`; `CodesignHook` (YcodeBuild) points that at
//   `ycode codesign`, whose codesign-compatible mode
//   (`CodesignCompatibility`) calls this signer for each task.
// - Any engine, after the build (a build with `CODE_SIGNING_ALLOWED=NO`,
//   re-signing for export, B7-ARCHIVE): call `ProductSigner.sign`.
// - macOS, xcodebuild: xcodebuild signs with Apple's codesign; Ycode only
//   reads its log (the Sign rows and issues).

/// What to sign and how the target is set up.
public struct ProductSigningRequest: Sendable {
    /// The product: an `.app`, `.appex`, `.framework`, `.xctest`, … bundle
    /// or a single Mach-O file (a command-line tool, a dylib).
    public var product: URL
    /// The target's build settings with `$(…)` already expanded (what
    /// `xcodebuild -showBuildSettings` prints). Read: `TARGET_NAME`,
    /// `PROJECT_NAME`, `PROJECT_DIR`/`SRCROOT`, `CODE_SIGNING_ALLOWED`,
    /// `CODE_SIGNING_REQUIRED`, `CODE_SIGN_IDENTITY`, `CODE_SIGN_STYLE`,
    /// `DEVELOPMENT_TEAM`, `PRODUCT_BUNDLE_IDENTIFIER`,
    /// `PROVISIONING_PROFILE_SPECIFIER`, `PROVISIONING_PROFILE`,
    /// `CODE_SIGN_ENTITLEMENTS`, `OTHER_CODE_SIGN_FLAGS`,
    /// `ENABLE_HARDENED_RUNTIME`, `SDK_NAME` (else `PLATFORM_NAME`),
    /// `SDK_VARIANT`, `PRODUCT_TYPE`, `MACH_O_TYPE`, `WRAPPER_EXTENSION`.
    public var settings: [String: String]
    /// The target's entitlements. nil: read the `CODE_SIGN_ENTITLEMENTS`
    /// file (relative to `PROJECT_DIR`) and expand the settings in its
    /// values, as swift-build does; `$(AppIdentifierPrefix)` and
    /// `$(TeamIdentifierPrefix)` are filled in from the resolver's answer.
    public var entitlements: Entitlements?
    /// Entitlements for nested bundles, keyed by the path inside the
    /// product (`PlugIns/Widget.appex`). Nested code without an entry
    /// keeps the entitlements of its existing signature (it was signed by
    /// its own target's step, as `codesign --preserve-metadata=entitlements`).
    public var nestedEntitlements: [String: Entitlements]
    /// Builds for running are debuggable (`get-task-allow`); archives are not.
    public var debuggable: Bool

    public init(product: URL, settings: [String: String], entitlements: Entitlements? = nil,
                nestedEntitlements: [String: Entitlements] = [:], debuggable: Bool = true) {
        self.product = product
        self.settings = settings
        self.entitlements = entitlements
        self.nestedEntitlements = nestedEntitlements
        self.debuggable = debuggable
    }
}

/// One signing error or warning, with the texts of signing.md §7.
public struct SigningIssue: Equatable, Sendable {
    public enum Severity: String, Sendable { case error, warning }
    public var severity: Severity
    public var message: String

    public init(_ severity: Severity, _ message: String) {
        self.severity = severity
        self.message = message
    }

    /// The issue as a build-log line (`specs/ide/build.md` §Diagnostics):
    /// `error: <message>` / `warning: <message>`.
    public var line: String { "\(severity.rawValue): \(message)" }
}

/// What the step did.
public struct ProductSigningResult: Sendable {
    public enum Status: Equatable, Sendable {
        /// Signed (ad hoc or with an identity).
        case signed
        /// Not signed, on purpose: `CODE_SIGNING_ALLOWED=NO`, or no identity.
        case skipped
        /// Not signed because of an error (see `issues`).
        case failed
    }

    public var status: Status
    /// "Sign to Run Locally" for ad hoc, else the certificate's common name.
    public var identityName: String?
    /// `-` for ad hoc, else the certificate's SHA-1 (upper-case hex).
    public var identityHash: String?
    /// The embedded profile (`embedded.mobileprovision`, or
    /// `embedded.provisionprofile` on the Mac).
    public var profile: ProvisioningProfile?
    /// The entitlements signed into the product's code signature.
    public var signedEntitlements: Entitlements
    /// Simulator builds: the entitlements the executable's
    /// `__TEXT,__entitlements` section must hold (the simulator reads them
    /// there, not from the signature; `specs/simulator/app-install-launch.md`
    /// §4.5). The section is linked in at link time; see `simulatedEntitlementsPlist`.
    public var simulatedEntitlements: Entitlements
    /// Every signed item in order, nested code first.
    public var items: [SignedItem]
    public var issues: [SigningIssue]
    /// The build log's Sign step, in xcodebuild's form so both IDEs' logs
    /// show a "Sign <product>" row under "Signing" (BuildLogTitles):
    /// `CodeSign <path> (in target 'T' from project 'P')`, then indented
    /// `cd`, `Signing Identity:`, `Provisioning Profile:` and the command.
    /// Issue lines are not included (see `issueLines`). Empty when skipped.
    public var logLines: [String]

    public init(status: Status, identityName: String? = nil, identityHash: String? = nil, profile: ProvisioningProfile? = nil,
                signedEntitlements: Entitlements = [:], simulatedEntitlements: Entitlements = [:], items: [SignedItem] = [],
                issues: [SigningIssue] = [], logLines: [String] = []) {
        self.status = status
        self.identityName = identityName
        self.identityHash = identityHash
        self.profile = profile
        self.signedEntitlements = signedEntitlements
        self.simulatedEntitlements = simulatedEntitlements
        self.items = items
        self.issues = issues
        self.logLines = logLines
    }

    /// The issues as build-log lines (`error: …`, `warning: …`).
    public var issueLines: [String] { issues.map(\.line) }
    /// Whether the build must stop: the step failed.
    public var failed: Bool { status == .failed }
    /// The `<product>-Simulated.xcent` property list (XML) for linking
    /// into `__TEXT,__entitlements` with
    /// `-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker <file>`;
    /// nil when there are none.
    public var simulatedEntitlementsPlist: Data? {
        simulatedEntitlements.isEmpty ? nil : try? simulatedEntitlements.xmlPropertyList()
    }
}

/// Where identities, their private keys and profiles come from.
public struct ProductSigningEnvironment: Sendable {
    /// Identities (public parts) and installed profiles for the resolver.
    public var signing: SigningEnvironment
    /// The private key for an identity the resolver chose (by SHA-1).
    /// nil: Ycode holds no key for it (a macOS keychain identity), and
    /// `codesignTool` signs instead.
    public var loadSigner: @Sendable (_ identity: SigningIdentity) throws -> (any CodeSignatureSigner)?
    /// Apple's `codesign`, for keychain identities on macOS; nil elsewhere.
    public var codesignTool: String?

    public init(signing: SigningEnvironment, loadSigner: @escaping @Sendable (_ identity: SigningIdentity) throws -> (any CodeSignatureSigner)?,
                codesignTool: String? = nil) {
        self.signing = signing
        self.loadSigner = loadSigner
        self.codesignTool = codesignTool
    }

    /// The user's identities and profiles: on macOS the keychain's
    /// identities (signed by `/usr/bin/codesign`) and those in Ycode's
    /// identity store; on Linux Ycode's identity store
    /// (`YcodeIdentityStore`). Profiles: `ProfileStore`'s folders.
    public static func user(store: YcodeIdentityStore = .user(), environment: [String: String] = ProcessInfo.processInfo.environment)
        -> ProductSigningEnvironment {
        let dirs = ProfileStore.directories(environment: environment)
        #if os(macOS)
        let tool: String? = CodesignCommand.codesign
        let keychain: @Sendable () -> [SigningIdentity] = { Keychain.identities() }
        #else
        let tool: String? = nil
        let keychain: @Sendable () -> [SigningIdentity] = { [] }
        #endif
        let signing = SigningEnvironment(identities: { store.identities() + keychain() }, profiles: { ProfileStore.load(directories: dirs) })
        return ProductSigningEnvironment(signing: signing, loadSigner: { identity in
            store.contains(identity.hash) ? try store.signer(for: identity.hash) : nil
        }, codesignTool: tool)
    }
}

/// Signs built products. See the file header and signing.md §10.
public struct ProductSigner: Sendable {
    public var environment: ProductSigningEnvironment
    /// Digests for Ycode's own signer.
    public var digests: SigningDigests

    public init(environment: ProductSigningEnvironment = .user(), digests: SigningDigests = CodeSignerDigests.crypto) {
        self.environment = environment
        self.digests = digests
    }

    /// Signs `request.product` in place and reports what it did. Never
    /// throws: failures are `.failed` with an error issue.
    public func sign(_ request: ProductSigningRequest) -> ProductSigningResult {
        ProductSigningStep(request: request, environment: environment, digests: digests).run()
    }

    /// What `sign` would use, without touching the product (which need not
    /// exist yet): the identity, the profile, the signed and simulated
    /// entitlements and the issues, with `status` `.signed` (would sign),
    /// `.skipped` or `.failed`. A build that links the simulated
    /// entitlements itself (`LD_ENTITLEMENTS_SECTION`) asks this before linking.
    public func resolve(_ request: ProductSigningRequest) -> ProductSigningResult {
        ProductSigningStep(request: request, environment: environment, digests: digests, resolveOnly: true).run()
    }
}
