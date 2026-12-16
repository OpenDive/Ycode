import Foundation
import YcodeCodeSigner
import YcodeProject
import YcodeSettings
import YcodeSigning

/// Signing as a build step where swift-build cannot sign
/// (specs/ide/signing.md §10.2, Linux route). swift-build's signing
/// pipeline turns entitlements into DER with a fixed `/usr/bin/derq`, a
/// macOS tool; without it every signing build fails before signing. On
/// such a host (or with `YCODE_SIGN_AFTER_BUILD=YES`) a build that allows
/// signing runs like this:
///
/// 1. Before the build, each executable target's settings are resolved
///    (`ProjectSettingsBuilder`) and `ProductSigner.resolve` gives its
///    simulated entitlements; for a simulator build they are written to
///    `<derived>/YcodeSigning/<target>.entitlements` and linked into
///    `__TEXT,__entitlements` through `LD_ENTITLEMENTS_SECTION` (the setting
///    swift-build's own simulator signing uses), one macro per target.
/// 2. swift-build builds with `CODE_SIGNING_ALLOWED=NO`.
/// 3. After a successful build each target's product in the products folder
///    is signed by `ProductSigner` (nested code inside out, the profile
///    embedded on devices); its Sign row and issues join the build's.
///
/// `CODE_SIGNING_ALLOWED=NO` on the command line, and a `CODESIGN` set
/// there, leave the build alone.
public enum PostBuildSigning {
    public static let settingName = "YCODE_SIGN_AFTER_BUILD"
    public static let derq = "/usr/bin/derq"
    static let macroPrefix = "YCODE_SIMULATED_ENTITLEMENTS_"

    static func last(_ name: String, _ settings: [(String, String)]) -> String? { settings.last { $0.0 == name }?.1 }

    /// Whether this build signs after swift-build.
    public static func applies(_ request: BuildRequest, environment: [String: String] = ProcessInfo.processInfo.environment,
                               derqExists: Bool = FileManager.default.isExecutableFile(atPath: derq)) -> Bool {
        guard [.build, .buildForTesting, .test].contains(request.action) else { return false }
        if case .package = request.container { return false }
        guard last("CODE_SIGNING_ALLOWED", request.settings) != "NO", last("CODESIGN", request.settings) == nil else { return false }
        if let v = last(settingName, request.settings) ?? environment[settingName] { return v == "YES" }
        return !derqExists
    }

    /// The SDK the request builds for, when it says (`SDKROOT`, else the destination).
    static func sdk(_ request: BuildRequest) -> String? {
        if let s = last("SDKROOT", request.settings), !s.isEmpty, !s.contains("/") { return s }
        guard let d = request.destination?.lowercased() else { return nil }
        let simulator = d.contains("simulator")
        for (name, device, sim) in [("ios", "iphoneos", "iphonesimulator"), ("tvos", "appletvos", "appletvsimulator"),
                                    ("watchos", "watchos", "watchsimulator"), ("visionos", "xros", "xrsimulator"), ("xros", "xros", "xrsimulator")]
        where d.contains("platform=\(name)") || d.contains("/platform=\(name)") {
            return simulator ? sim : device
        }
        return d.contains("macos") ? "macosx" : nil
    }

    /// One target of the build, its settings as `ProductSigner` reads them.
    struct Target {
        var name: String
        var productType: String
        var settings: [String: String]

        /// The product's file name in the products folder.
        var productFileName: String? {
            let base = settings["PRODUCT_NAME"].flatMap { $0.isEmpty ? nil : $0 } ?? name
            let ext: String
            switch productType {
            case "com.apple.product-type.application", "com.apple.product-type.application.watchapp2",
                 "com.apple.product-type.application.watchapp2-container", "com.apple.product-type.application.on-demand-install-capable":
                ext = "app"
            case "com.apple.product-type.app-extension", "com.apple.product-type.extensionkit-extension",
                 "com.apple.product-type.watchkit2-extension", "com.apple.product-type.app-extension.messages":
                ext = "appex"
            case "com.apple.product-type.framework": ext = "framework"
            case "com.apple.product-type.bundle.unit-test", "com.apple.product-type.bundle.ui-testing": ext = "xctest"
            case "com.apple.product-type.tool": ext = ""
            default: return nil
            }
            if let w = settings["WRAPPER_EXTENSION"], !w.isEmpty, !ext.isEmpty { return "\(base).\(w)" }
            return ext.isEmpty ? base : "\(base).\(ext)"
        }

