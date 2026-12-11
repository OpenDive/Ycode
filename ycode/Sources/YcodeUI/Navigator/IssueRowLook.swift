import AppKit
import YcodeIDECore

/// The Issue navigator's group and file rows (`reference-ui-6.md` §5.1;
/// parity inventory P-046): the project row shows the project's icon (the
/// app icon's small master, as the Project navigator's top row,
/// `navigators.md` §6), a target row the target glyph, and a file row its
/// file-type icon (the language logo or Ycode's glyph, in the Project
/// navigator's tint). The Linux IDE uses the same choices
/// (`OutlineRows.issues`).
@MainActor
enum IssueRowLook {
    /// A target row's glyph (an app's outline).
    static let targetSymbol = IssueNavigatorRowIcons.targetSymbol

    static func groupRow(_ row: OutlineItem, kind: IssueNavigatorModel.GroupRow.Kind) {
        if kind == .project { row.rowIcon = IssueNavigatorRowIcons.project() }
    }

    static func fileRow(title: String, file: String, children: [OutlineItem]) -> OutlineItem {
        let name = (file as NSString).lastPathComponent
        let tint = WorkspaceChrome.iconTint(kind: .file, name: name)
        let row = OutlineItem(title: title, symbol: OutlineItem.fileSymbol(file), tint: OutlineItem.color(tint), children: children)
        row.rowIcon = IssueNavigatorRowIcons.file(file)
        row.unfocusedTint = OutlineItem.unfocusedColor(tint)
        return row
    }
}
