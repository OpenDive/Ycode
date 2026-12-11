import Foundation
import YcodeCodeSigner
import YcodeProvisioning
import YcodeSigning

// B7-AUTOPROV: "Automatically manage signing" in the Signing & Capabilities
// editor and Settings ▸ Accounts, shared by the macOS IDE (YcodeUI) and the
// Linux IDE (ycode-ide). UI-free. specs/ide/automatic-provisioning.md.

/// The Team pop-up's items: None, the teams of the accounts in Settings ▸
/// Accounts (from `ProvisioningTeamCache`, so no request is made to show
/// it), then team IDs the project names that no account reaches.
public enum TeamMenu {
    public struct Item: Equatable, Sendable {
        public var title: String
        /// The `DEVELOPMENT_TEAM` value; empty for None.
        public var id: String
    }

    /// The process's teams source: the accounts' cached teams; none in a
    /// test process (so tests never read the user's accounts) until a test sets it.
    nonisolated(unsafe) public static var accountTeams: @Sendable () -> [ProvisioningTeam] = {
        ProvisioningNetwork.isTestProcess ? [] : ProvisioningAccounts.cachedTeams()
    }

    /// Teams a test supplies for its own task only (tests run in parallel,
    /// so they must not set `accountTeams`).
    @TaskLocal public static var testTeams: [ProvisioningTeam]?

    public static func items(projectTeams: [String], accountTeams: [ProvisioningTeam] = TeamMenu.testTeams ?? TeamMenu.accountTeams()) -> [Item] {
        var out = [Item(title: ProjectEditorModel.noTeamTitle, id: "")]
        var seen = Set<String>()
        for t in accountTeams where seen.insert(t.id).inserted { out.append(Item(title: t.menuTitle, id: t.id)) }
        for id in projectTeams.sorted() where !id.isEmpty && seen.insert(id).inserted { out.append(Item(title: id, id: id)) }
        return out
    }

    /// The title an item with `id` has (the ID when none has it).
    public static func title(for id: String, items: [Item]) -> String {
        id.isEmpty ? ProjectEditorModel.noTeamTitle : (items.first { $0.id == id }?.title ?? id)
    }

    /// The `DEVELOPMENT_TEAM` a chosen title writes (a title no item has is taken as an ID).
    public static func id(for title: String, items: [Item]) -> String {
        title == ProjectEditorModel.noTeamTitle ? "" : (items.first { $0.title == title }?.id ?? title)
    }
}

extension ProjectEditorModel {
    /// The Team pop-up's items for this project.
    public func teamMenuItems() -> [TeamMenu.Item] { TeamMenu.items(projectTeams: teams) }

    /// Turns "Automatically manage signing" on or off (`configuration` nil:
    /// every configuration), with the build settings the switch changes
    /// (**Ycode decision**, automatic-provisioning.md §Editor):
    /// - on: `CODE_SIGN_STYLE = Automatic`; the profile settings
    ///   (`PROVISIONING_PROFILE_SPECIFIER`, `PROVISIONING_PROFILE`) are
    ///   removed, because automatic signing chooses the profile; a
    ///   certificate other than a kind (a hash or a full name) goes back to
    ///   "Apple Development" (macOS keeps "Sign to Run Locally").
    /// - off: `CODE_SIGN_STYLE = Manual`; the team and certificate stay; the
    ///   profile is None until one is chosen.
    public mutating func setAutomaticSigning(_ on: Bool, target: String, configuration: String?) {
        func set(_ key: String, _ value: String) {
            if let configuration { setSetting(key, value, target: target, configuration: configuration) } else { setSetting(key, value, target: target) }
        }
        set("CODE_SIGN_STYLE", on ? "Automatic" : "Manual")
        guard on else { return }
        let configurations = configuration.map { [$0] } ?? configurationNames(target: target)
        let identities = configurations.compactMap { resolve(target: target, configuration: $0)?.settings["CODE_SIGN_IDENTITY"] }
        set("PROVISIONING_PROFILE_SPECIFIER", "")
        set("PROVISIONING_PROFILE", "")
        if identities.contains(where: { !Self.isCertificateKind($0) }) { set("CODE_SIGN_IDENTITY", "Apple Development") }
    }

    /// Whether a `CODE_SIGN_IDENTITY` is a kind automatic signing keeps.
    static func isCertificateKind(_ identity: String) -> Bool {
        identity.isEmpty || identity == "-" || certificateKinds.contains(identity)
    }

    static let certificateKinds: Set<String> = ["Apple Development", "Apple Distribution", "iPhone Developer", "iPhone Distribution",
                                                 "Mac Developer", "Developer ID Application", "3rd Party Mac Developer Application"]

    func configurationNames(target: String) -> [String] { configurations(of: target).names }
}
