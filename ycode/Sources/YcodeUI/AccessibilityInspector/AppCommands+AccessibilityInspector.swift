import AppKit
import YcodeIDECore

extension AppCommands {
    /// Ycode ▸ Open Developer Tool ▸ Accessibility Inspector: the inspector's
    /// one window, brought forward when open.
    @objc public func showAccessibilityInspector(_ sender: Any?) { AccessibilityInspectorWindowController.show() }
}
