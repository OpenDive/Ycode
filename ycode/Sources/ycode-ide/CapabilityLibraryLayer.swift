import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell

/// The capability library inside the workspace window (owner decision,
/// 2026-12-15; `workflows-observed.md` §5): a 681 × 504 panel centred over
/// the window, as the macOS IDE's `CapabilityLibraryPanel` floats it over
/// its window. Signing & Capabilities' "+ Capability" opens it for the
/// shown project editor; adding a capability, Escape or a click outside
/// the panel closes it. The library itself is `ProjectEditorCapabilityLibrary`.
struct CapabilityLibraryLayer: View {
    var model: WorkspaceShellModel

    var body: some View {
        if let editor = model.shownProjectEditor, let library = editor.capabilityLibrary {
            ZStack {
                // A click elsewhere in the window closes it, as the macOS
                // panel closes when it stops being key.
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { editor.closeCapabilityLibrary() }
                    .shellTarget("capability library outside")
                CapabilityLibraryPanelView(library: library, editor: editor)
            }
        }
    }
}

/// The panel's chrome around the library: rounded corners and a shadow,
/// the macOS panel's glass corner radius.
struct CapabilityLibraryPanelView: View {
    var library: CapabilityLibraryShellModel
    var editor: ProjectEditorShellModel
    @Environment(\.colorScheme) private var scheme

    /// The macOS panel's corner radius (`CapabilityLibraryPanel`).
    static let cornerRadius: CGFloat = 18

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        ProjectEditorCapabilityLibrary(library: library, editor: editor)
            .clipShape(shape)
            .background { shape.fill(PopoverChrome.fill(scheme)).shadow(color: Color.black.opacity(dark ? 0.5 : 0.2), radius: 20, y: 8) }
            .overlay { shape.stroke(PopoverChrome.edge(scheme), lineWidth: 1) }
            // Clicks inside the panel stay in it.
            .onTapGesture {}
            .shellTarget("capability library panel")
    }
}
