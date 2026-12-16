import Foundation

// The capability library's rows and detail (B7-F14-SETTINGS item 6): every
// listed capability has its own one-line description and glyph, and every
// glyph is drawn as a multicolour badge (a white symbol on a rounded square
// of the capability's colour), the same badge the Signing & Capabilities
// cards show beside their titles. UI-free; both IDEs draw these.

/// The badge a capability is drawn with.
public struct CapabilityBadge: Equatable, Sendable {
    /// The symbol drawn in white.
    public var symbol: String
    /// The square's colour (sRGB, 0xRRGGBB).
    public var color: UInt32

    /// Badge geometry: list rows, the detail pane and the Signing cards.
    public static let rowSide: Double = 26
    public static let detailSide: Double = 56
    public static let cardSide: Double = 18
    /// Corner radius as a fraction of the side.
    public static let cornerFraction: Double = 0.225
    /// The symbol's size as a fraction of the side.
    public static let glyphFraction: Double = 0.58
}

extension CapabilityCatalog {
    /// Descriptions of the names the reference lists that the catalog has
    /// no payload for (Ycode's own wording, after Apple's public
    /// capability, entitlement and privacy documentation, level 1).
    public static let listedOnlySummaries: [String: String] = [
        "Account Creation Requires Phone Number": "Requires a phone number when people create an account in the app.",
        "App Attest Opt-In": "Opts the app in to App Attest checks before it is attested.",
        "App Data": "Lets the app read and write the data of other apps of the same team.",
        "App Transport Security Exception": "Allows connections that don\u{2019}t meet App Transport Security\u{2019}s requirements.",
        "Bluetooth": "Uses Bluetooth to talk to accessories, also while the app is in the background.",
        "Bluetooth (While In Use)": "Uses Bluetooth to talk to accessories while the app is in use.",
        "Calendars": "Reads and changes the person\u{2019}s calendar events.",
        "Calendars (Write Only)": "Adds events to the person\u{2019}s calendars without reading them.",
        "Camera": "Takes pictures and video with the device\u{2019}s cameras.",
        "Claim USB Accessory": "Takes exclusive use of a connected USB accessory.",
        "Contacts": "Reads and changes the person\u{2019}s contacts.",
        "Desktop Folder": "Reads files in the person\u{2019}s Desktop folder.",
        "Documents Folder": "Reads files in the person\u{2019}s Documents folder.",
        "Downloads Folder": "Reads files in the person\u{2019}s Downloads folder.",
        "DriverKit Allow Any UserClient (development)": "Lets any app open a connection to the driver while it is in development.",
        "DriverKit Family MIDI (development)": "Builds a driver for MIDI devices while it is in development.",
        "EnergyKit": "Plans the device\u{2019}s energy use around cleaner and cheaper grid times.",
        "EnergyKit LoadEvents": "Reports the energy loads the app manages so the system can plan around them.",
        "Enhanced Security": "Turns on extra memory and runtime protections for the app.",
        "File Provider Domain": "Offers files from the app\u{2019}s storage in the Files app and the Finder.",
        "File Provider Presence": "Shows who else is working on a shared file the app provides.",
        "Focus Status": "Reads whether the person has a Focus turned on.",
        "FSKit Module": "Provides a file system that the system mounts through FSKit.",
        "FSKit Mounter": "Mounts file systems that FSKit modules provide.",
        "iCloud Extended Share Access": "Opens items shared with the person in iCloud from outside the app.",
        "Local Network": "Finds and connects to devices on the local network.",
        "Location (Always)": "Uses the device\u{2019}s location, also while the app is in the background.",
        "Managed App Installation UI": "Shows the system\u{2019}s interface for installing apps an organization manages.",
        "MDM Managed Associated Domains": "Uses associated domains that the device\u{2019}s management sets up.",
        "Media Extension Format Reader": "Reads media in a container format the system doesn\u{2019}t know.",
        "Media Extension Video Decoder": "Decodes video in a codec the system doesn\u{2019}t know.",
        "Media Library": "Reads the person\u{2019}s music and video library.",
        "Microphone": "Records sound with the device\u{2019}s microphones.",
        "Motion": "Reads motion and fitness data from the device\u{2019}s sensors.",
        "Nearby Interaction": "Finds the distance and direction to nearby devices.",
        "Nearby Interaction Allow Once": "Finds nearby devices for one session at a time.",
        "Network Topology Observation": "Watches how the device\u{2019}s network connections change.",
        "Network Volumes": "Reads files on network volumes.",
        "Photo Library": "Reads and changes the person\u{2019}s photos and videos.",
        "Reminders": "Reads and changes the person\u{2019}s reminders.",
        "Removable Volumes": "Reads files on removable volumes.",
        "Speech Recognition": "Turns recorded or live speech into text.",
        "Suggested Actions": "Offers the app\u{2019}s actions where the system suggests them.",
        "Sustained Execution": "Keeps long-running work going when the app moves to the background.",
        "System Administration": "Changes system settings that need an administrator.",
        "VMNet": "Creates virtual networks for virtual machines.",
        "Accessibility Merchant API Control": "Controls how payment terminals present accessibility options.",
        "Accessory Data Provider": "Shares data with paired accessories through the system.",
        "Accessory Setup Extension": "Sets up the person\u{2019}s accessories from an extension.",
        "Accessory Transport Extension": "Carries data between the system and accessories from an extension.",
        "Accessory Transport Security": "Secures the connection to accessories the app talks to.",
        "Background GPU Access": "Keeps using the GPU while the app is in the background.",
        "Carrier-Constrained Network Category and Optimized": "Declares that the app works well on carrier-constrained networks.",
        "Critical Messaging": "Sends messages that reach the person during an emergency.",
        "Default Carrier Messaging App": "Lets the person choose the app as their default carrier messaging app.",
        "Default Dialer App": "Lets the person choose the app as their default phone app.",
        "Default Translation App": "Lets the person choose the app as their default translation app.",
        "Device Discovery Pairing Access": "Pairs with devices that the device discovery interface finds.",
        "Digital Credentials API - Mobile Document Provider": "Provides identity documents to apps and websites that ask for them.",
        "DriverKit Communicates with Drivers": "Opens connections to drivers that allow the app.",
        "Face ID": "Confirms the person\u{2019}s identity with Face ID.",
        "Fall Detection Notifications": "Gets notified when the person\u{2019}s watch detects a fall.",
        "Family Controls App and Website Usage": "Reads how the family\u{2019}s apps and websites are used.",
        "FinanceKit Transaction Picker UI": "Lets the person pick transactions from their Wallet to share.",
        "Foveated Streaming Session": "Streams content rendered at full detail where the person looks.",
        "GameKit Friend List": "Reads the player\u{2019}s Game Center friends.",
        "HealthKit Estimate Recalibration": "Recalibrates the health estimates the app writes.",
        "Increased Debugging Memory Limit": "Raises the app\u{2019}s memory limit while it runs under a debugger.",
        "Location (When In Use)": "Uses the device\u{2019}s location while the app is in use.",
        "Low-Latency Streaming": "Streams media with the least possible delay.",
        "Manage Thread Network Credentials (development)": "Manages the credentials of Thread networks while in development.",
        "Media Sharing Extension": "Shares media to other devices from an extension.",
        "Multitasking Camera Access": "Keeps using the camera while the app shares the screen with others.",
        "NFC Scan": "Scans NFC tags with the device.",
        "Photo Library (Add Only)": "Adds photos and videos to the person\u{2019}s library without reading it.",
        "SensorKit Reader Access": "Reads sensor data the person agreed to share for research.",
        "Shallow Depth and Pressure": "Reads water depth and pressure from the watch\u{2019}s sensors.",
        "Side Button Access": "Responds to presses of the device\u{2019}s side button.",
        "SIM Inserted for Wireless Carriers": "Reads whether a carrier\u{2019}s SIM is in the device.",
        "StoreKit External Purchases or Offers": "Links to purchases or offers outside the App Store.",
        "Tap to Share": "Shares content by bringing two devices together.",
        "Trust Insights": "Reads signals that help the app judge whether a request can be trusted.",
        "User Tracking": "Asks the person for permission to track them across other companies\u{2019} apps and websites.",
        "VoIP": "Makes and receives internet calls.",
        "Wallet Financial Data": "Reads the person\u{2019}s balances and transactions in Wallet.",
        "Wallet Identity": "Asks for the identity documents the person keeps in Wallet.",
    ]

