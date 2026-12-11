import AppKit
import YcodeIDECore

/// The document-items menu with its filter field (P-074, `editor-depth-observed.md`
/// §7): a field at the menu's top with a magnifier, the typed text and a
/// clear button, which takes the keyboard when the menu opens; typing
/// narrows the rows (`JumpBarSegmentMenus.filtered`). ⌃6 and the symbol
/// segment open it. The field's row (and the separator under it) shows
/// only once something is typed (`JumpBarSegmentMenus.showsFilterField`,
/// beta 7): until then its row is zero points high, the field clipped but
/// still holding the keyboard.
@MainActor
final class JumpBarFilterMenu: NSObject, NSMenuDelegate, NSSearchFieldDelegate {
    let menu: NSMenu
    let field = NSSearchField()
    /// The field's row (its menu item's view).
    let fieldRow: NSView
    let rows: [JumpBarMenuItem]
    let target: JumpBarMenuTarget
    /// The query the rows were last narrowed to (tests).
    private(set) var query = ""

    init(rows: [JumpBarMenuItem], target: JumpBarMenuTarget) {
        self.rows = rows
        self.target = target
        menu = NSMenu(title: "Document Items")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: JumpBarSegmentMenus.filterFieldRowHeight))
        box.clipsToBounds = true
        fieldRow = box
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        field.placeholderString = JumpBarSegmentMenus.filterPlaceholder
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.font = .menuFont(ofSize: 0)
        field.frame = NSRect(x: 10, y: 4, width: 240, height: 22)
        field.autoresizingMask = [.width]
        box.autoresizingMask = [.width]
        box.addSubview(field)
        let fieldItem = NSMenuItem()
        fieldItem.view = box
        fieldItem.identifier = NSUserInterfaceItemIdentifier("jump-bar-filter")
        menu.addItem(fieldItem)
        menu.addItem(.separator())
        fill(rows)
        showFieldRow()
    }

    /// Whether the field's row shows now (tests).
    var isFieldRowShown: Bool { fieldRow.frame.height > 0 && menu.items.count > 1 && !menu.items[1].isHidden }

    /// The field's row shows once something is typed; AppKit resizes an
    /// open menu when an item's view changes height.
    private func showFieldRow() {
        let shown = JumpBarSegmentMenus.showsFilterField(query: query)
        var f = fieldRow.frame
        f.size.height = shown ? JumpBarSegmentMenus.filterFieldRowHeight : 0
        fieldRow.frame = f
        field.frame.origin.y = shown ? 4 : -26
        menu.items[1].isHidden = !shown
    }

    /// The rows after the field.
    private func fill(_ items: [JumpBarMenuItem]) {
        while menu.items.count > 2 { menu.removeItem(at: 2) }
        for i in items { menu.addItem(JumpBarMenuBuilder.menuItem(i, target: target)) }
    }

    /// Narrows the rows to `q` (the field's text).
    func filter(_ q: String) {
        query = q
        fill(JumpBarSegmentMenus.filtered(rows, query: q))
        showFieldRow()
    }

    /// The rows shown now (tests): their titles.
    var shownTitles: [String] { menu.items.dropFirst(2).map(\.title) }

    func controlTextDidChange(_ obj: Notification) { filter(field.stringValue) }

    func menuWillOpen(_ menu: NSMenu) {
        DispatchQueue.main.async { [field] in field.window?.makeFirstResponder(field) }
    }
}
