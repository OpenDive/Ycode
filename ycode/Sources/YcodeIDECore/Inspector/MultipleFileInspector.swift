import Foundation

/// The File inspector with several files selected (P-091;
/// `workflows-observed.md` §4, two Swift files):
/// - **Identity and Type**: Name an empty field with the placeholder
///   "Multiple Values"; Type "Default - <type>"; Location "Relative to
///   Group" (disabled) with a folder button; Full Path "Multiple Values";
///   Working Copy; Relative Path "Multiple Values".
/// - **On Demand Resource Tags**: a disabled field, "Only resources are
///   taggable".
/// - **Target Membership**: one row per target with a checkbox (on, off,
///   or mixed when only some files are members), the target's glyph, its
///   name and "Default"; Add ("Choose which targets include these
///   files"), Remove ("Remove these files from selected targets",
///   disabled) and Edit ("Edit target membership options", disabled).
/// - **Text Settings**: "No Explicit Encoding", "No Explicit Line
///   Endings", the indentation controls.
/// Both IDEs build theirs from this.
///
/// Open (best evidence, `docs/beta7/b7-scm.md`): files of different types
/// (here Type reads "Multiple Values"), a folder in the selection (here it
/// counts as a file), which targets get a row (here every target of the
/// project, so a checkbox adds the files).
public enum MultipleFileInspector {
    /// A checkbox's state for the selection.
    public enum State: Equatable, Sendable { case on, off, mixed }

    /// One target's row.
    public struct Target: Equatable, Sendable {
        public var targetID: String
        public var name: String
        public var state: State
        /// Every file's membership in it can be changed.
        public var isEditable: Bool
    }

    public static let multipleValues = "Multiple Values"
    public static let location = "Relative to Group"
    public static let tagsPlaceholder = "Only resources are taggable"
    public static let addHelp = "Choose which targets include these files"
    public static let removeHelp = "Remove these files from selected targets"
    public static let editHelp = "Edit target membership options"
    /// Remove and Edit stay disabled with several files selected.
    public static let removeEnabled = false
    public static let editEnabled = false
    /// The text under each target's name.
    public static let membershipKind = "Default"

    /// A checkbox's help: the selection is "these files".
    public static func membershipHelp(_ target: String) -> String { "Include these files in \(target)" }
    /// The sections, in order.
    public static let sections = ["Identity and Type", "On Demand Resource Tags", "Target Membership", "Text Settings"]
    /// The Identity rows whose value is "Multiple Values".
    public static let multipleValueRows = ["Full Path", "Relative Path"]

    /// Type: "Default - <type>" when every file has the same type, else
    /// "Multiple Values".
    public static func type(_ typeNames: [String]) -> String {
        guard let first = typeNames.first, typeNames.allSatisfy({ $0 == first }) else { return multipleValues }
        return "Default - " + first
    }

    /// The targets of the files' project, each with the selection's state:
    /// on when every file is a member, off when none is, mixed otherwise.
    /// Targets in the order the first file lists them.
    public static func targets(_ infos: [FileInspectorInfo]) -> [Target] {
        guard let first = infos.first else { return [] }
        return first.memberships.map { m in
            let all = infos.compactMap { $0.memberships.first { $0.targetID == m.targetID } }
            let members = all.filter(\.isMember).count
            let state: State = members == 0 ? .off : members == infos.count ? .on : .mixed
            let editable = all.count == infos.count && all.allSatisfy(\.isEditable)
            return Target(targetID: m.targetID, name: m.name, state: state, isEditable: editable)
        }
    }

    /// A click on a checkbox: off or mixed → every file a member; on →
    /// none.
    public static func newMembership(after state: State) -> Bool { state != .on }
}
