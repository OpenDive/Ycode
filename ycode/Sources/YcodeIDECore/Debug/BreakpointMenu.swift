import Foundation

// The breakpoint context menus and the Breakpoint navigator's "+" menu for
// both IDEs (P-125, `specs/ide/workflows-observed.md` §8, which replaces
// the parity inventory's plural titles; `reference-ui-4.md` §6). The titles are one table each, so a later
// observation changes one line; the commands' effects on the breakpoints
// are `BreakpointStore` methods both IDEs call.

/// A breakpoint a context menu acts on: a navigator row or the gutter's.
public enum BreakpointRef: Hashable, Sendable {
    /// A line (or column) breakpoint: the line's breakpoints together.
    case line(file: String, line: Int)
    /// A symbolic breakpoint by its index in `BreakpointStore.symbolic`.
    case symbolic(index: Int)
    case exception(filter: String)
}

/// The context menus' commands: the row menu's in the reference's order,
/// then the gutter menu's own Reveal (`specs/ide/workflows-observed.md` §8).
public enum BreakpointMenuCommand: String, CaseIterable, Sendable {
    case edit, disable, disableOthers, toggleLocation, delete, deleteDisabled, share, moveTo, help, reveal
}

/// One item of the context menu, ready to draw.
public struct BreakpointMenuEntry: Equatable, Sendable {
    public var command: BreakpointMenuCommand
    public var title: String
    public var isEnabled: Bool
    /// A separator goes before this item.
    public var separatorBefore: Bool
    /// Move Breakpoint To ›: the places.
    public var submenu: [BreakpointMoveTarget]
}

/// A place Move Breakpoint To › offers, with its glyph.
public struct BreakpointMoveTarget: Equatable, Sendable {
    public enum Glyph: String, Sendable {
        /// The user's breakpoints for every project.
        case user
        /// The project's.
        case project
    }
    public var title: String
    public var glyph: Glyph
    public var isChecked: Bool
    public var isEnabled: Bool
}

public enum BreakpointMenu {
    /// An item's titles: for one breakpoint, for several, and the
    /// opposite command's (the selection is all disabled / all shared).
    public struct Titles: Equatable, Sendable {
        public var one: String
        public var many: String
        public var oneOpposite: String?
        public var manyOpposite: String?
        init(_ one: String, _ many: String? = nil, opposite: String? = nil, manyOpposite: String? = nil) {
            self.one = one
            self.many = many ?? one
            self.oneOpposite = opposite
            self.manyOpposite = manyOpposite ?? opposite
        }
        public func title(count: Int, opposite: Bool) -> String {
            let plain = count > 1 ? many : one
            return opposite ? ((count > 1 ? manyOpposite : oneOpposite) ?? plain) : plain
        }
    }

    /// Every item's titles (§8: singular with one breakpoint; the plural
    /// forms are the parity inventory's for a selection of several).
    public static let titles: [BreakpointMenuCommand: Titles] = [
        .edit: Titles("Edit Breakpoint…"),
        .disable: Titles("Disable Breakpoint", "Disable Breakpoints", opposite: "Enable Breakpoint", manyOpposite: "Enable Breakpoints"),
        .disableOthers: Titles("Disable Other Breakpoints"),
        .toggleLocation: Titles("Disable Breakpoint Location", opposite: "Enable Breakpoint Location"),
        .delete: Titles("Delete Breakpoint", "Delete Breakpoints"),
        .deleteDisabled: Titles("Delete Disabled Breakpoints"),
        .share: Titles("Share Breakpoint", "Share Breakpoints", opposite: "Unshare Breakpoint", manyOpposite: "Unshare Breakpoints"),
        .moveTo: Titles("Move Breakpoint To", "Move Breakpoints To"),
        .help: Titles("Breakpoints Navigator Help"),
        .reveal: Titles("Reveal in Breakpoints Navigator"),
    ]

    /// The Breakpoint navigator row's menu (§8): Edit, Disable, Disable
    /// Others, Disable Location ┃ Delete, Delete Disabled ┃ Share, Move To ›
    /// ┃ Help.
    public static let rowCommands: [BreakpointMenuCommand] = [
        .edit, .disable, .disableOthers, .toggleLocation, .delete, .deleteDisabled, .share, .moveTo, .help,
    ]
    public static let separatorsBefore: Set<BreakpointMenuCommand> = [.delete, .share, .help]

    /// The gutter marker's own, shorter menu (§8): Edit, Disable, Disable
    /// Others, Delete ┃ Reveal in Breakpoints Navigator. (The system adds
    /// AutoFill; Ycode does not.)
    public static let gutterCommands: [BreakpointMenuCommand] = [.edit, .disable, .disableOthers, .delete, .reveal]
    public static let gutterSeparatorsBefore: Set<BreakpointMenuCommand> = [.reveal]

    /// Move Breakpoint To ›: "User" (a user glyph), then the project
    /// (§8). Ycode keeps no user-global breakpoints, so "User" is
    /// disabled; the project is where the breakpoint is.
    public static let userTarget = "User"

