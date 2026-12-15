import Foundation

// B7-F15-CAPLIB item 5: what adding a name of the reference's lists writes,
// for the names the main catalog (`CapabilityCatalog.all`) has no entry
// for. Each payload comes from Apple's public documentation (level 1):
// the entitlement's own page under Bundle Resources ▸ Entitlements (its key
// and value type), or the Information Property List key the capability's
// API asks for. A privacy key is written as an empty `INFOPLIST_KEY_*`
// build setting the user fills in, as Background Modes does. A name whose
// payload no public page gives stays listed but cannot be added
// (`payloadUnknown`); its detail says why.

extension CapabilityCatalog {
    /// What one listed name writes.
    struct Payload {
        var entitlements: [(String, EntitlementValue)] = []
        var settings: [(String, String)] = []
    }

    /// A Boolean entitlement set to YES.
    static func flag(_ key: String) -> Payload { Payload(entitlements: [(key, .bool(true))]) }
    /// An array entitlement, empty or with the given values.
    static func list(_ key: String, _ values: [String] = []) -> Payload { Payload(entitlements: [(key, .strings(values))]) }
    /// An Info.plist usage description, through the generated Info.plist.
    static func usage(_ key: String) -> Payload { Payload(settings: [("INFOPLIST_KEY_" + key, "")]) }

