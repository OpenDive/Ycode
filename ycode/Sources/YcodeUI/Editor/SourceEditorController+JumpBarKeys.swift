import AppKit
import YcodeIDECore

/// ⌃1–⌃6 in the source editor (B7-F15-EDITOR, item 5;
/// `JumpBarMenuKeys`): the menu bar normally takes them (View ▸ Editor).
/// One it does not take reaches the text view because its item is
/// disabled, for example ⌃3 (Show Next History) with no forward history,
/// which then typed its digit. The editor sends the command itself when
/// its menu has rows, else does nothing; it never types the digit.
extension SourceEditorController {
    /// True when `event` is one of the jump-bar keys (it is then handled).
    func handleJumpBarMenuKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let key = event.charactersIgnoringModifiers?.lowercased(),
              let name = JumpBarMenuKeys.action(key: key, modifiers: Self.menuModifiers(event.modifierFlags)) else { return false }
        let selector = NSSelectorFromString(name)
        if let wc = view.window?.windowController as? WorkspaceWindowController, let kind = JumpBarMenu.action(selector),
           kind == .relatedItems || kind == .documentItems || !wc.jumpBarEntries(kind).isEmpty {
            NSApp.sendAction(selector, to: wc, from: textView)
        }
        return true
    }

    /// The command modifiers held (device-independent ones only).
    static func menuModifiers(_ flags: NSEvent.ModifierFlags) -> MenuCommand.Modifiers {
        let f = flags.intersection(.deviceIndependentFlagsMask)
        var m: MenuCommand.Modifiers = []
        if f.contains(.control) { m.insert(.control) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.command) { m.insert(.command) }
        return m
    }
}
