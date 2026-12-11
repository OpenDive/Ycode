import AppKit
import YcodeIDECore

/// The change bar's menu (P-135, `ChangeBarMenu`): a click on a bar in the
/// gutter opens Show Change, Stage Change and Discard Change for that bar's
/// region, under the pointer.
extension WorkspaceWindowController {
    /// Tests build the menu without the pop-up's tracking loop.
    public nonisolated(unsafe) static var suppressesChangeBarPopUp = false

    /// The menu for the bar on `line` of `e`; it pops up under the pointer
    /// when the window is on screen.
    @discardableResult
    public func popUpChangeBarMenu(line: Int, in e: SourceEditorController) -> NSMenu? {
        guard let region = e.gutter.changeRegion(atLine: line) else { return nil }
        let menu = NSMenu(title: "Change")
        menu.autoenablesItems = false
        for item in ChangeBarMenu.items(for: region) {
            let m = NSMenuItem(title: item.title, action: #selector(changeBarMenuItem(_:)), keyEquivalent: "")
            m.isEnabled = item.isEnabled
            m.target = self
            m.representedObject = ChangeBarChoice(action: item.action, line: line, editor: e)
            menu.addItem(m)
        }
        // Only from a real click (tests call the gutter's handler directly).
        if window?.isVisible == true, !Self.suppressesChangeBarPopUp, let ev = NSApp.currentEvent, ev.type == .leftMouseDown, ev.window === window {
            let g = e.gutter
            menu.popUp(positioning: nil, at: g.convert(ev.locationInWindow, from: nil), in: g)
        }
        return menu
    }

    @objc func changeBarMenuItem(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? ChangeBarChoice, let e = c.editor else { return }
        performChangeBarAction(c.action, line: c.line, in: e)
    }

    /// One of the menu's actions on the region at `line`.
    public func performChangeBarAction(_ action: ChangeBarMenu.Action, line: Int, in e: SourceEditorController) {
        switch action {
        case .show:
            showChangeInCodeReview(line: line, in: e)
        case .stage:
            _ = stageChange(line: line, in: e)
        case .discard:
            discardChange(line: line, in: e)
        }
    }

    /// Stage Change: only the region's lines go into the index (in the
    /// background); the bars and the navigator follow.
    @discardableResult
    public func stageChange(line: Int, in e: SourceEditorController) -> Task<Void, Never>? {
        guard let repo = repository, let url = e.fileURL else { NSSound.beep(); return nil }
        let text = e.text
        return Task { [weak self, weak e] in
            let ok = await Task.detached { (try? repo.stageChange(of: url.path, line: line, workingText: text)) ?? false }.value
            if !ok { NSSound.beep() }
            e?.refreshSourceChanges()
            self?.sourceControl.scheduleRefresh()
        }
    }

    /// Discard Change: the region's lines return to the index version, as
    /// one edit the user can undo; the file is not saved.
    public func discardChange(line: Int, in e: SourceEditorController) {
        guard let base = e.changeBaselineCache?.base, e.changeBaselineCache?.url == e.fileURL else { NSSound.beep(); return }
        let baseText = base.index ?? base.head ?? ""
        guard let hunk = ChangeHunk.at(line: line, text: e.text, base: baseText) else { NSSound.beep(); return }
        e.replaceText(with: hunk.reverted(e.text, to: baseText), actionName: ChangeBarMenu.discardTitle)
        e.recomputeSourceChanges()
    }
}

/// What a change-bar menu item acts on.
final class ChangeBarChoice: NSObject {
    let action: ChangeBarMenu.Action
    let line: Int
    weak var editor: SourceEditorController?

    init(action: ChangeBarMenu.Action, line: Int, editor: SourceEditorController) {
        self.action = action
        self.line = line
        self.editor = editor
    }
}
