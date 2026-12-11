// Entitlements for re-signing a finished app with a provisioning profile.
//
// Adapted from xtool (https://github.com/xtool-org/xtool),
// Sources/XKit/DeveloperServices/App IDs/Entitlements/EntitlementWithTeamOrBundleID.swift
// (the application identifier, team identifier and keychain group are
// replaced with the team's and the bundle identifier's) and
// Sources/XKit/DeveloperServices/App IDs/DeveloperServicesAddAppOperation.swift
// (get-task-allow for development signing; the app and its PlugIns and
// Extensions `.appex` bundles each get their own entitlements). Copyright
// (c) 2024 Kabir Oberai, MIT License; see THIRD_PARTY_NOTICES.md. Ycode
// works on installed profiles only (xtool registers App IDs and creates
// profiles through Apple's developer services, which Ycode does not), so it
// also drops what the profile does not allow, with EntitlementPolicy.
import Foundation

public enum ProfileEntitlements {
    /// The identifiers derived from a team and bundle identifier, which
    /// replace the app's own values (xtool's EntitlementWithTeamOrBundleID).
    public static func derived(team: String, prefix: String? = nil, bundleIdentifier: String, platform: SigningPlatform) -> Entitlements {
        let appID = (prefix ?? team) + "." + bundleIdentifier
        var e: Entitlements = [
            platform.applicationIdentifierKey: .string(appID),
            "com.apple.developer.team-identifier": .string(team),
        ]
        if !platform.isMac { e["keychain-access-groups"] = .array([.string(appID)]) }
        return e
    }

    /// The result of merging an app's entitlements with a profile.
    public struct Merge: Equatable, Sendable {
        public var entitlements: Entitlements
        /// Keys the app asked for that the profile does not allow (dropped).
        public var dropped: [String]
    }

    /// The entitlements to sign `bundleIdentifier` with under `profile`:
    /// the app's own (as read from its current signature), the identifiers
    /// derived from the profile, `get-task-allow` as the profile allows it
    /// (true for a development profile), and nothing the profile does not
    /// allow. Keychain groups and app groups the app names are kept when
    /// the profile allows them.
    public static func merge(app: Entitlements, profile: ProvisioningProfile, bundleIdentifier: String, platform: SigningPlatform) -> Merge {
        var out = app
        var dropped: [String] = []
        let team = profile.teamIdentifiers.first ?? profile.applicationIdentifierPrefix ?? ""
        let prefix = profile.applicationIdentifierPrefix ?? team
        // Identifiers: always the profile's.
        for key in ["application-identifier", "com.apple.application-identifier", "com.apple.developer.team-identifier"] { out[key] = nil }
        out = out.overlaid(with: derived(team: team, prefix: prefix, bundleIdentifier: bundleIdentifier, platform: platform))
        if let groups = app["keychain-access-groups"], !platform.isMac {
            out["keychain-access-groups"] = groups
        }
        // Debugging: a development profile allows it; others do not.
        let gta = platform.getTaskAllowKey
        out["get-task-allow"] = nil
        out["com.apple.security.get-task-allow"] = nil
        if profile.entitlements[gta]?.boolValue == true || (platform.isMac && profile.kind == .development) {
            out[gta] = .bool(true)
        }
        // Everything else the profile must allow.
        for key in out.keys.sorted() where EntitlementPolicy.isRestricted(key, on: platform) && !EntitlementPolicy.derivedKeys.contains(key) {
            guard let value = out[key] else { continue }
            if let allowed = profile.entitlements[key], EntitlementPolicy.allows(allowed, value) { continue }
            // A keychain group the profile does not allow falls back to the app's own.
            if key == "keychain-access-groups" {
                let own = EntitlementValue.array([.string(prefix + "." + bundleIdentifier)])
                if let allowed = profile.entitlements[key], EntitlementPolicy.allows(allowed, own) { out[key] = own; continue }
            }
            out[key] = nil
            dropped.append(key)
        }
        return Merge(entitlements: out, dropped: dropped)
    }

    /// The bundles of an app that get their own profile and entitlements:
    /// the app and the `.appex` bundles in its PlugIns and Extensions
    /// folders, as paths relative to the app ("" for the app).
    public static func provisionedBundles(app: URL) -> [String] {
        var out = [""]
        let layout = BundleLayout(app)
        for folder in ["PlugIns", "Extensions"] {
            let dir = layout.contents.appendingPathComponent(folder)
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
            for n in names where n.lowercased().hasSuffix(".appex") {
                out.append(BundleSigner.relativePath(dir.appendingPathComponent(n), to: app))
            }
        }
        return out
    }
}
