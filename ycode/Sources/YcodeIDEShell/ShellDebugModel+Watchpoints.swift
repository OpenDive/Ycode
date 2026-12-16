import Foundation
import YcodeIDECore

/// Watch Variable ▸ Write / Read / Read & Write on the Linux IDE (P-129,
/// L-169, L-093): a watchpoint on the variable (DAP `dataBreakpointInfo` +
/// `setDataBreakpoints`, `WorkspaceSession.watch`), as the macOS IDE's
/// variables menu; watch expressions stay Add Expression…'s.
extension ShellDebugModel {
    /// The submenu's items: title and the DAP access type.
    public static let watchAccessItems: [(title: String, access: String)] = [("Write", "write"), ("Read", "read"), ("Read & Write", "readWrite")]

    /// Sets a watchpoint on a frame variable or an aggregate's member.
    public func watchVariable(_ row: VariableRow, access: String) {
        Task { @MainActor in _ = await session.watch(row.name, container: row.container, access: access) }
    }
}
