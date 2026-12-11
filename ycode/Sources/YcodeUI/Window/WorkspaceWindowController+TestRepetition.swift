import AppKit
import YcodeIDECore

/// The Test navigator's row menu (`specs/ide/testing.md` §Repetitions,
/// parity inventory P-117): Run, Run Without Building, Run Repeatedly…
/// (whose sheet picks the mode and the most iterations) and its Without
/// Building variant, Profile, Copy Test Link, Exclude, Jump to Report, Reveal
/// in Project Navigator and Test Navigator Help (workflows-observed.md §6).
extension WorkspaceWindowController {
    /// The selected row's display name ("testAdds", a suite, a target).
    var selectedTestTitle: String? { navigator.selectedIndex == 5 ? navigator.selectedItem?.title : nil }

    /// The row menu (P-117): `TestRowMenu`'s items, shared with Linux.
    func testRowMenuItems() -> [NSMenuItem] {
        guard let title = selectedTestTitle else { return [] }
        let tests = selectedTests
        guard !tests.isEmpty else { return [] }
        return TestRowMenu.items(row: title, hasReport: session.lastTestReportIndex != nil,
                                 hasSource: tests.first.map { !$0.file.isEmpty } ?? false,
                                 canExclude: session.canExclude(tests)).map { item in
            guard let c = item.command else { return NSMenuItem.separator() }
            let m = NSMenuItem(title: item.title, action: item.isEnabled ? #selector(testRowCommand(_:)) : nil, keyEquivalent: "")
            m.target = self
            m.representedObject = c.rawValue
            m.isEnabled = item.isEnabled
            return m
        }
    }

    @objc func testRowCommand(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let c = TestRowCommand(rawValue: raw) else { return }
        performTestRowCommand(c)
    }

    /// Whether the selected row is a test target (Exclude skips it whole).
    var selectedRowIsTarget: Bool {
        guard navigator.selectedIndex == 5, let item = navigator.selectedItem else { return false }
        return item.symbol == "scope"
    }

    /// Product ▸ Test (⌘U) brings the Test navigator up (P-118).
    func showTestNavigatorForRun() {
        navigatorItem.isCollapsed = false
        navigator.select(5)
    }

    /// One row menu command on the selected tests.
    public func performTestRowCommand(_ c: TestRowCommand) {
        let tests = selectedTests
        guard !tests.isEmpty else { NSSound.beep(); return }
        switch c {
        case .run: Task { await session.runTests(only: tests) }
        case .runWithoutBuilding: Task { await session.runTests(only: tests, withoutBuilding: true) }
        case .runRepeatedly: runSelectedTestsRepeatedly(nil)
        case .runRepeatedlyWithoutBuilding: runSelectedTestsRepeatedly(withoutBuilding: true)
        case .copyLink:
            guard let link = session.testLink(tests) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
        case .exclude:
            if !session.excludeTests(tests, wholeTarget: selectedRowIsTarget) { NSSound.beep() }
        case .jumpToReport:
            guard let i = session.lastTestReportIndex else { NSSound.beep(); return }
            openReportPage(i, "Tests")
        case .revealInProjectNavigator:
            guard let t = tests.first else { return }
            open(path: t.file, line: t.line)
            revealInProjectNavigator(nil)
        case .profile, .help: NSSound.beep()
        }
    }

    /// Run Repeatedly…: the sheet, then the iterations.
    @objc public func runSelectedTestsRepeatedly(_ sender: Any?) { runSelectedTestsRepeatedly(withoutBuilding: false) }

    func runSelectedTestsRepeatedly(withoutBuilding: Bool) {
        let tests = selectedTests
        guard !tests.isEmpty, let window, window.isVisible else { NSSound.beep(); return }
        let (sheet, form) = repetitionSheet(title: selectedTestTitle ?? "Tests")
        window.beginSheet(sheet) { [weak self] r in
            guard r == .OK else { return }
            Task { await self?.session.runTestsRepeatedly(only: tests, repetition: form.choice.repetition, withoutBuilding: withoutBuilding) }
        }
    }

    /// The sheet (`RepeatTestsSheet`, 482 × 265): Stop After, Maximum
    /// Repetitions with a stepper, Options, then Cancel and Run. `form`
    /// reads the choices; Run ends the sheet with `.OK`.
    public func repetitionSheet(title: String) -> (NSWindow, RepeatTestsSheetView) {
        let form = RepeatTestsSheetView(title: title)
        let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: RepeatTestsSheet.size.width, height: RepeatTestsSheet.size.height),
                            styleMask: [.titled], backing: .buffered, defer: true)
        sheet.contentView = form
        sheet.initialFirstResponder = form.maximumField
        return (sheet, form)
    }
}

