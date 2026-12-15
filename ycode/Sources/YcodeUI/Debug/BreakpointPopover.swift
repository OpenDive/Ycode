import AppKit
import YcodeIDECore

/// What a breakpoint context menu item runs (P-125).
final class BreakpointMenuChoice: NSObject {
    let command: BreakpointMenuCommand
    let refs: [BreakpointRef]
    init(_ command: BreakpointMenuCommand, _ refs: [BreakpointRef]) {
        self.command = command
        self.refs = refs
    }
}

/// Closes the edit popover in one frame (P-126, P-196): the opening keeps
/// the system's animation, the closing has none.
@MainActor final class BreakpointPopoverDelegate: NSObject, NSPopoverDelegate {
    static let shared = BreakpointPopoverDelegate()
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        if BreakpointEditorLayout.closesInOneFrame { popover.animates = false }
        return true
    }
}

/// The breakpoint edit popover's placement and the breakpoint context
/// menu of the gutter and the Breakpoint navigator (P-125, P-126).
extension WorkspaceWindowController {
    /// Shows `c` for a line's breakpoint: below the line, centred on the
    /// gutter's breakpoint marker, arrow up (`BreakpointEditorLayout`, §8). Returns the
    /// anchor (gutter coordinates), nil when the window or line is not shown.
    @discardableResult
    func presentBreakpointEditor(_ c: BreakpointEditorController, line: Int) -> NSRect? {
        c.frameVariables = session.variables.map(\.name)   // B7-F14: the Condition field's completion
        guard window?.isVisible == true, let anchor = editor.gutter.breakpointArrowRect(line: line) else { return nil }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = BreakpointPopoverDelegate.shared
        popover.contentViewController = c
        c.onEscape = { [weak self] in self?.closeBreakpointEditor() }   // §8: Escape closes it
        // The gutter is flipped: its bottom edge is maxY.
        popover.show(relativeTo: anchor, of: editor.gutter, preferredEdge: editor.gutter.isFlipped ? .maxY : .minY)
        lastBreakpointPopover = popover
        return anchor
    }

