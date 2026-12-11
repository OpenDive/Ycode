import AppKit
import YcodeIDECore

/// Menu-bar items wired in beta 7's fix round (B7-FIX-WIRING) that the
/// window performs. The Linux IDE performs the same items in
/// `ShellMenuWiring.swift`.
extension WorkspaceWindowController {
    /// Debug ▸ View Debugging ▸ Capture View Hierarchy
    /// (`workflows-observed.md` §8 item 9): what the debug bar's Debug
    /// View Hierarchy button does, its note shown from that button. The
    /// menu bar enables it while debugging (`MenuStateRules`). Its own
    /// selector: the debug area's `debugViewHierarchy(_:)` takes the bar's
    /// button and is in the responder chain while the console has focus.
    @objc func captureViewHierarchy(_ sender: Any?) {
        guard session.debugClient != nil else { NSSound.beep(); return }
        showDebugArea(true)
        window?.layoutIfNeeded()
        debugArea.showCaptureNote(fromBarButton: "debugViewHierarchy:")
    }
}

extension DebugAreaController {
    /// Shows a capture button's note from that button in the debug bar,
    /// as clicking it does (the menu bar's Capture View Hierarchy).
    func showCaptureNote(fromBarButton action: String) {
        _ = view
        if let b = barButtonViews.first(where: { $0.action == Selector(action) }) {
            showCaptureNote(action, from: b)
        } else {
            lastCaptureNote = captureNote(action)
        }
    }
}
