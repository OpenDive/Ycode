import Foundation
import YcodeProject

// P-097: the Signing section's controls as data. Team and Signing
// Certificate are pop-ups; a Mac target with Team None shows Provisioning
// Profile "None Required", the certificate "Sign to Run Locally" and no
// warning. The texts are shared with B7-SIGNING (`YcodeSigning`); the
// controls are drawn by YcodeUI and the Linux editor. UI-free.

extension ProjectEditorModel {
    /// The Team pop-up's first item.
    public static let noTeamTitle = "None"

    /// The Team pop-up: None, then every team the project's configurations
    /// name (no account sign-in; the Accounts pane adds teams through
    /// `extraTeams`).
    public func teamChoices(extraTeams: [String] = []) -> [String] {
        TeamMenu.items(projectTeams: teams + extraTeams).map(\.title) // B7-AUTOPROV: the accounts' teams by name
    }

    /// The Team pop-up's selection for the shown configuration.
    public func selectedTeam(target: String, configuration: String) -> String {
        let t = resolve(target: target, configuration: configuration)?.settings["DEVELOPMENT_TEAM"] ?? ""
        return TeamMenu.title(for: t, items: teamMenuItems())
    }

    /// The value a Team choice writes to `DEVELOPMENT_TEAM` (None removes it).
    public static func teamSettingValue(_ choice: String) -> String { choice == noTeamTitle ? "" : choice }

    /// A Signing Certificate choice and the `CODE_SIGN_IDENTITY` it writes.
    public struct CertificateChoice: Equatable, Sendable {
        public var title: String
        public var identity: String
    }

    /// The Signing Certificate pop-up per platform. A Mac target can sign
    /// to run locally (ad hoc, `-`) or with a certificate kind; device
    /// platforms choose a certificate kind (`signing.md` §2: kinds select
    /// the matching installed certificates).
    public static func certificateChoices(platform: String) -> [CertificateChoice] {
        var out: [CertificateChoice] = []
        if platform == "macOS" { out.append(.init(title: "Sign to Run Locally", identity: "-")) }
        out += [.init(title: "Apple Development", identity: "Apple Development"),
                .init(title: "Apple Distribution", identity: "Apple Distribution")]
        if platform == "macOS" { out.append(.init(title: "Developer ID Application", identity: "Developer ID Application")) }
        return out
    }

    /// The pop-up's selected title for a box: its shown certificate when it
    /// is one of the choices, else the identity itself (added as an item).
    public static func certificateSelection(_ box: SigningBox) -> String { box.certificate }

    /// Chooses a Signing Certificate: writes `CODE_SIGN_IDENTITY` at target
    /// level in `configuration` (nil: every configuration).
    public mutating func setSigningCertificate(_ title: String, platform: String, target: String, configuration: String?) {
        let identity = Self.certificateChoices(platform: platform).first { $0.title == title }?.identity ?? title
        if let configuration {
            setSetting("CODE_SIGN_IDENTITY", identity, target: target, configuration: configuration)
        } else {
            setSetting("CODE_SIGN_IDENTITY", identity, target: target)
        }
    }

    /// Chooses a team (None removes `DEVELOPMENT_TEAM`) in `configuration`
    /// (nil: every configuration).
    public mutating func setTeam(_ choice: String, target: String, configuration: String?) {
        let v = TeamMenu.id(for: choice, items: teamMenuItems())
        if let configuration {
            setSetting("DEVELOPMENT_TEAM", v, target: target, configuration: configuration)
        } else {
            setSetting("DEVELOPMENT_TEAM", v, target: target)
        }
    }

    /// The Signing section's controls: Team and Signing Certificate are
    /// pop-ups (P-097), never an editable combo box or static text.
    public static let teamIsPopUp = true
    public static let certificateIsPopUp = true
}