    /// The Breakpoint navigator row's menu for `refs` (the clicked row, or
    /// the selection it is in). `container` is the project's name (Move
    /// Breakpoint To ›).
    public static func entries(for refs: [BreakpointRef], store: BreakpointStore, container: String) -> [BreakpointMenuEntry] {
        make(rowCommands, separators: separatorsBefore, refs: refs, store: store, container: container)
    }

    /// The gutter marker's menu for its line's breakpoint.
    public static func gutterEntries(for refs: [BreakpointRef], store: BreakpointStore) -> [BreakpointMenuEntry] {
        make(gutterCommands, separators: gutterSeparatorsBefore, refs: refs, store: store, container: "")
    }

    static func make(_ commands: [BreakpointMenuCommand], separators: Set<BreakpointMenuCommand>, refs: [BreakpointRef],
                     store: BreakpointStore, container: String) -> [BreakpointMenuEntry] {
        let states = refs.compactMap { store.isEnabled($0) }
        let anyEnabled = states.contains(true)
        let lines = refs.compactMap { r -> BreakpointStore.Breakpoint? in
            if case .line(let f, let l) = r { return store.breakpoint(file: f, line: l) }
            return nil
        }
        let allShared = !lines.isEmpty && lines.allSatisfy(\.isShared)
        let others = store.allRefs.filter { !refs.contains($0) && store.isEnabled($0) == true }
        return commands.map { c in
            let t = titles[c]!
            var opposite = false
            var enabled = !refs.isEmpty
            var submenu: [BreakpointMoveTarget] = []
            switch c {
            case .edit: enabled = refs.count == 1
            case .disable: opposite = !(anyEnabled || states.isEmpty)
            case .disableOthers: enabled = !others.isEmpty
            // Ycode lists no location rows under a breakpoint (one
            // location each), so the location item has nothing to act on.
            case .toggleLocation: enabled = false
            case .delete: break
            case .deleteDisabled: enabled = store.allRefs.contains { store.isEnabled($0) == false }
            case .share:
                // Only line breakpoints have a stored encoding (§10.1).
                opposite = allShared
                enabled = !lines.isEmpty
            case .moveTo:
                submenu = [BreakpointMoveTarget(title: userTarget, glyph: .user, isChecked: false, isEnabled: false),
                           BreakpointMoveTarget(title: container, glyph: .project, isChecked: false, isEnabled: true)]
            case .help: enabled = true
            case .reveal: enabled = refs.count == 1
            }
            return BreakpointMenuEntry(command: c, title: t.title(count: refs.count, opposite: opposite), isEnabled: enabled,
                                       separatorBefore: separators.contains(c), submenu: submenu)
        }
    }

    /// Runs a command that only changes the breakpoints (Edit, Move To,
    /// Help and Reveal are the views'). Returns whether it was one of those.
    @discardableResult
    public static func perform(_ c: BreakpointMenuCommand, refs: [BreakpointRef], store: inout BreakpointStore) -> Bool {
        switch c {
        case .disable:
            let anyEnabled = refs.contains { store.isEnabled($0) == true }
            store.setEnabled(refs, !anyEnabled)
        case .disableOthers: store.setEnabled(store.allRefs.filter { !refs.contains($0) }, false)
        case .delete: store.delete(refs)
        case .deleteDisabled: store.delete(store.allRefs.filter { store.isEnabled($0) == false })
        case .share:
            let lines = refs.compactMap { r -> BreakpointStore.Breakpoint? in
                if case .line(let f, let l) = r { return store.breakpoint(file: f, line: l) }
                return nil
            }
            store.setShared(refs, !(lines.allSatisfy(\.isShared) && !lines.isEmpty))
        case .edit, .toggleLocation, .moveTo, .help, .reveal: return false
        }
        return true
    }
}

/// The Breakpoint navigator's "+" menu (L-168; `workflows-observed.md`
/// §8): the same six kinds on both IDEs, every one enabled, with no
/// separators and no key equivalents, opening upward.
public enum BreakpointAddKind: String, CaseIterable, Sendable {
    case swiftError = "Swift Error Breakpoint"
    case exception = "Exception Breakpoint…"
    case symbolic = "Symbolic Breakpoint…"
    case runtimeIssue = "Runtime Issue Breakpoint…"
    case constraintError = "Constraint Error Breakpoint"
    case testFailure = "Test Failure Breakpoint"

    public var title: String { rawValue }

    /// Every kind is enabled (§8), on both IDEs.
    public var isAvailable: Bool { true }

    /// The menu opens upward from the "+" at the window's bottom (§8).
    public static let menuOpensUpward = true

    /// The last three kinds are symbolic breakpoints on the public hooks
    /// those reports call: the sanitizers' report hooks, UIKit's
    /// unsatisfiable-constraints symbol named in its console message, and
    /// XCTest's XCTFail. Nil for the first three (their own breakpoints).
    public var hookSymbols: [String]? {
        switch self {
        case .swiftError, .exception, .symbolic: nil
        case .runtimeIssue: ["__asan_on_error", "__tsan_on_report", "__ubsan_on_report", "__main_thread_checker_on_report"]
        case .constraintError: ["UIViewAlertForUnsatisfiableConstraints"]
        case .testFailure: ["XCTFail"]
        }
    }
}

