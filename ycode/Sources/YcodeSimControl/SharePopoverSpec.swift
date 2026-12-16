// The Share popover's layout and wording, shared by the macOS popover
// (YcodeUI `DeviceSharePopover`) and the Linux one (`ycode-ide`
// `DeviceSharePopoverView`) so the two stay one to one. Ycode-only UI:
// Apple's HIG for popovers, in the OS 26 Liquid Glass look (the system's
// popover material, a capsule prominent button, grouped rows).

import Foundation
import YcodeSimShare

public enum SharePopoverSpec {
    public static let width: Double = 340
    public static let padding: Double = 16
    public static let sectionSpacing: Double = 14
    public static let rowSpacing: Double = 8
    public static let rowHeight: Double = 28
    public static let buttonHeight: Double = 32
    public static let cornerRadius: Double = 12

    public static let menuTitle = "Share…"
    public static func title(_ device: String) -> String { "Share “\(device)”" }
    public static let intro = "Anyone with the link can see this device in a web browser. Full Control also lets them touch, type and press its buttons."
    public static let accessLabel = "Access"
    public static let expiryLabel = "Expires After"
    public static let networkLabel = "Allow devices on my network"
    public static let networkNote = "Uses HTTPS with a certificate made for this computer. Check its fingerprint when the browser warns."
    public static let localNote = "Only this computer can open the link."
    public static let createTitle = "Create Link"
    public static let copyTitle = "Copy Link"
    public static let copiedTitle = "Copied"
    public static let linksHeader = "Active Links"
    public static let viewersHeader = "Connected"
    public static let nobody = "No one is connected."
    public static let revokeTitle = "Revoke"
    public static let stopTitle = "Stop Sharing"
    public static let fingerprintLabel = "Certificate SHA-256"
    /// The row symbols, the same names on both IDEs (SF Symbols on macOS,
    /// OpenViews' own artwork on Linux).
    public static func modeSymbol(_ m: ShareMode) -> String { m == .control ? "pencil" : "eye" }
    public static let viewerSymbol = "person.crop.circle"
    public static let notRunning = "Start the device to share it."

    public static func linkLine(_ l: ShareLinkInfo, now: Date = Date()) -> String {
        l.mode.title + " · " + SharePanelModel.remaining(l.expires, now: now) + (l.viewers > 0 ? " · \(l.viewers) connected" : "")
    }

    public static func viewerLine(_ v: ShareViewerInfo) -> String {
        let host = v.address.split(separator: ":").first.map(String.init) ?? v.address
        return "\(v.client) · \(host) · \(v.mode.title)"
    }

    /// The fingerprint in two lines of 16 bytes (it fits the popover's width).
    public static func fingerprintLines(_ f: String) -> [String] {
        let parts = f.split(separator: ":")
        guard parts.count > 16 else { return [f] }
        return [parts.prefix(16).joined(separator: ":"), parts.dropFirst(16).joined(separator: ":")]
    }
}
