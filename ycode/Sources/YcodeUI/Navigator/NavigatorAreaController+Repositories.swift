import AppKit
import YcodeIDECore

/// The Source Control navigator's Repositories tree (B7-F14,
/// `RepositoriesExpansion`): it opens collapsed (the repository visible, its
/// children not), remembers what the person opened per workspace, and an
/// option-click on a disclosure triangle opens or closes the row and every
/// row under it. A refresh keeps what is open.
extension NavigatorAreaController {
    /// The Changes | Repositories control's inset from each side.
    static let modeControlInset = CGFloat(RepositoriesViewStyle.modeControlInset)

    /// The keys of the expanded Source Control rows (nil: none shown yet).
    func expandedSourceControlKeys() -> Set<String>? {
        // Only a refresh of the Repositories tree keeps them (not the
        // switch from Changes).
        guard isViewLoaded, selectedIndex == 1, outline.numberOfRows > 0, Self.isRepositoriesTree(shownRoots) else { return nil }
        var keys = Set<String>()
        for r in 0..<outline.numberOfRows {
            guard let item = outline.item(atRow: r) as? OutlineItem, outline.isItemExpanded(item) else { continue }
            keys.insert(Self.expansionKey(item))
        }
        return keys
    }

    static func isRepositoriesTree(_ roots: [OutlineItem]) -> Bool {
        roots.contains { $0.children.contains { $0.scmKey == "group:Branches" } }
    }

    static func expansionKey(_ item: OutlineItem) -> String { item.scmKey ?? "title:" + item.title }

    /// Expands the Source Control rows: `kept` (a refresh), else the
    /// workspace's saved rows, else none (`RepositoriesExpansion.initial`);
    /// the Changes tree opens fully.
    func expandSourceControlRows(keeping kept: Set<String>?) {
        let roots = shownRoots
        guard Self.isRepositoriesTree(roots) else { outline.expandItem(nil, expandChildren: true); return }
        let keys = kept ?? savedSourceControlExpansion ?? RepositoriesExpansion.initial
        applyingSourceControlExpansion = true
        defer { applyingSourceControlExpansion = false }
        func walk(_ item: OutlineItem) {
            guard keys.contains(Self.expansionKey(item)) else { return }
            outline.expandItem(item)
            item.children.forEach(walk)
        }
        roots.forEach(walk)
    }

    /// A Repositories row opened or closed (the outline's notification):
    /// with the option key held, its whole subtree follows; the open rows
    /// are saved for the workspace.
    func sourceControlExpansionChanged(_ n: Notification, expanded: Bool) {
        guard selectedIndex == 1, !applyingSourceControlExpansion, Self.isRepositoriesTree(shownRoots) else { return }
        if NSEvent.modifierFlags.contains(.option), let item = n.userInfo?["NSObject"] as? OutlineItem {
            setSourceControlRowExpanded(item, expanded, recursive: true)
            return
        }
        saveSourceControlExpansion()
    }

    /// Opens or closes a Repositories row (`recursive`: and every row under
    /// it, an option-click), then saves what is open.
    func setSourceControlRowExpanded(_ item: OutlineItem, _ on: Bool, recursive: Bool) {
        applyingSourceControlExpansion = true
        if on { outline.expandItem(item, expandChildren: recursive) } else { outline.collapseItem(item, collapseChildren: recursive) }
        applyingSourceControlExpansion = false
        saveSourceControlExpansion()
    }

    /// The same by row key (tests, the keyboard); false when no shown row has it.
    @discardableResult
    public func setSourceControlRowExpanded(key: String, _ on: Bool, recursive: Bool) -> Bool {
        guard isViewLoaded, selectedIndex == 1 else { return false }
        for r in 0..<outline.numberOfRows {
            guard let item = outline.item(atRow: r) as? OutlineItem, Self.expansionKey(item) == key else { continue }
            setSourceControlRowExpanded(item, on, recursive: recursive)
            return true
        }
        return false
    }

    /// The keys of the shown Source Control rows, in order (tests).
    public var shownSourceControlKeys: [String] {
        guard isViewLoaded, selectedIndex == 1 else { return [] }
        return (0..<outline.numberOfRows).compactMap { (outline.item(atRow: $0) as? OutlineItem).map(Self.expansionKey) }
    }

    func saveSourceControlExpansion() {
        let keys = expandedSourceControlKeys() ?? []
        savedSourceControlExpansion = keys
        onSourceControlExpansionChange?(keys)
    }
}