/// The Run ‘x’ Repeatedly form. Labels are right-aligned to a column with
/// the controls 6 pt to its right (observed).
@MainActor
public final class RepeatTestsSheetView: NSView {
    public let titleLabel: NSTextField
    public let stopAfterRadios: [NSButton]
    public let maximumField = NSTextField(string: "\(TestRepetition.defaultMaximum)")
    public let stepper = NSStepper()
    public let pauseCheck = NSButton(checkboxWithTitle: RepeatTestsSheet.pauseOnFailureTitle, target: nil, action: nil)
    public let relaunchCheck = NSButton(checkboxWithTitle: RepeatTestsSheet.relaunchTitle, target: nil, action: nil)
    public let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    public let runButton = NSButton(title: "Run", target: nil, action: nil)

    init(title: String) {
        titleLabel = NSTextField(labelWithString: RepeatTestsSheet.title(title))
        stopAfterRadios = RepeatTestsSheet.StopAfter.allCases.map { NSButton(radioButtonWithTitle: $0.rawValue, target: nil, action: nil) }
        super.init(frame: NSRect(x: 0, y: 0, width: RepeatTestsSheet.size.width, height: RepeatTestsSheet.size.height))
        let defaults = RepeatTestsSheet.Choice()
        titleLabel.font = .boldSystemFont(ofSize: 13)
        for (i, r) in stopAfterRadios.enumerated() {
            r.target = self
            r.action = #selector(radioChosen(_:))
            r.state = RepeatTestsSheet.StopAfter.allCases[i] == defaults.stopAfter ? .on : .off
            r.setAccessibilityIdentifier("repetitionStopAfter.\(i)")
        }
        maximumField.formatter = { let f = NumberFormatter(); f.minimum = 1; f.maximum = 10_000; f.allowsFloats = false; return f }()
        maximumField.setAccessibilityIdentifier("repetitionMaximum")
        maximumField.widthAnchor.constraint(equalToConstant: 73).isActive = true
        stepper.minValue = 1
        stepper.maxValue = 10_000
        stepper.increment = 1
        stepper.integerValue = defaults.maximum
        stepper.target = self
        stepper.action = #selector(stepped)
        pauseCheck.state = defaults.pausesOnFailure ? .on : .off
        relaunchCheck.state = defaults.relaunchesEachRepetition ? .on : .off
        pauseCheck.setAccessibilityIdentifier("repetitionPauseOnFailure")
        relaunchCheck.setAccessibilityIdentifier("repetitionRelaunch")
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        cancelButton.keyEquivalent = "\u{1b}"
        runButton.target = self
        runButton.action = #selector(run)
        runButton.keyEquivalent = "\r"
        for b in [cancelButton, runButton] { b.widthAnchor.constraint(equalToConstant: 100).isActive = true }
        func label(_ s: String) -> NSTextField { NSTextField(labelWithString: s) }
        let radios = NSStackView(views: stopAfterRadios)
        radios.orientation = .vertical
        radios.alignment = .leading
        radios.spacing = 6
        let count = NSStackView(views: [maximumField, stepper])
        count.spacing = 2
        let options = NSStackView(views: [pauseCheck, relaunchCheck])
        options.orientation = .vertical
        options.alignment = .leading
        options.spacing = 6
        let grid = NSGridView(views: [[label(RepeatTestsSheet.stopAfterLabel), radios],
                                      [label(RepeatTestsSheet.maximumLabel), count],
                                      [label(RepeatTestsSheet.optionsLabel), options]])
        grid.column(at: 0).xPlacement = .trailing
        grid.columnSpacing = 6
        grid.rowSpacing = 12
        for r in 0..<grid.numberOfRows { grid.row(at: r).yPlacement = .top }
        grid.row(at: 1).yPlacement = .center
        let separator = NSBox()
        separator.boxType = .separator
        for v in [titleLabel, grid, separator, cancelButton, runButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            grid.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 16),
            grid.centerXAnchor.constraint(equalTo: centerXAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: runButton.topAnchor, constant: -12),
            runButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            runButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            cancelButton.centerYAnchor.constraint(equalTo: runButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: runButton.leadingAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The choices on the form.
    public var choice: RepeatTestsSheet.Choice {
        var c = RepeatTestsSheet.Choice()
        if let i = stopAfterRadios.firstIndex(where: { $0.state == .on }) { c.stopAfter = RepeatTestsSheet.StopAfter.allCases[i] }
        c.maximum = Int(maximumField.stringValue) ?? TestRepetition.defaultMaximum
        c.pausesOnFailure = pauseCheck.state == .on
        c.relaunchesEachRepetition = relaunchCheck.state == .on
        return c
    }

    /// Picks a Stop After radio (by index).
    public func chooseStopAfter(_ i: Int) {
        for (j, r) in stopAfterRadios.enumerated() { r.state = j == i ? .on : .off }
    }

    @objc func radioChosen(_ b: NSButton) { chooseStopAfter(stopAfterRadios.firstIndex(of: b) ?? 0) }

    @objc func stepped() { maximumField.integerValue = stepper.integerValue }

    @objc func cancel() { end(.cancel) }

    @objc func run() { end(.OK) }

    func end(_ r: NSApplication.ModalResponse) {
        guard let w = window else { return }
        if let parent = w.sheetParent { parent.endSheet(w, returnCode: r) } else { w.orderOut(nil) }
    }
}
