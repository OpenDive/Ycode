import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell

/// The capability library in a window of its own, 681 × 504, as the
/// reference's separate dialog window and the macOS IDE's
/// `CapabilityLibraryPanel` (P-099, P-107; `docs/beta7/b7-project-linux.md`).
/// Signing & Capabilities' "+ Capability" opens it for its project editor
/// (`ProjectEditorView`); adding a capability or Escape closes the library,
/// and with it the window; closing the window closes the library.
@MainActor
enum CapabilityLibraryWindow {
    /// The window's scene id.
    static let id = "capability-library"
    /// The project editor whose library the window shows.
    static weak var editor: ProjectEditorShellModel?
    /// Closes the window (set when it appears).
    static var dismiss: (() -> Void)?

    /// The library opened or closed in `editor`: the window follows.
    static func libraryChanged(in editor: ProjectEditorShellModel, open: Bool) {
        if open {
            Self.editor = editor
            ShellApp.model.openWindow(id)
        } else if Self.editor === editor {
            dismiss?()
        }
    }
}

/// The window's content: the open library, or nothing once it closed.
struct CapabilityLibraryWindowView: View {
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            if let e = CapabilityLibraryWindow.editor, let lib = e.capabilityLibrary {
                ProjectEditorCapabilityLibrary(library: lib, editor: e)
            } else {
                Color.clear
            }
        }
        .frame(width: CGFloat(CapabilityCatalog.panelSize.width), height: CGFloat(CapabilityCatalog.panelSize.height))
        .onAppear {
            let dismiss = dismissWindow
            CapabilityLibraryWindow.dismiss = { dismiss(id: CapabilityLibraryWindow.id) }
        }
        // Closing the window closes the library.
        .onDisappear { CapabilityLibraryWindow.editor?.closeCapabilityLibrary() }
        .shellTarget("capability library window")
    }
}