    /// A capability's badge: its glyph and its colour, picked by what it
    /// is about: health red, payments and Wallet orange, networking and
    /// cloud blue, devices and energy green, location mint, personal data
    /// purple, files and volumes brown, Siri, speech and notifications
    /// indigo, security and system grey. Blue is one subject's colour, not
    /// the list's: most rows are not blue (B7-F15-CAPLIB item 3).
    public static func badge(_ d: CapabilityDefinition) -> CapabilityBadge {
        CapabilityBadge(symbol: d.symbol, color: badgeColor(d.name))
    }

    /// The badge colour for a capability's name (sRGB).
    public static func badgeColor(_ name: String) -> UInt32 {
        let n = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { n.contains($0) } }
        return if has("health", "fall detection", "heart", "sensorkit", "depth") { 0xFF453A }
            else if has("pay", "wallet", "purchase", "storekit", "financ", "merchant", "in-app") { 0xFF9F0A }
            else if has("network", "wi-fi", "vpn", "domain", "push", "transport", "carrier", "streaming", "dialer", "messag", "voip",
                        "cloud", "share", "sharing", "multipath", "5g") { 0x0A84FF }
            else if has("bluetooth", "accessory", "nfc", "usb", "driverkit", "camera", "microphone", "motion", "nearby", "side button",
                        "sim ", "thread", "homekit", "matter", "wireless", "gpu", "game", "energy") { 0x30D158 }
            else if has("location", "map") { 0x00C7BE }
            else if has("photo", "contacts", "calendar", "reminder", "media library", "app data", "journal", "classkit", "age range",
                        "group activities", "head pose") { 0xBF5AF2 }
            else if has("folder", "volume", "file", "documents", "fskit", "fonts") { 0xAC8E68 }
            else if has("siri", "speech", "intent", "suggested", "focus", "notification", "critical", "weather") { 0x5E5CE6 }
            else { 0x8E8E93 }
    }

    /// A glyph for a listed-only name, by what it is about. Only symbols
    /// both the system (macOS) and OpenViews (Linux) draw, so the two IDEs
    /// show the same badge.
    static func glyph(_ n: String) -> String {
        func has(_ words: String...) -> Bool { words.contains { n.contains($0) } }
        if has("camera") { return "camera.viewfinder" }
        if has("microphone", "speech") { return "waveform" }
        if has("calendar") { return "clock" }
        if has("contacts") { return "person.crop.circle" }
        if has("reminder") { return "checklist" }
        if has("photo") { return "photo" }
        if has("media", "streaming", "video") { return "play.rectangle" }
        if has("folder", "volume", "file", "fskit") { return "folder" }
        if has("bluetooth", "network", "vmnet", "transport", "carrier", "sim ") { return "point.3.connected.trianglepath.dotted" }
        if has("nfc", "tap to share", "nearby") { return "arrow.left.arrow.right" }
        if has("location", "translation") { return "globe" }
        if has("wallet", "financ", "merchant", "storekit") { return "tag" }
        if has("health", "fall", "sensor", "depth", "motion") { return "heart" }
        if has("face id") { return "face.smiling" }
        if has("security", "trust", "attest") { return "checkmark.diamond" }
        if has("dialer", "voip", "messag") { return "message" }
        if has("driverkit", "usb", "accessory", "side button", "gpu") { return "cpu" }
        if has("energy") { return "sun.max" }
        if has("game") { return "gamecontroller" }
        if has("focus") { return "moon" }
        if has("tracking", "account", "identity", "credential", "family") { return "person" }
        if has("suggested") { return "sparkles" }
        return "gearshape"
    }

    /// Every glyph `glyph(_:)` can return.
    public static let listedOnlyGlyphs: Set<String> = [
        "camera.viewfinder", "waveform", "clock", "person.crop.circle", "checklist", "photo", "play.rectangle", "folder",
        "point.3.connected.trianglepath.dotted", "arrow.left.arrow.right", "globe", "tag", "heart", "face.smiling", "checkmark.diamond",
        "message", "cpu", "sun.max", "gamecontroller", "moon", "person", "sparkles", "gearshape",
    ]

    /// The detail pane's text for a capability: its own description, never
    /// a line shared by many (B7-F14-SETTINGS item 6).
    public static func detailText(_ d: CapabilityDefinition) -> String {
        if !d.summary.isEmpty { return d.summary }
        return listedOnlySummaries[d.name] ?? "\(d.name)."
    }
}
