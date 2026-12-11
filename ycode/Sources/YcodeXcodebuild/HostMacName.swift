import Foundation

/// The host Mac as a test report names it (parity inventory P-119):
/// "MacBook Pro macOS 27.2" — the hardware model name and the OS version.
public enum HostMacName {
    /// `Model Name` from the hardware overview (read once), nil off macOS.
    public static var modelName: String? { Destinations.macModelName() }

    /// "macOS 27.2" (patch version when not zero).
    public static var osVersion: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let v = os.patchVersion == 0 ? "\(os.majorVersion).\(os.minorVersion)" : "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return "macOS \(v)"
    }

    /// "<Model Name> macOS <version>", or nil when the model is unknown.
    public static var reportName: String? { modelName.map { "\($0) \(osVersion)" } }
}
