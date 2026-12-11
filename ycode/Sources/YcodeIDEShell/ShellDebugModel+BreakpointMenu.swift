import Foundation
import YcodeIDECore

// The Linux IDE's breakpoint context menu, "+" menu and the edit
// popover's new fields (P-125, P-126; the shared tables are
// `BreakpointMenu` and `BreakpointEditorLayout` in YcodeIDECore). No
// toolkit types.

extension ShellDebugModel {
    // MARK: Context menu (P-125)

    /// The breakpoint a Breakpoint navigator row stands for.
    public func breakpointRef(row id: String) -> BreakpointRef? {
        if let loc = breakpointRows.first(where: { $0.id == id })?.location { return .line(file: loc.file, line: loc.line) }
        if id.hasPrefix("symbolic:"), let i = Int(id.dropFirst("symbolic:".count)) { return .symbolic(index: i) }
        if id.hasPrefix("exception:") { return .exception(filter: String(id.dropFirst("exception:".count))) }
        return nil
    }

    /// Move Breakpoint To ›'s project: the workspace.
    var breakpointContainerName: String { workspace?.workspaceName ?? session.model.displayName }

    /// The Breakpoint navigator row's context menu.
    public func breakpointMenu(for refs: [BreakpointRef]) -> [BreakpointMenuEntry] {
        BreakpointMenu.entries(for: refs, store: breakpoints, container: breakpointContainerName)
    }

    /// The gutter marker's own, shorter menu (§8).
    public func gutterBreakpointMenu(for refs: [BreakpointRef]) -> [BreakpointMenuEntry] {
        BreakpointMenu.gutterEntries(for: refs, store: breakpoints)
    }

    /// A command of the context menu. Edit Breakpoint… opens the popover
    /// at `anchor` (the gutter's arrow) or at the row `rowID`.
    public func performBreakpointMenu(_ c: BreakpointMenuCommand, refs: [BreakpointRef], anchor: CGRect? = nil, rowID: String? = nil) {
        switch c {
        case .edit:
            guard let r = refs.first else { return }
            if let rowID { editBreakpointRow(rowID) } else if case .line(let f, let l) = r { editBreakpoint(file: f, line: l, anchor: anchor) }
        case .reveal:
            if case .line(let f, let l)? = refs.first { revealInBreakpointNavigator(file: f, line: l) }
        case .help:
            workspace?.languageFeatures.openExternally(ProductIdentity.helpURL)
        default:
            if case .symbolic(let i)? = breakpointEditor?.target, c == .delete || c == .deleteDisabled,
               refs.contains(.symbolic(index: i)) || c == .deleteDisabled {
                breakpointEditor = nil
            }
            BreakpointMenu.perform(c, refs: refs, store: &session.breakpoints)
        }
    }

    // MARK: "+" menu (L-168)

    /// The "+" menu's kinds: the six of the macOS IDE, all enabled (§8).
    public func isAddKindEnabled(_ k: BreakpointAddKind) -> Bool { k.isAvailable }

    public func add(_ k: BreakpointAddKind) {
        guard isAddKindEnabled(k) else { return }
        switch k {
        case .swiftError: addSwiftErrorBreakpoint()
        case .exception: addExceptionBreakpoint()
        case .symbolic: addSymbolicBreakpoint()
        case .runtimeIssue, .constraintError, .testFailure:
            // Symbolic breakpoints on the reports' public hooks, as the
            // macOS IDE adds (`BreakpointAddKind.hookSymbols`).
            for n in k.hookSymbols ?? [] where !breakpoints.symbolic.contains(where: { $0.name == n }) {
                session.breakpoints.symbolic.append(.init(name: n))
            }
            revealBreakpointNavigator()
        }
    }

    // MARK: Edit popover (P-126)

    /// The header checkbox "Enable Breakpoint in File:12".
    public var editorHeaderTitle: String {
        guard case .line(let file, let line)? = breakpointEditor?.target else { return breakpointEditorTitle }
        return BreakpointEditorLayout.headerTitle(file: file, line: line)
    }

    public var editorEnabled: Bool {
        get { editedBreakpoint?.isEnabled ?? false }
        set {
            guard case .line(let file, let line)? = breakpointEditor?.target else { return }
            session.breakpoints.setEnabled([.line(file: file, line: line)], newValue)
        }
    }

    /// The Name field: an edit that breaks `BreakpointName`'s rule is
    /// refused (the field keeps the last good name).
    public var editorName: String {
        get { editedBreakpoint?.name ?? "" }
        set {
            guard case .line(let file, let line)? = breakpointEditor?.target else { return }
            session.breakpoints.setName(newValue, file: file, line: line)
        }
    }

    /// Ignore's stepper: one more or one fewer, within its range.
    public func stepIgnoreCount(by delta: Int) {
        guard let b = editedBreakpoint else { return }
        let r = BreakpointEditorLayout.ignoreRange
        editorIgnoreCount = String(min(r.upperBound, max(r.lowerBound, b.ignoreCount + delta)))
    }
}