/// The breakpoint editor's Name field: lldb's rule for breakpoint names
/// (LLVM open source, `BreakpointID::StringIsBreakpointName`): it starts
/// with a letter or "_" and holds no ".", "-" or space. Empty is no name.
public enum BreakpointName {
    /// Why `name` cannot be a breakpoint's name; nil when it can.
    public static func problem(_ name: String) -> String? {
        guard let first = name.first else { return nil }
        if !(first.isLetter || first == "_") { return "Breakpoint names must start with a letter or underscore" }
        if name.contains(where: { $0 == "." || $0 == "-" || $0 == " " }) { return "Breakpoint names cannot contain '.' or '-' or spaces" }
        return nil
    }

    public static func isValid(_ name: String) -> Bool { problem(name) == nil }
}

extension BreakpointStore {
    /// Every breakpoint as a menu reference, in the navigator's order of
    /// kinds (exceptions, symbolic, lines).
    public var allRefs: [BreakpointRef] {
        var seen = Set<BreakpointRef>()
        let lines = all.map { BreakpointRef.line(file: $0.file, line: $0.line) }.filter { seen.insert($0).inserted }
        return exceptionFilters.map { .exception(filter: $0) } + symbolic.indices.map { .symbolic(index: $0) } + lines
    }

    /// The filters `setExceptionBreakpoints` sends: the enabled ones.
    public var effectiveExceptionFilters: [String] { exceptionFilters.filter { !disabledExceptionFilters.contains($0) } }

    /// Whether a reference's breakpoint is enabled (nil: no such breakpoint).
    public func isEnabled(_ r: BreakpointRef) -> Bool? {
        switch r {
        case .line(let f, let l): lineIsEnabled(file: f, line: l)
        case .symbolic(let i): symbolic.indices.contains(i) ? symbolic[i].isEnabled : nil
        case .exception(let f): exceptionFilters.contains(f) ? !disabledExceptionFilters.contains(f) : nil
        }
    }

    /// Disable / Enable Breakpoints (and Disable Other Breakpoints).
    public mutating func setEnabled(_ refs: [BreakpointRef], _ on: Bool) {
        var list = all
        for r in refs {
            switch r {
            case .line(let f, let l):
                for j in list.indices where list[j].file == f && list[j].line == l { list[j].isEnabled = on }
            case .symbolic(let i): if symbolic.indices.contains(i) { symbolic[i].isEnabled = on }
            case .exception(let f):
                if on { disabledExceptionFilters.remove(f) } else if exceptionFilters.contains(f) { disabledExceptionFilters.insert(f) }
            }
        }
        if list != all { replaceAll(list) }
    }

    /// Delete Breakpoints (and Delete Disabled Breakpoints). Symbolic
    /// indices refer to the list before the deletion.
    public mutating func delete(_ refs: [BreakpointRef]) {
        var symbolicGone = IndexSet()
        for r in refs {
            switch r {
            case .line(let f, let l): remove(file: f, line: l)
            case .symbolic(let i): if symbolic.indices.contains(i) { symbolicGone.insert(i) }
            case .exception(let f):
                exceptionFilters.removeAll { $0 == f }
                disabledExceptionFilters.remove(f)
            }
        }
        for i in symbolicGone.reversed() { symbolic.remove(at: i) }
    }

    /// Share / Unshare Breakpoints: line breakpoints move between the
    /// per-user and the shared file.
    public mutating func setShared(_ refs: [BreakpointRef], _ on: Bool) {
        var list = all
        for case .line(let f, let l) in refs {
            for j in list.indices where list[j].file == f && list[j].line == l { list[j].isShared = on }
        }
        if list != all { replaceAll(list) }
    }

    /// The name of the line's breakpoint (the editor's Name field): set
    /// only when it follows `BreakpointName`'s rule. Returns whether it was set.
    @discardableResult
    public mutating func setName(_ name: String, file: String, line: Int) -> Bool {
        guard BreakpointName.isValid(name), breakpoint(file: file, line: line) != nil else { return false }
        edit(file: file, line: line) { $0.name = name }
        return true
    }
}

/// A line breakpoint's Breakpoint navigator row on both IDEs (L-239):
/// "<function>  <line>" in the function around it (`SourceSymbolLocator`),
/// else "line <n>"; a column breakpoint's place is "<line>:<column>"; a
/// condition follows in brackets.
public enum BreakpointRowText {
    public static func title(_ b: BreakpointStore.Breakpoint, symbol: (name: String, method: Bool)?) -> String {
        let place = b.column.map { "\(b.line):\($0)" } ?? "\(b.line)"
        let base = symbol.map { "\($0.name)  \(place)" } ?? "line \(place)"
        return b.condition.isEmpty ? base : "\(base) [\(b.condition)]"
    }

    /// The row's kind letter: "M" in a type, "F" for a function, none
    /// outside any.
    public static func letter(symbol: (name: String, method: Bool)?) -> String? {
        symbol.map { $0.method ? "M" : "F" }
    }
}
