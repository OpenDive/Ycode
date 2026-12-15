import AppKit
import YcodeDebug
import YcodeIDECore

/// Debugger chrome (specs/ide/reference-ui-4.md §1.2, §5, §6): the Debug
/// navigator on a stop, the debug bar's path and branch, the stop
/// annotation, the breakpoint navigator's marker and extra "+" kinds.
extension WorkspaceWindowController {
    func wireDebuggerUI() {
        wireSimulatorDebugBar()
        navigator.threadStacksSource = { [weak self] in self?.session.threadStacks ?? [:] }   // B7-F14: every thread's frames
        navigator.testRowMenu = { [weak self] in self?.testRowMenuItems() ?? [] }
        navigator.onToggleBreakpointEnabled = { [weak self] file, line in
            self?.session.breakpoints.edit(file: file, line: line) { $0.isEnabled.toggle() }
        }
        navigator.breakpointRowMenu = { [weak self] refs in self?.breakpointMenuItems(for: refs) ?? [] }   // P-125
        // P-127: the console's history area reads the rows' entries.
        debugArea.consoleRowsProvider = { [weak self] in
            guard let self else { return [] }
            return ConsoleRows.rows(self.session.consoleEntries.filter { self.debugArea.consoleFilter.includes($0.kind) })
        }
        // The branch menu lists the branches of the last source-control
        // snapshot (no git call while the menu opens).
        debugArea.branchesProvider = { [weak self] in
            guard let self, self.sourceControl.snapshot.repository != nil else { return [] }
            return self.sourceControl.snapshot.branches.map { ($0.name, $0.isCurrent) }
        }
        // P-129: the path's thread and frame pop-ups.
        debugArea.onSelectPathThread = { [weak self] id in Task { await self?.session.selectThread(id) } }
        debugArea.onSelectPathFrame = { [weak self] id in Task { await self?.session.selectFrame(id) } }
        debugArea.onSelectPathThreadFrame = { [weak self] t, f in Task { await self?.session.selectThreadFrame(thread: t, frame: f) } }
        debugArea.onSwitchBranch = { [weak self] name in
            guard let self else { return }
            self.sourceControl.enqueue { [weak self] in _ = await self?.switchBranch(name) }
        }
    }

    /// The debug bar's branch menu: switches with `git switch` (in the
    /// background); an alert when git refuses (conflicts, local changes in
    /// the way). Returns whether the switch happened.
    @discardableResult
    public func switchBranch(_ name: String) async -> Bool {
        guard let repo = repository else { NSSound.beep(); return false }
        for e in editorArea.allEditors { try? e.save() }
        let failure = await Task.detached { () -> String? in
            do { try repo.switchBranch(name); return nil } catch { return "\(error)" }
        }.value
        if let failure {
            let alert = NSAlert()
            alert.messageText = "Couldn’t switch to “\(name)”"
            alert.informativeText = failure
            if let window, window.isVisible { alert.beginSheetModal(for: window, completionHandler: nil) }
            return false
        }
        refreshFileStatus(nil)   // the debug bar's branch too
        // Open files show the switched-to branch's contents.
        for e in editorArea.allEditors {
            guard let url = e.fileURL, e.auxiliary == nil, FileManager.default.fileExists(atPath: url.path) else { continue }
            let line = e.currentLine
            if (try? e.open(url)) != nil { e.reveal(line: line) }
        }
        return true
    }

    /// The folder whose git branch the debug bar shows.
    var sourceControlRoot: String {
        let url = session.model.url
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let dir = isDir.boolValue && !["xcodeproj", "xcworkspace"].contains(url.pathExtension) ? url : url.deletingLastPathComponent()
        return dir.path
    }

    /// The debug bar's branch is read with the rest of the source-control
    /// snapshot, in the background.
    func refreshBranch() { sourceControl.scheduleRefresh() }

    /// After any debugger change: the Debug navigator once per stop, the
    /// process row, the debug bar's path, the variables' badges and spinner.
    func refreshDebugChrome() {
        var newStop = false
        if session.stoppedThread != nil, session.stopCount > session.autoSelectedStop {
            session.autoSelectedStop = session.stopCount
            if navigator.selectedIndex != 6 { navigator.select(6) }
            newStop = true
        }
        navigator.setDebugProcess(session.debugProcessInfo)
        // P-128: the top frame's row is selected at a stop.
        if DebugNavigatorLayout.selectsTopFrameOnStop, newStop || (session.stoppedThread != nil && navigator.selectedFrameID == nil) {
            navigator.selectTopFrame()
        }
        debugArea.setPath(session.debugBarPath)
        debugArea.setPathMenus(session.debugBarPathMenus)
        debugArea.setVariableBadges(session.variableBadges)
        debugArea.setLoadingVariables(session.isLoadingVariables)
        applyStopAnnotation(path: editor.fileURL?.standardizedFileURL.path)
        if case .finished = session.activity { refreshBranch() }
    }

    func applyStopAnnotation(path: String?) {
        let a = session.stopAnnotation
        let topSelected = session.selectedFrameID == nil || session.selectedFrameID == session.frames.first?.id
        editor.setStopAnnotation(a != nil && a.map { URL(fileURLWithPath: $0.file).standardizedFileURL.path } == path.map { URL(fileURLWithPath: $0).standardizedFileURL.path } && topSelected && session.stoppedThread != nil ? a?.text : nil)
    }

    /// Breakpoint navigator ▸ + ▸ Runtime Issue / Constraint Error / Test
    /// Failure: symbolic breakpoints on the public hooks those reports
    /// call (`BreakpointAddKind.hookSymbols`, one table for both IDEs).
    func addSpecialBreakpoint(_ kind: NavigatorAreaController.NewBreakpointKind) {
        let k: BreakpointAddKind? = switch kind {
        case .runtimeIssue: .runtimeIssue
        case .constraintError: .constraintError
        case .testFailure: .testFailure
        default: nil
        }
        for n in k?.hookSymbols ?? [] { addSymbolicBreakpoint(name: n) }
    }
}