        var isExecutable: Bool {
            ["app", "appex"].contains((productFileName as NSString?)?.pathExtension ?? "") || productType == "com.apple.product-type.tool"
        }
    }

    /// The settings `ProductSigner` reads, resolved for every native target
    /// of the project(s) in the request.
    static func targets(_ request: BuildRequest, projects: [URL], sdk: String?) -> [Target] {
        let configuration = request.configuration ?? "Debug"
        var overrides: [String: String] = [:]
        for (k, v) in request.settings { overrides[k] = v }
        if let sdk { overrides["SDKROOT"] = sdk }
        var out: [Target] = []
        for url in projects {
            guard let proj = try? PBXProj(contentsOf: url) else { continue }
            var builder = ProjectSettingsBuilder(proj: proj, xcodeprojURL: url)
            builder.overrides = overrides
            let projectDir = proj.projectDirectory(xcodeprojURL: url).path
            for t in proj.targets where t.isa == "PBXNativeTarget" {
                guard let name = t.string("name"), let resolved = try? builder.resolve(target: name, configuration: configuration) else { continue }
                var s: [String: String] = [:]
                for k in ["CODE_SIGNING_ALLOWED", "CODE_SIGNING_REQUIRED", "CODE_SIGN_IDENTITY", "CODE_SIGN_STYLE", "DEVELOPMENT_TEAM",
                          "PRODUCT_BUNDLE_IDENTIFIER", "PROVISIONING_PROFILE_SPECIFIER", "PROVISIONING_PROFILE", "CODE_SIGN_ENTITLEMENTS",
                          "OTHER_CODE_SIGN_FLAGS", "ENABLE_HARDENED_RUNTIME", "PRODUCT_NAME", "WRAPPER_EXTENSION", "MACH_O_TYPE",
                          "SDK_VARIANT", "CODE_SIGNING_REQUIRES_TEAM", "PROVISIONING_PROFILE_REQUIRED"] {
                    let v = resolved.settings.value(k)
                    if !v.isEmpty { s[k] = v }
                }
                s["TARGET_NAME"] = name
                s["PROJECT_NAME"] = url.deletingPathExtension().lastPathComponent
                s["PROJECT_DIR"] = projectDir
                s["SRCROOT"] = projectDir
                let type = t.string("productType") ?? ""
                s["PRODUCT_TYPE"] = type
                if let sdk { s["SDK_NAME"] = sdk; s["PLATFORM_NAME"] = sdk }
                // The SDKs' defaults when the project names no identity: simulators sign to
                // run locally; devices with automatic signing use "Apple Development" (signing.md §10.2).
                if (s["CODE_SIGN_IDENTITY"] ?? "").isEmpty, let sdk, sdk != "macosx" {
                    let platform = SigningPlatform(sdk: sdk, variant: s["SDK_VARIANT"])
                    if platform.isSimulator { s["CODE_SIGN_IDENTITY"] = "-" }
                    else if s["CODE_SIGN_STYLE"] != "Manual" { s["CODE_SIGN_IDENTITY"] = "Apple Development" }
                }
                out.append(Target(name: name, productType: type, settings: s))
            }
        }
        return out
    }

