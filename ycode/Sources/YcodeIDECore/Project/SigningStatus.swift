import Foundation
import YcodeSigning

// B7-SIGNBUILD: the Signing section's platform boxes driven by the real
// resolver (`ProvisioningResolver`, specs/ide/signing.md §2–§4, §10.5),
// for both IDEs. The boxes `signingBoxes(target:configuration:)` gives
// are the settings alone; with a `SigningEnvironment` the certificate,
// profile and status come from the identities and profiles on the
// computer, with signing.md §7's texts. UI-free.

/// Where the Signing section's identities and profiles come from: the
/// user's (keychain on macOS, Ycode's identity store on Linux, the
/// installed profiles), loaded once and kept until `reload()` (Settings ▸
/// Accounts calls it after an import). Test processes get an empty
/// environment unless a test sets one, so no test reads the user's keychain.
public final class SigningStatusSource: @unchecked Sendable {
    public static let shared = SigningStatusSource()

    private let lock = NSLock()
    private var cached: SigningEnvironment?
    /// Set by tests (and by Settings ▸ Accounts after an import, through `reload`).
    public var override: SigningEnvironment? {
        get { lock.lock(); defer { lock.unlock() }; return overrideValue }
        set { lock.lock(); overrideValue = newValue; cached = nil; lock.unlock() }
    }
    private var overrideValue: SigningEnvironment?

    public init() {}

    /// The environment the boxes use.
    public var environment: SigningEnvironment {
        lock.lock()
        defer { lock.unlock() }
        if let overrideValue { return overrideValue }
        if let cached { return cached }
        let made: SigningEnvironment
        if IDEProcess.isTestProcess {
            made = SigningEnvironment(identities: { [] }, profiles: { [] })
        } else {
            let user = SigningEnvironment.user()
            let identities = OnceValue(user.identities), profiles = OnceValue(user.profiles)
            made = SigningEnvironment(identities: { identities.value }, profiles: { profiles.value })
        }
        cached = made
        return made
    }

    /// Forgets what was loaded; the next draw reads the identities and profiles again.
    public func reload() {
        lock.lock()
        cached = nil
        lock.unlock()
    }

    /// A value computed on first use.
    final class OnceValue<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private let make: @Sendable () -> T
        private var stored: T?
        init(_ make: @escaping @Sendable () -> T) { self.make = make }
        var value: T {
            lock.lock()
            defer { lock.unlock() }
            if let stored { return stored }
            let v = make()
            stored = v
            return v
        }
    }
}

extension ProjectEditorModel {
    /// The SDK a box's platform signs for (device SDKs: Ycode shows the
    /// device status, as the reference does for its platform boxes).
    public static func signingSDK(platform: String) -> String {
        switch platform {
        case "macOS": "macosx"
        case "visionOS": "xros"
        case "tvOS": "appletvos"
        case "watchOS": "watchos"
        default: "iphoneos"
        }
    }

    /// The boxes with the resolver's answer: the chosen certificate's name
    /// (automatic signing; the pop-up's kind otherwise), the profile, and
    /// the first error (red) or the warnings (yellow) as the Status row.
    /// A Mac box that signs to run locally, and a box without a team (the
    /// no-team warning), are as `signingBoxes(target:configuration:)` gives them.
    public func signingBoxes(target: String, configuration: String, environment: SigningEnvironment) -> [SigningBox] {
        let boxes = signingBoxes(target: target, configuration: configuration)
        guard let s = resolve(target: target, configuration: configuration)?.settings else { return boxes }
        let team = s["DEVELOPMENT_TEAM"]
        guard !team.isEmpty else { return boxes }
        let auto = s["CODE_SIGN_STYLE"] != "Manual"
        let bundleID = s["PRODUCT_BUNDLE_IDENTIFIER"]
        let expansion = ["PRODUCT_BUNDLE_IDENTIFIER": bundleID, "PRODUCT_NAME": s["PRODUCT_NAME"], "TARGET_NAME": target,
                         "DEVELOPMENT_TEAM": team]
        var entitlements: YcodeSigning.Entitlements?
        if let url = entitlementsURL(target: target, configuration: configuration), let data = FileManager.default.contents(atPath: url.path),
           let e = try? YcodeSigning.Entitlements.fromPropertyList(data) {
            entitlements = e.mapValues { Self.expand($0, expansion) }
        }
        return boxes.map { box in
            guard box.provisioningProfile != Self.noProfileRequiredTitle else { return box }
            let set = s["CODE_SIGN_IDENTITY"]
            let identity = set.isEmpty || (set == "-" && box.platform != "macOS") ? "Apple Development" : set
            let request = SigningRequest(targetName: target, identity: identity, style: auto ? .automatic : .manual, team: team,
                                         bundleIdentifier: bundleID, profileSpecifier: s["PROVISIONING_PROFILE_SPECIFIER"],
                                         profileUUID: s["PROVISIONING_PROFILE"], profileSupport: box.platform == "macOS" ? .optional : .required,
                                         projectEntitlements: entitlements, sdk: Self.signingSDK(platform: box.platform), debuggable: true)
            let r = ProvisioningResolver.resolve(request, environment: environment)
            var b = box
            if let error = r.errors.first {
                b.status = [error]
                b.statusIsError = true
                if auto { b.provisioningProfile = "None" }
                return b
            }
            b.status = r.warnings
            b.statusIsError = false
            if let p = r.profile { b.provisioningProfile = auto ? Self.managedProfileTitle : p.name }
            else if box.platform == "macOS" { b.provisioningProfile = Self.noProfileRequiredTitle }
            if auto, let name = r.identityName, r.identityHash != "-" { b.certificate = name }
            return b
        }
    }

    /// `$(NAME)` and `${NAME}` in entitlement strings.
    static func expand(_ v: YcodeSigning.EntitlementValue, _ settings: [String: String]) -> YcodeSigning.EntitlementValue {
        switch v {
        case .string(var text):
            for (k, value) in settings {
                text = text.replacingOccurrences(of: "$(\(k))", with: value).replacingOccurrences(of: "${\(k)}", with: value)
            }
            return .string(text)
        case .array(let a): return .array(a.map { expand($0, settings) })
        case .dictionary(let d): return .dictionary(d.mapValues { expand($0, settings) })
        default: return v
        }
    }
}