    /// The payloads of the listed names, by name.
    static let listedPayloads: [String: Payload] = [
        // The macOS list.
        "Account Creation Requires Phone Number": flag("com.apple.developer.authentication-services.account-creation-requires-phone-number"),
        "App Data": usage("NSAppDataUsageDescription"),
        "Bluetooth": usage("NSBluetoothAlwaysUsageDescription"),
        "Calendars": usage("NSCalendarsFullAccessUsageDescription"),
        "Calendars (Write Only)": usage("NSCalendarsWriteOnlyAccessUsageDescription"),
        "Camera": usage("NSCameraUsageDescription"),
        "Claim USB Accessory": flag("com.apple.developer.accessory-access.usb"),
        "Contacts": usage("NSContactsUsageDescription"),
        "Desktop Folder": usage("NSDesktopFolderUsageDescription"),
        "Documents Folder": usage("NSDocumentsFolderUsageDescription"),
        "Downloads Folder": usage("NSDownloadsFolderUsageDescription"),
        "DriverKit Allow Any UserClient (development)": flag("com.apple.developer.driverkit.allow-any-userclient-access"),
        "DriverKit Family MIDI (development)": flag("com.apple.developer.driverkit.family.midi"),
        "EnergyKit": flag("com.apple.developer.energykit"),
        "EnergyKit LoadEvents": flag("com.apple.developer.energykit.loadevents-experience"),
        "Enhanced Security": flag("com.apple.security.hardened-process"),
        "File Provider Domain": usage("NSFileProviderDomainUsageDescription"),
        "File Provider Presence": usage("NSFileProviderPresenceUsageDescription"),
        "Focus Status": usage("NSFocusStatusUsageDescription"),
        "FSKit Module": flag("com.apple.developer.fskit.fsmodule"),
        "iCloud Extended Share Access": list("com.apple.developer.icloud-extended-share-access"),
        "Local Network": usage("NSLocalNetworkUsageDescription"),
        "Location (Always)": usage("NSLocationAlwaysAndWhenInUseUsageDescription"),
        "Managed App Installation UI": list("com.apple.developer.managed-app-distribution.install-ui", ["managed-app"]),
        "MDM Managed Associated Domains": flag("com.apple.developer.associated-domains.mdm-managed"),
        "Media Extension Format Reader": flag("com.apple.developer.mediaextension.formatreader"),
        "Media Extension Video Decoder": flag("com.apple.developer.mediaextension.videodecoder"),
        "Media Library": usage("NSAppleMusicUsageDescription"),
        "Microphone": usage("NSMicrophoneUsageDescription"),
        "Motion": usage("NSMotionUsageDescription"),
        "Nearby Interaction": usage("NSNearbyInteractionUsageDescription"),
        "Nearby Interaction Allow Once": usage("NSNearbyInteractionAllowOnceUsageDescription"),
        "Network Volumes": usage("NSNetworkVolumesUsageDescription"),
        "Photo Library": usage("NSPhotoLibraryUsageDescription"),
        "Reminders": usage("NSRemindersFullAccessUsageDescription"),
        "Removable Volumes": usage("NSRemovableVolumesUsageDescription"),
        "Speech Recognition": usage("NSSpeechRecognitionUsageDescription"),
        "Suggested Actions": flag("com.apple.developer.suggested-actions"),
        "Sustained Execution": flag("com.apple.developer.sustained-execution"),
        "System Administration": usage("NSSystemAdministrationUsageDescription"),
        "VMNet": flag("com.apple.developer.networking.vmnet"),
        // The iOS list.
        "Accessibility Merchant API Control": flag("com.apple.developer.accessibility.merchant-api-control"),
        "Accessory Data Provider": flag("com.apple.developer.accessory-data-provider"),
        "Accessory Setup Extension": flag("com.apple.developer.accessory-setup-discovery-extension"),
        "Accessory Transport Extension": flag("com.apple.developer.accessory-transport-extension"),
        "Accessory Transport Security": flag("com.apple.developer.accessory-transport-security"),
        "Background GPU Access": flag("com.apple.developer.background-tasks.continued-processing.gpu"),
        "Carrier-Constrained Network Category and Optimized": Payload(entitlements: [
            ("com.apple.developer.networking.carrier-constrained.appcategory", .strings([])),
            ("com.apple.developer.networking.carrier-constrained.app-optimized", .bool(true)),
        ]),
        "Critical Messaging": flag("com.apple.developer.messages.critical-messaging"),
        "Default Carrier Messaging App": flag("com.apple.developer.carrier-messaging-app"),
        "Default Dialer App": flag("com.apple.developer.dialing-app"),
        "Default Translation App": flag("com.apple.developer.translation-app"),
        "Digital Credentials API - Mobile Document Provider":
            list("com.apple.developer.identity-document-services.document-provider.mobile-document-types"),
        "DriverKit Communicates with Drivers": flag("com.apple.developer.driverkit.communicates-with-drivers"),
        "Face ID": usage("NSFaceIDUsageDescription"),
        "Fall Detection Notifications": flag("com.apple.developer.health.fall-detection"),
        "Family Controls App and Website Usage": flag("com.apple.developer.family-controls.app-and-website-usage"),
        "Foveated Streaming Session": flag("com.apple.developer.foveated-streaming-session"),
        "GameKit Friend List": usage("NSGKFriendListUsageDescription"),
        "HealthKit Estimate Recalibration": flag("com.apple.developer.healthkit.recalibrate-estimates"),
        "Location (When In Use)": usage("NSLocationWhenInUseUsageDescription"),
        "Low-Latency Streaming": flag("com.apple.developer.low-latency-streaming"),
        "Manage Thread Network Credentials (development)": flag("com.apple.developer.networking.manage-thread-network-credentials"),
        "Multitasking Camera Access": flag("com.apple.developer.avfoundation.multitasking-camera-access"),
        "Photo Library (Add Only)": usage("NSPhotoLibraryAddUsageDescription"),
        "SensorKit Reader Access": list("com.apple.developer.sensorkit.reader.allow"),
        "Side Button Access": flag("com.apple.developer.side-button-access.allow"),
        "StoreKit External Purchases or Offers": list("com.apple.developer.storekit.custom-purchase-link.allowed-regions"),
        "Trust Insights": Payload(entitlements: [("com.apple.developer.trustinsights.base", .string(""))]),
        "User Tracking": usage("NSUserTrackingUsageDescription"),
        "Wallet Financial Data": Payload(entitlements: [("com.apple.developer.financekit", .bool(true))],
                                         settings: [("INFOPLIST_KEY_NSFinancialDataUsageDescription", "")]),
        "Wallet Identity": usage("NSIdentityUsageDescription"),
    ]

    /// Listed names whose payload no public page names: they are listed with
    /// `notYetSupportedNote` and cannot be added until a spec gives what the
    /// reference writes for them.
    public static let payloadUnknown: Set<String> = [
        "App Attest Opt-In", "App Transport Security Exception", "Bluetooth (While In Use)", "FSKit Mounter",
        "Network Topology Observation", "Device Discovery Pairing Access", "FinanceKit Transaction Picker UI",
        "Increased Debugging Memory Limit", "Media Sharing Extension", "NFC Scan", "Shallow Depth and Pressure",
        "SIM Inserted for Wireless Carriers", "Tap to Share", "VoIP",
    ]
}