    /// The macro that names a target's entitlements file (target names may hold any character).
    static func macro(for target: String) -> String {
        macroPrefix + String(target.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "_" })
    }

    /// Before the build: the overrides (`CODE_SIGNING_ALLOWED=NO`; on a
    /// simulator, `LD_ENTITLEMENTS_SECTION` and one macro per target with
    /// entitlements) and the entitlements files they name.
    public static func overrides(_ request: BuildRequest, projects: [URL], derived: URL,
                                 signer: ProductSigner = ProductSigner()) -> [(String, String)] {
        var out = [("CODE_SIGNING_ALLOWED", "NO")]
        guard let sdk = sdk(request), SigningPlatform(sdk: sdk, variant: nil).isSimulator else { return out }
        let dir = derived.appendingPathComponent("YcodeSigning")
        var any = false
        for t in targets(request, projects: projects, sdk: sdk) where t.isExecutable {
            let product = derived.appendingPathComponent("Products").appendingPathComponent(t.productFileName ?? t.name)
            let r = signer.resolve(ProductSigningRequest(product: product, settings: t.settings))
            guard r.status == .signed, !r.simulatedEntitlements.isEmpty, let data = r.simulatedEntitlementsPlist else { continue }
            let file = dir.appendingPathComponent("\(t.name).entitlements")
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if FileManager.default.contents(atPath: file.path) != data { try data.write(to: file, options: .atomic) }
            } catch { continue }
            out.append((macro(for: t.name), file.path))
            any = true
        }
        if any { out.append(("LD_ENTITLEMENTS_SECTION", "$(\(macroPrefix)$(TARGET_NAME:c99extidentifier))")) }
        return out
    }

    /// The products folder of a build (`<derived>/Products` or `<derived>/Build/Products`, then `<config>-<sdk>` or `<config>`).
    static func productsFolder(derived: URL, configuration: String, sdk: String?) -> URL? {
        let fm = FileManager.default
        for base in [derived.appendingPathComponent("Products"), derived.appendingPathComponent("Build/Products")] {
            let names = sdk.map { $0 == "macosx" ? [configuration] : ["\(configuration)-\($0)"] }
                ?? ((try? fm.contentsOfDirectory(atPath: base.path)) ?? []).filter { $0 == configuration || $0.hasPrefix(configuration + "-") }
            for n in names {
                let u = base.appendingPathComponent(n)
                if fm.fileExists(atPath: u.path) { return u }
            }
        }
        return nil
    }

    /// After a successful build: signs each target's product found in the
    /// products folder (frameworks and extensions before apps). The output
    /// is the build log's Sign rows and issue lines, and the issues.
    public static func signProducts(_ request: BuildRequest, projects: [URL], derived: URL,
                                    signer: ProductSigner = ProductSigner()) -> (lines: [String], issues: [Diagnostic]) {
        let configuration = request.configuration ?? "Debug"
        let requestedSDK = sdk(request)
        guard let folder = productsFolder(derived: derived, configuration: configuration, sdk: requestedSDK) else { return ([], []) }
        let folderSDK = folder.lastPathComponent.hasPrefix(configuration + "-") ? String(folder.lastPathComponent.dropFirst(configuration.count + 1)) : "macosx"
        let sdk = requestedSDK ?? folderSDK
        var lines: [String] = []
        var issues: [Diagnostic] = []
        let order = ["framework": 0, "appex": 1, "xctest": 2, "app": 3]
        let found = targets(request, projects: projects, sdk: sdk).compactMap { t -> (Target, URL)? in
            guard let n = t.productFileName else { return nil }
            let u = folder.appendingPathComponent(n)
            return FileManager.default.fileExists(atPath: u.path) ? (t, u) : nil
        }.sorted { (order[$0.1.pathExtension] ?? 1) < (order[$1.1.pathExtension] ?? 1) }
        for (t, product) in found {
            let r = signer.sign(ProductSigningRequest(product: product, settings: t.settings))
            lines += r.logLines + r.issueLines
            issues += r.issues.map { Diagnostic(severity: $0.severity == .error ? .error : .warning, message: $0.message) }
        }
        return (lines, issues)
    }
}
