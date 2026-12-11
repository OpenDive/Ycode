import AppKit
import YcodeIDECore

/// Several files selected in the project navigator show the File inspector
/// for all of them (P-091, `InspectorAreaController+MultipleFiles.swift`);
/// back to one file, its own.
extension NavigatorAreaController {
    /// The selected project rows' files (folders and groups left out).
    var selectedProjectFiles: [URL] {
        guard isViewLoaded, selectedIndex == 0 else { return [] }
        return outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? OutlineItem }
            .compactMap { item in item.path.flatMap { item.nodeKind == .file ? URL(fileURLWithPath: $0) : nil } }
    }

    func inspectSelectedProjectFiles() {
        guard !selectionFromOpen.value, selectedIndex == 0,
              let wc = view.window?.windowController as? WorkspaceWindowController else { return }
        let files = selectedProjectFiles
        if files.count > 1 {
            wc.inspector.show(files: files)
        } else if files.count == 1, wc.inspector.shownFiles.count > 1 {
            wc.inspector.show(file: files[0])
        }
    }
}