    /// The open edit popover (tests).
    var lastBreakpointPopover: NSPopover? {
        get { objc_getAssociatedObject(self, &BreakpointPopoverKey.popover) as? NSPopover }
        set { objc_setAssociatedObject(self, &BreakpointPopoverKey.popover, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// B7-F15: an open editor's Condition field completes the names of
    /// the frame the program is stopped in now (it opened before the stop,
    /// or before the frame's variables were read).
    func refreshBreakpointEditorVariables() {
        guard let c = lastBreakpointPopover?.contentViewController as? BreakpointEditorController else { return }
        c.frameVariables = session.variables.map(\.name)
    }

    /// Closes the edit popover in one frame (Escape and outside clicks go
    /// through the delegate).
    public func closeBreakpointEditor() {
        guard let p = lastBreakpointPopover else { return }
        p.animates = false
        p.close()
        lastBreakpointPopover = nil
    }

    // MARK: Context menu (P-125)

    /// Connects an editor's gutter to the gutter marker's own menu (§8).
    func wireBreakpointMenu(_ e: SourceEditorController) {
        e.gutter.onBreakpointMenu = { [weak self, weak e] line in
            guard let self, let path = e?.fileURL?.path else { return nil }
            let menu = NSMenu()
            menu.autoenablesItems = false
            for item in self.breakpointMenuItems(BreakpointMenu.gutterEntries(for: [.line(file: path, line: line)], store: self.session.breakpoints),
                                                 refs: [.line(file: path, line: line)]) {
                menu.addItem(item)
            }
            return menu
        }
    }

    /// The Breakpoint navigator row's items for `refs` (the shared
    /// `BreakpointMenu` table).
    public func breakpointMenuItems(for refs: [BreakpointRef]) -> [NSMenuItem] {
        breakpointMenuItems(BreakpointMenu.entries(for: refs, store: session.breakpoints, container: session.model.displayName), refs: refs)
    }

    func breakpointMenuItems(_ entries: [BreakpointMenuEntry], refs: [BreakpointRef]) -> [NSMenuItem] {
        var out: [NSMenuItem] = []
        for e in entries {
            if e.separatorBefore, !out.isEmpty { out.append(.separator()) }
            let item = NSMenuItem(title: e.title, action: #selector(breakpointMenuChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = BreakpointMenuChoice(e.command, refs)
            // Ycode edits line breakpoints in the popover; symbolic and
            // exception ones through the "+" menu's own prompts.
            item.isEnabled = e.isEnabled && (e.command != .edit || Self.isLine(refs.first))
            if e.command == .moveTo {
                let sub = NSMenu()
                sub.autoenablesItems = false
                for t in e.submenu {
                    let s = NSMenuItem(title: t.title, action: nil, keyEquivalent: "")
                    s.state = t.isChecked ? .on : .off
                    s.isEnabled = t.isEnabled
                    // §8: "User" with a user glyph, the project with its glyph.
                    s.image = t.glyph == .user ? NSImage(systemSymbolName: "person.fill", accessibilityDescription: t.title)
                        : NavigatorRowImages.ycodeMark(side: 16)
                    sub.addItem(s)
                }
                item.submenu = sub
                item.action = nil
            }
            out.append(item)
        }
        return out
    }

    static func isLine(_ r: BreakpointRef?) -> Bool {
        if case .line? = r { return true }
        return false
    }

    @objc func breakpointMenuChosen(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? BreakpointMenuChoice else { return }
        performBreakpointMenu(choice.command, refs: choice.refs)
    }

    /// Runs a context-menu command: Edit Breakpoint… opens the popover at
    /// the line (opening its file first), the others change the breakpoints.
    public func performBreakpointMenu(_ c: BreakpointMenuCommand, refs: [BreakpointRef]) {
        switch c {
        case .reveal:
            if case .line(let file, let line)? = refs.first { revealInBreakpointNavigator(file: file, line: line) }
            return
        case .help:
            NSWorkspace.shared.open(ProductIdentity.helpURL)
            return
        default: break
        }
        if c == .edit {
            guard case .line(let file, let line)? = refs.first else { return }
            if editor.fileURL?.standardizedFileURL.path != URL(fileURLWithPath: file).standardizedFileURL.path {
                openFromNavigator(path: file, line: line)
            }
            editor.reveal(line: line)
            editor.view.layoutSubtreeIfNeeded()
            editBreakpoint(file: file, line: line)
            return
        }
        BreakpointMenu.perform(c, refs: refs, store: &session.breakpoints)
    }
}

extension WorkspaceWindowController {
    /// The gutter menu's Reveal in Breakpoints Navigator (§8): the
    /// Breakpoint navigator, with the line's row selected.
    public func revealInBreakpointNavigator(file: String, line: Int) {
        navigatorItem.isCollapsed = false
        navigator.showsCodingAssistant = false
        if navigator.selectedIndex != 7 { navigator.select(7) }
        updateToolbarState()
        navigator.selectBreakpointRow(.line(file: file, line: line))
    }
}

extension NavigatorAreaController {
    /// Selects the row of a breakpoint, expanding its parents.
    @discardableResult
    public func selectBreakpointRow(_ ref: BreakpointRef) -> Bool {
        outline.expandItem(nil, expandChildren: true)
        for r in 0..<outline.numberOfRows where (outline.item(atRow: r) as? OutlineItem)?.breakpointRef == ref {
            outline.selectRowIndexes([r], byExtendingSelection: false)
            outline.scrollRowToVisible(r)
            return true
        }
        return false
    }

    /// The selected rows' breakpoints (tests).
    public var selectedBreakpointRefs: [BreakpointRef] {
        outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? OutlineItem)?.breakpointRef }
    }
}

private enum BreakpointPopoverKey {
    nonisolated(unsafe) static var popover = 0
}
