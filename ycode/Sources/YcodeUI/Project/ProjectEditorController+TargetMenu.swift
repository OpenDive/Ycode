import AppKit
import YcodeIDECore

/// P-103: the target list's context menu (Duplicate, Delete, Build in
/// Active Scheme). The items come from `ProjectEditorChrome.targetMenu`;
/// the scheme state belongs to the window (B7-SCHEMES), which sets
/// `buildsInActiveScheme` and `setBuildsInActiveScheme`.
extension ProjectEditorController: NSMenuDelegate {
    func targetContextMenu() -> NSMenu {
        let menu = NSMenu(title: "Target")
        menu.identifier = .init("targetContextMenu")
        menu.delegate = self
        menu.autoenablesItems = false
        return menu
    }

    /// The target under the click (or the selected one).
    var contextTarget: String? {
        let row = sidebar.clickedRow >= 0 ? sidebar.clickedRow : sidebar.selectedRow
        guard row >= 0, row < sidebarRows.count else { return nil }
        return sidebarRows[row].target
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.identifier?.rawValue == "targetContextMenu" else { return }
        fillTargetMenu(menu, target: contextTarget)
    }

    /// Fills `menu` for `target` (nil: the project row, no items).
    func fillTargetMenu(_ menu: NSMenu, target: String?) {
        menu.removeAllItems()
        guard let target else { return }
        let state = buildsInActiveScheme?(target)
        // The item is enabled when there is an active scheme and the
        // window can change it.
        for m in ProjectEditorChrome.targetMenu(buildsInActiveScheme: state ?? false,
                                                hasActiveScheme: state != nil && setBuildsInActiveScheme != nil) {
            if m.action == .separator { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title: m.title, action: #selector(targetMenuChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [m.action.rawValue, target]
            item.isEnabled = m.enabled
            item.state = m.checked ? .on : .off
            menu.addItem(item)
        }
    }

    /// The context menu's items for `target` (tests).
    public func targetMenuItems(for target: String) -> [NSMenuItem] {
        let menu = targetContextMenu()
        fillTargetMenu(menu, target: target)
        return menu.items
    }

    @objc func targetMenuChosen(_ item: NSMenuItem) {
        guard let pair = item.representedObject as? [String], pair.count == 2,
              let action = ProjectEditorChrome.MenuItem.Action(rawValue: pair[0]) else { return }
        let t = pair[1]
        switch action {
        case .duplicate: duplicateTarget(t)
        case .delete:
            select(target: t)
            removeTargetClicked()
        case .buildInActiveScheme: setBuildsInActiveScheme?(t, item.state != .on)
        case .separator: break
        }
    }

    /// Duplicates a target ("<name> copy") and selects the copy.
    @discardableResult
    public func duplicateTarget(_ name: String) -> String? {
        guard let copy = model.duplicateTarget(named: name) else { return nil }
        onChange?(model.proj)
        reloadSidebar()
        select(target: copy, tab: tab)
        return copy
    }
}
