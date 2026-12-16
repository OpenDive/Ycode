import Foundation
import YcodeBuild
import YcodeCodeSigner
import YcodeProject
import YcodeProvisioning
import YcodeSettings
import YcodeSigning

/// The IDE's provisioning step (B7-AUTOPROV): before the engine starts, each
/// app or extension target that signs automatically with a team, built for
/// a device destination, gets its certificate and profile from the account
/// in Settings ▸ Accounts that reaches the team, when the installed ones do
/// not sign it (`AutomaticSigning`). Its lines go into the build log under
/// "Provision <target>", its progress into the activity view, and a failure
/// is an error in the issue navigator that stops the build (the texts of
/// `ProvisioningTexts`). Simulator builds never need it.
public enum AutomaticSigningBuild {
    /// The process's provisioning switch: off in test processes until a test
    /// turns it on. Nothing is sent unless a target needs a profile and an
    /// account reaches its team (and `ProvisioningNetwork` allows the request).
    nonisolated(unsafe) public static var isEnabled = !ProvisioningNetwork.isTestProcess

    /// `start`, preceded by the provisioning step for the request's targets.
    public static func wrap(_ start: @escaping @Sendable (BuildRequest) -> BuildOperation, model: WorkspaceModel)
        -> @Sendable (BuildRequest) -> BuildOperation {
        let targets = { @Sendable (r: BuildRequest) in Self.targets(model: model, request: r) }
        return { request in
            guard isEnabled, [BuildRequest.Action.build, .buildForTesting, .test].contains(request.action) else { return start(request) }
            let wanted = targets(request).filter(\.wantsProvisioning)
            guard !wanted.isEmpty else { return start(request) }
            return wrap(start, request: request, targets: wanted)
        }
    }

    /// Runs the step for `targets`, then `start` (when every target is ready).
    public static func wrap(_ start: @escaping @Sendable (BuildRequest) -> BuildOperation, request: BuildRequest,
                            targets: [AutomaticSigning.Target], environment: [String: String] = ProcessInfo.processInfo.environment,
                            service: (@Sendable (String) -> (any ProvisioningService)?)? = nil,
                            keyring: (any ProvisioningKeyring)? = nil, profilesDirectory: URL? = nil,
                            signing: SigningEnvironment? = nil) -> BuildOperation {
        final class State: @unchecked Sendable {
            let lock = NSLock()
            var inner: BuildOperation?
            var cancelled = false
        }
        let state = State()
        let (stream, continuation) = AsyncStream<BuildEvent>.makeStream()
        let task = Task.detached {
            var issues: [Diagnostic] = []
            for target in targets {
                let team = target.settings["DEVELOPMENT_TEAM"] ?? ""
                // No account reaches the team: the build goes on and signing reports the missing profile (signing.md §7).
                guard let account = service.map({ $0(team) }) ?? ProvisioningAccounts.service(forTeam: team, environment: environment) else { continue }
                let outcome = await AutomaticSigning.run(
                    target, allowUpdates: true, service: account, tool: "ycodebuild",
                    keyring: keyring ?? UserProvisioningKeyring(store: .user(environment: environment)),
                    profilesDirectory: profilesDirectory ?? AutomaticProvisioner.defaultProfilesDirectory(environment: environment),
                    signing: signing ?? .userWithStore(environment: environment)) { p in
                    continuation.yield(.activity(p.message))
                }
                guard outcome.status == .provisioned || outcome.status == .failed else { continue }
                for line in outcome.logLines { continuation.yield(.output(line)) }
                for i in outcome.issues {
                    let d = Diagnostic(severity: i.severity == .error ? .error : .warning, message: i.message)
                    issues.append(d)
                    continuation.yield(.output(i.line))
                    continuation.yield(.issue(d))
                }
                continuation.yield(.output(""))
            }
            let stop = state.lock.withLock { state.cancelled }
            if stop || issues.contains(where: { $0.severity == .error }) {
                continuation.yield(.finished(BuildResult(status: stop ? .cancelled : .failed, exitCode: stop ? -1 : 65, issues: issues)))
                continuation.finish()
                return
            }
            let op = start(request)
            state.lock.withLock { state.inner = op }
            for await e in op.events {
                if case .finished(var r) = e {
                    r.issues = issues + r.issues
                    continuation.yield(.finished(r))
                } else {
                    continuation.yield(e)
                }
            }
            continuation.finish()
        }
        return BuildOperation(events: stream) {
            let inner = state.lock.withLock { () -> BuildOperation? in
                state.cancelled = true
                return state.inner
            }
            inner?.cancel()
            if inner == nil { task.cancel() }
        }
    }

    /// The SDK a destination builds for: nil for simulators and unknown ones.
    public static func deviceSDK(destination: String?) -> String? {
        guard let d = destination, !d.contains("Simulator") else { return nil }
        if d.contains("platform=iOS") || d.contains("platform=iPadOS") { return "iphoneos" }
        if d.contains("platform=visionOS") || d.contains("platform=xrOS") { return "xros" }
        if d.contains("platform=tvOS") { return "appletvos" }
        if d.contains("platform=watchOS") { return "watchos" }
        if d.contains("platform=macOS") || d.contains("platform=OS X") { return d.contains("variant=Mac Catalyst") ? "macosx-catalyst" : "macosx" }
        return nil
    }

    static let wrappers = ["com.apple.product-type.application": "app", "com.apple.product-type.app-extension": "appex",
                           "com.apple.product-type.extensionkit-extension": "appex"]

    /// The app and extension targets of the workspace's projects with their
    /// settings for the request's configuration and device SDK.
    public static func targets(model: WorkspaceModel, request: BuildRequest) -> [AutomaticSigning.Target] {
        guard var sdk = deviceSDK(destination: request.destination) else { return [] }
        var variant: String?
        if sdk == "macosx-catalyst" {
            sdk = "macosx"
            variant = "iosmac"
        }
        let configuration = request.configuration ?? "Debug"
        var out: [AutomaticSigning.Target] = []
        for (path, proj) in model.projects.sorted(by: { $0.key < $1.key }) {
            let url = URL(fileURLWithPath: path)
            let builder = ProjectSettingsBuilder(proj: proj, xcodeprojURL: url)
            for t in proj.targets {
                guard let name = t.string("name"), let wrapper = wrappers[t.string("productType") ?? ""],
                      var s = try? builder.resolve(target: name, configuration: configuration).settings.all() else { continue }
                s["TARGET_NAME"] = name
                s["PROJECT_NAME"] = url.deletingPathExtension().lastPathComponent
                s["PROJECT_DIR"] = s["PROJECT_DIR"] ?? url.deletingLastPathComponent().path
                s["SDK_NAME"] = sdk
                s["SDK_VARIANT"] = variant
                s["WRAPPER_EXTENSION"] = wrapper
                s["PRODUCT_TYPE"] = t.string("productType")
                for (k, v) in request.settings { s[k] = v }
                out.append(AutomaticSigning.Target(settings: s, distribution: .development))
            }
        }
        return out
    }
}
