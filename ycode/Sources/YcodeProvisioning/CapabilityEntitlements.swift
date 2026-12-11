import Foundation
import YcodeSigning

extension ProvisioningCapabilityType {
    public static let pushNotifications = Self(rawValue: "PUSH_NOTIFICATIONS")
    public static let appGroups = Self(rawValue: "APP_GROUPS")
    public static let iCloud = Self(rawValue: "ICLOUD")
    public static let associatedDomains = Self(rawValue: "ASSOCIATED_DOMAINS")
    public static let healthKit = Self(rawValue: "HEALTHKIT")
    public static let homeKit = Self(rawValue: "HOMEKIT")
    public static let applePay = Self(rawValue: "APPLE_PAY")
    public static let wallet = Self(rawValue: "WALLET")
    public static let siriKit = Self(rawValue: "SIRIKIT")
    public static let networkExtensions = Self(rawValue: "NETWORK_EXTENSIONS")
    public static let personalVPN = Self(rawValue: "PERSONAL_VPN")
    public static let multipath = Self(rawValue: "MULTIPATH")
    public static let hotspot = Self(rawValue: "HOT_SPOT")
    public static let nfcTagReading = Self(rawValue: "NFC_TAG_READING")
    public static let classKit = Self(rawValue: "CLASSKIT")
    public static let autoFillCredentialProvider = Self(rawValue: "AUTOFILL_CREDENTIAL_PROVIDER")
    public static let accessWiFiInformation = Self(rawValue: "ACCESS_WIFI_INFORMATION")
    public static let wirelessAccessoryConfiguration = Self(rawValue: "WIRELESS_ACCESSORY_CONFIGURATION")
    public static let dataProtection = Self(rawValue: "DATA_PROTECTION")
    public static let signInWithApple = Self(rawValue: "APPLE_ID_AUTH")
    public static let gameCenter = Self(rawValue: "GAME_CENTER")
    public static let interAppAudio = Self(rawValue: "INTER_APP_AUDIO")
    public static let lowLatencyHLS = Self(rawValue: "COREMEDIA_HLS_LOW_LATENCY")
    public static let systemExtensionInstall = Self(rawValue: "SYSTEM_EXTENSION_INSTALL")
    public static let customNetworkProtocol = Self(rawValue: "NETWORK_CUSTOM_PROTOCOL")
    public static let userManagement = Self(rawValue: "USER_MANAGEMENT")
}

/// Which App ID capabilities a target's entitlements need ("Automatically
/// manage signing" keeps the App ID in step with the entitlements file).
/// Keys from Apple's "Entitlements" documentation; capability names from
/// App Store Connect's `CapabilityType` (level 1). Entitlements with no
/// capability (`get-task-allow`, `keychain-access-groups`, the App Sandbox
/// and Hardened Runtime keys) need none.
public enum CapabilityEntitlements {
    /// Entitlement key → capability. Keys that share a capability (iCloud) map to the same one.
    public static let table: [String: ProvisioningCapabilityType] = [
        "aps-environment": .pushNotifications,
        "com.apple.developer.aps-environment": .pushNotifications,
        "com.apple.security.application-groups": .appGroups,
        "com.apple.developer.icloud-container-identifiers": .iCloud,
        "com.apple.developer.icloud-services": .iCloud,
        "com.apple.developer.ubiquity-kvstore-identifier": .iCloud,
        "com.apple.developer.ubiquity-container-identifiers": .iCloud,
        "com.apple.developer.associated-domains": .associatedDomains,
        "com.apple.developer.healthkit": .healthKit,
        "com.apple.developer.homekit": .homeKit,
        "com.apple.developer.in-app-payments": .applePay,
        "com.apple.developer.pass-type-identifiers": .wallet,
        "com.apple.developer.siri": .siriKit,
        "com.apple.developer.networking.networkextension": .networkExtensions,
        "com.apple.developer.networking.vpn.api": .personalVPN,
        "com.apple.developer.networking.multipath": .multipath,
        "com.apple.developer.networking.HotspotConfiguration": .hotspot,
        "com.apple.developer.nfc.readersession.formats": .nfcTagReading,
        "com.apple.developer.ClassKit-environment": .classKit,
        "com.apple.developer.authentication-services.autofill-credential-provider": .autoFillCredentialProvider,
        "com.apple.developer.networking.wifi-info": .accessWiFiInformation,
        "com.apple.external-accessory.wireless-configuration": .wirelessAccessoryConfiguration,
        "com.apple.developer.default-data-protection": .dataProtection,
        "com.apple.developer.applesignin": .signInWithApple,
        "com.apple.developer.game-center": .gameCenter,
        "inter-app-audio": .interAppAudio,
        "com.apple.developer.coremedia.hls.low-latency": .lowLatencyHLS,
        "com.apple.developer.system-extension.install": .systemExtensionInstall,
        "com.apple.developer.networking.custom-protocol": .customNetworkProtocol,
        "com.apple.developer.user-management": .userManagement,
    ]

    /// Data protection levels → App Store Connect's option names.
    static let dataProtectionOptions = [
        "NSFileProtectionComplete": "COMPLETE_PROTECTION",
        "NSFileProtectionCompleteUnlessOpen": "PROTECTED_UNLESS_OPEN",
        "NSFileProtectionCompleteUntilFirstUserAuthentication": "PROTECTED_UNTIL_FIRST_USER_AUTH",
    ]

    /// The capabilities `entitlements` need, sorted by name, with the
    /// settings App Store Connect asks for (iCloud's CloudKit version, the
    /// data protection level, Sign in with Apple as the primary app). On
    /// macOS, app groups named with the team prefix need no capability.
    public static func required(by entitlements: Entitlements, platform: ProvisioningPlatform = .iOS) -> [ProvisioningCapabilityRequest] {
        var out: [ProvisioningCapabilityType: [ProvisioningCapabilitySetting]] = [:]
        for (key, value) in entitlements {
            guard let type = table[key] else { continue }
            if value.boolValue == false { continue }
            if type == .appGroups, platform == .macOS, !value.strings.contains(where: { $0.hasPrefix("group.") }) { continue }
            var settings = out[type] ?? []
            switch type {
            case .iCloud where settings.isEmpty:
                settings = [ProvisioningCapabilitySetting(key: "ICLOUD_VERSION", options: ["XCODE_6"])]
            case .dataProtection:
                let level = dataProtectionOptions[value.stringValue ?? ""] ?? "COMPLETE_PROTECTION"
                settings = [ProvisioningCapabilitySetting(key: "DATA_PROTECTION_PERMISSION_LEVEL", options: [level])]
            case .signInWithApple:
                settings = [ProvisioningCapabilitySetting(key: "APPLE_ID_AUTH_APP_CONSENT", options: ["PRIMARY_APP_CONSENT"])]
            default: break
            }
            out[type] = settings
        }
        return out.map { ProvisioningCapabilityRequest(type: $0.key, settings: $0.value) }.sorted { $0.type.rawValue < $1.type.rawValue }
    }
}
