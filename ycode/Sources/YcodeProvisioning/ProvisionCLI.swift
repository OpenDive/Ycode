import Foundation
import YcodeCodeSigner
import YcodeSigning

/// `ycode provision …`: automatic provisioning for one bundle ID from the
/// command line, with an App Store Connect key or an account from Settings
/// ▸ Accounts. `--dry-run` sends nothing: it prints every request and
/// answers from `FakeAppStoreConnect`, keeps any new key in memory and
/// installs nothing (the orchestrator's live check starts with it).
public enum ProvisionCLI {
    public static let usage = """
    usage: ycode provision --bundle-id <id> --team <team ID>
                           [--key-path <AuthKey_ID.p8> --key-id <key ID> --issuer-id <issuer ID>]
                           [--platform ios|tvos|macos|catalyst] [--distribution development|ad-hoc|app-store|in-house|developer-id]
                           [--entitlements <plist>] [--device <name>=<UDID>]… [--profiles-dir <folder>] [--dry-run]
           ycode provision teams [--key-path … --key-id … --issuer-id …] [--dry-run]
    Without the key options the account comes from Settings › Accounts (the one that reaches the team).
    """

    public static func run(_ args: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> Int32 {
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var code: Int32 = 1 }
        let box = Box()
        Task.detached {
            box.code = await runAsync(args, environment: environment)
            done.signal()
        }
        done.wait()
        return box.code
    }

    static func value(_ args: [String], _ flag: String) -> String? {
        args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    }

    static func values(_ args: [String], _ flag: String) -> [String] {
        args.indices.filter { args[$0] == flag && $0 + 1 < args.count }.map { args[$0 + 1] }
    }

    static func out(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
    static func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

    static func distribution(_ s: String?) -> ProvisioningDistribution? {
        switch s ?? "development" {
        case "development": .development
        case "ad-hoc", "adhoc", "release-testing": .adHoc
        case "app-store", "appstore", "app-store-connect": .appStore
        case "in-house", "enterprise": .inHouse
        case "developer-id": .developerID
        default: nil
        }
    }

    static func platform(_ s: String?) -> ProvisioningProfilePlatform? {
        switch s ?? "ios" {
        case "ios", "iphoneos", "visionos", "watchos": .iOS
        case "tvos": .tvOS
        case "macos": .macOS
        case "catalyst", "maccatalyst": .macCatalyst
        default: nil
        }
    }

    static func runAsync(_ args: [String], environment base: [String: String]) async -> Int32 {
        if args.contains("--help") || args.contains("-h") { out(usage); return 0 }
        let dryRun = args.contains("--dry-run")
        var environment = base
        if dryRun {
            environment[ProvisioningNetwork.transportVariable] = "dry-run"
            // The made-up answers are for the team asked about.
            if environment[ProvisioningNetwork.fakeTeamVariable] == nil, let team = value(args, "--team"), !team.isEmpty {
                environment[ProvisioningNetwork.fakeTeamVariable] = team + ":Dry Run Team"
            }
        }
        let printer: @Sendable (String) -> Void = { out("→ " + $0) }
        let service: any ProvisioningService
        let team = value(args, "--team") ?? ""
        if let path = value(args, "--key-path") ?? value(args, "--key-id").map({ _ in "" }) {
            guard let id = value(args, "--key-id"), let issuer = value(args, "--issuer-id"), !path.isEmpty else {
                err("ycode provision: --key-path, --key-id and --issuer-id go together.\n" + usage)
                return 64
            }
            let key = AppStoreConnectKey(keyID: id, issuerID: issuer, keyFile: URL(fileURLWithPath: path))
            let transport = ProvisioningNetwork.transport(environment: environment, print: printer)
            if dryRun, (try? key.validate()) == nil {
                // A dry run does not need a readable key: nothing is signed or sent.
                service = AppStoreConnectProvisioning(keyID: id, transport: transport, teamID: team, token: { "dry-run" })
            } else {
                do { try key.validate() } catch {
                    err("ycode provision: \(error)")
                    return 64
                }
                service = AppStoreConnectProvisioning(key: key, transport: transport, teamID: team)
            }
        } else if dryRun {
            service = AppStoreConnectProvisioning(keyID: "DRYRUNKEY0", transport: ProvisioningNetwork.transport(environment: environment, print: printer),
                                                  teamID: team, token: { "dry-run" })
        } else if let s = ProvisioningAccounts.service(forTeam: team, environment: environment) {
            service = s
        } else {
            err(ProvisioningAccounts.accounts().isEmpty ? ProvisioningTexts.noAccounts : ProvisioningTexts.noAccountForTeam(team))
            return 1
        }
        if dryRun { out("Dry run: no request is sent; the answers are made up.") }

        if args.first == "teams" {
            do {
                for t in try await service.teams() { out("\(t.id)\t\(t.menuTitle)") }
                return 0
            } catch {
                err("ycode provision: \(error)")
                return 1
            }
        }

        guard let bundle = value(args, "--bundle-id"), !team.isEmpty else {
            err(usage)
            return 64
        }
        guard let distribution = distribution(value(args, "--distribution")), let platform = platform(value(args, "--platform")) else {
            err(usage)
            return 64
        }
        var entitlements: Entitlements = [:]
        if let file = value(args, "--entitlements") {
            guard let data = FileManager.default.contents(atPath: file), let e = try? Entitlements.fromPropertyList(data) else {
                err("ycode provision: \(file) is not an entitlements property list.")
                return 66
            }
            entitlements = e
        }
        let devices = values(args, "--device").compactMap { d -> AutomaticProvisioningRequest.DeviceRegistration? in
            let parts = d.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? .init(name: parts[0], udid: parts[1]) : nil
        }
        let keyring: any ProvisioningKeyring = dryRun ? YcodeIdentityStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("ycode-provision-dry-run-\(UUID().uuidString)"), keyProvider: .memory()) : UserProvisioningKeyring()
        let profiles = value(args, "--profiles-dir").map { URL(fileURLWithPath: $0) }
            ?? (dryRun ? FileManager.default.temporaryDirectory.appendingPathComponent("ycode-provision-dry-run-profiles-\(UUID().uuidString)")
                : AutomaticProvisioner.defaultProfilesDirectory(environment: environment))
        let request = AutomaticProvisioningRequest(team: team, bundleIdentifier: bundle, targetName: bundle, platform: platform,
                                                   distribution: distribution, entitlements: entitlements, registerDevices: devices)
        do {
            let r = try await AutomaticProvisioner(service: service, keyring: keyring, profilesDirectory: profiles)
                .provision(request) { out($0.message) }
            out("Signing identity: \(r.identity.name) (\(r.identity.hash))\(r.certificateCreated ? " — created" : "")")
            out("Provisioning profile: \(r.profile.name) (\(r.profile.uuid))\(r.profileCreated ? " — created" : "")")
            if dryRun {
                out("Dry run: nothing was installed or kept.")
                try? FileManager.default.removeItem(at: profiles)
            } else {
                out("Installed at \(r.profile.path ?? "")")
            }
            return 0
        } catch {
            err("error: \(error)")
            return 1
        }
    }
}
