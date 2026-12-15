import AppKit
import YcodeIDECore

/// The breakpoint edit popover (P-126; `specs/ide/debug.md` §Breakpoint
/// editing): the header checkbox "Enable Breakpoint in File:12", Name (lldb's
/// naming rule, `BreakpointName`), Condition, Ignore with a stepper, Action
/// ("Add Action"; each action a kind pop-up with "+" and "−" and its text)
/// and Options. Tab goes Condition → Ignore → Action → Name
/// (`BreakpointEditorLayout.tabOrder`); Escape closes it. 476 × 220, the
/// fields #525252 in dark (`workflows-observed.md` §8). The Linux IDE
/// draws the same rows (`ycode-ide/DebugEditors.swift`).
@MainActor
public final class BreakpointEditorController: NSViewController, NSTextFieldDelegate {
    public private(set) var breakpoint: BreakpointStore.Breakpoint
    public var onChange: ((BreakpointStore.Breakpoint) -> Void)?
    /// Escape (§8): the window closes the popover.
    public var onEscape: (() -> Void)?

    public let headerCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    public let nameField = NSTextField()
    public let conditionField = NSTextField()
    public let ignoreField = NSTextField()
    public let ignoreStepper = NSStepper()
    /// The Name field's small-print hint (§8).
    public let nameHint = NSTextField(labelWithString: BreakpointEditorLayout.nameHint)
    public let addActionButton = KeyLoopButton(title: BreakpointEditorLayout.addActionTitle, target: nil, action: nil)
    public let continueCheckbox = NSButton(checkboxWithTitle: BreakpointEditorLayout.autoContinueTitle, target: nil, action: nil)
    /// The actions' rows (rebuilt when the list changes).
    let actionsStack = NSStackView()
    /// Each action's kind pop-up and text field, in order.
    public private(set) var actionPopUps: [NSPopUpButton] = []
    public private(set) var actionFields: [NSTextField] = []
    /// The Condition field's completion (B7-F14, `BreakpointConditionCompletion`):
    /// the paused frame's variables (set by the window) and the file's names.
    /// B7-F15: set again when the program stops while the editor is open;
    /// the names are then rebuilt for that frame.
    public var frameVariables: [String] = [] { didSet { if frameVariables != oldValue { builtCompletion = nil } } }
    public var completion: BreakpointConditionCompletion {
        get {
            if let c = builtCompletion { return c }
            let c = BreakpointConditionCompletion(variables: frameVariables, fileText: try? String(contentsOfFile: breakpoint.file, encoding: .utf8))
            builtCompletion = c
            return c
        }
        set { builtCompletion = newValue }
    }
    private var builtCompletion: BreakpointConditionCompletion?
    /// The list under the Condition field while it shows.
    public let completionList = ConditionCompletionListView()

    public init(breakpoint: BreakpointStore.Breakpoint) {
        self.breakpoint = breakpoint
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func loadView() {
        typealias L = BreakpointEditorLayout
        let root = PanelBackgroundView(frame: NSRect(x: 0, y: 0, width: L.popoverWidth, height: L.popoverHeight))
        headerCheckbox.title = BreakpointEditorLayout.headerTitle(file: breakpoint.file, line: breakpoint.line)
        headerCheckbox.font = .boldSystemFont(ofSize: 12)
        headerCheckbox.state = breakpoint.isEnabled ? .on : .off
        nameField.stringValue = breakpoint.name
        nameField.delegate = self
        conditionField.stringValue = breakpoint.condition
        conditionField.delegate = self
        ignoreField.stringValue = String(breakpoint.ignoreCount)
        ignoreField.alignment = .right
        ignoreField.widthAnchor.constraint(equalToConstant: L.ignoreFieldSize.width).isActive = true
        ignoreField.heightAnchor.constraint(equalToConstant: L.ignoreFieldSize.height).isActive = true
        nameHint.font = .systemFont(ofSize: NSFont.smallSystemFontSize - 1)
        nameHint.textColor = .secondaryLabelColor
        for f in [nameField, conditionField, ignoreField] { Self.styleField(f) }
        ignoreStepper.minValue = Double(BreakpointEditorLayout.ignoreRange.lowerBound)
        ignoreStepper.maxValue = Double(BreakpointEditorLayout.ignoreRange.upperBound)
        ignoreStepper.increment = 1
        ignoreStepper.valueWraps = false
        ignoreStepper.integerValue = breakpoint.ignoreCount
        ignoreStepper.refusesFirstResponder = true
        continueCheckbox.state = breakpoint.autoContinue ? .on : .off
        for c in [headerCheckbox, conditionField, ignoreField, continueCheckbox] as [NSControl] {
            c.target = self
            c.action = #selector(changed)
        }
        ignoreStepper.target = self
        ignoreStepper.action = #selector(stepperChanged)
        addActionButton.target = self
        addActionButton.action = #selector(addActionClicked)
        addActionButton.bezelStyle = .rounded
        addActionButton.bezelColor = Self.addActionFillColor
        addActionButton.widthAnchor.constraint(equalToConstant: L.addActionSize.width).isActive = true
        addActionButton.heightAnchor.constraint(equalToConstant: L.addActionSize.height).isActive = true
        actionsStack.orientation = .vertical
        actionsStack.alignment = .leading
        actionsStack.spacing = 6
        let labels = BreakpointEditorLayout.rowLabels
        let ignoreRow = NSStackView(views: [ignoreField, ignoreStepper, NSTextField(labelWithString: BreakpointEditorLayout.ignoreSuffix)])
        ignoreRow.spacing = 4
        let nameCell = NSStackView(views: [nameField, nameHint])
        nameCell.orientation = .vertical
        nameCell.alignment = .leading
        nameCell.spacing = 2
        let grid = NSGridView(views: [
            [label(labels[0]), nameCell],
            [label(labels[1]), conditionField],
            [label(labels[2]), ignoreRow],
            [label(labels[3]), actionsStack],
            [label(labels[4]), continueCheckbox],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.row(at: 3).yPlacement = .top
        grid.row(at: 0).yPlacement = .top
        grid.rowSpacing = 6
        grid.columnSpacing = CGFloat(L.labelToControl)
        let stack = NSStackView(views: [headerCheckbox, grid])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor), stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            nameField.widthAnchor.constraint(equalToConstant: L.nameFieldSize.width),
            nameField.heightAnchor.constraint(equalToConstant: L.nameFieldSize.height),
            conditionField.widthAnchor.constraint(equalTo: nameField.widthAnchor),
            root.widthAnchor.constraint(equalToConstant: L.popoverWidth),
            root.heightAnchor.constraint(greaterThanOrEqualToConstant: L.popoverHeight),
        ])
        preferredContentSize = NSSize(width: L.popoverWidth, height: L.popoverHeight)
        completionList.isHidden = true
        completionList.onChoose = { [weak self] i in self?.acceptCompletion(i) }
        root.addSubview(completionList)   // over the rows below the field
        view = root
        rebuildActions()
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        // The popover's window would rebuild the key loop through the
        // labels; Tab follows `BreakpointEditorLayout.tabOrder` (§8).
        view.window?.autorecalculatesKeyViewLoop = false
        updateKeyLoop()
        view.window?.makeFirstResponder(field(BreakpointEditorLayout.initialFocus))
    }

    /// Escape closes the popover (§8).
    public override func cancelOperation(_ sender: Any?) {
        if BreakpointEditorLayout.closesOnEscape, let onEscape { onEscape() } else { super.cancelOperation(sender) }
    }

    /// The fields' fill: #525252 in dark (§8), `fieldFillLight` in light.
    static let fieldFillColor = NSColor(name: "YcodeBreakpointFieldFill") { a in
        let c = BreakpointEditorLayout.fieldFill(dark: a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        return NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
    }

    /// "Add Action"'s fill: #58595A in dark (§8), the system's in light.
    static let addActionFillColor = NSColor(name: "YcodeBreakpointAddAction") { a in
        guard a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua else { return .controlColor }
        let c = BreakpointEditorLayout.addActionFill
        return NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
    }

    static func styleField(_ f: NSTextField) {
        f.isBezeled = false
        f.isBordered = false
        f.drawsBackground = true
        f.backgroundColor = fieldFillColor
        f.focusRingType = .exterior
        f.wantsLayer = true
        f.layer?.cornerRadius = 4
        f.layer?.masksToBounds = true
    }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.alignment = .right
        return l
    }

    /// The view standing for a stop in Tab's loop.
    public func field(_ f: BreakpointEditorLayout.Field) -> NSView {
        switch f {
        case .name: return nameField
        case .condition: return conditionField
        case .ignore: return ignoreField
        case .action:
            if let kind = actionPopUps.first { return kind }
            return addActionButton
        }
    }

    /// Tab's loop from `BreakpointEditorLayout.tabOrder`.
    func updateKeyLoop() {
        for f in BreakpointEditorLayout.tabOrder {
            field(f).nextKeyView = field(BreakpointEditorLayout.next(after: f))
        }
    }

    /// The actions' rows: "Add Action" with none, else each action's kind
    /// pop-up, "+", "−" and its text.
    func rebuildActions() {
        for v in actionsStack.arrangedSubviews { actionsStack.removeArrangedSubview(v); v.removeFromSuperview() }
        actionPopUps = []
        actionFields = []
        if breakpoint.actions.isEmpty { actionsStack.addArrangedSubview(addActionButton) }
        for (i, a) in breakpoint.actions.enumerated() {
            let kind = KeyLoopPopUpButton(frame: .zero, pullsDown: false)
            kind.addItems(withTitles: BreakpointEditorLayout.actionKinds)
            let (index, text): (Int, String) = switch a {
            case .log(let t): (0, t)
            case .debuggerCommand(let t): (1, t)
            case .sound(let t): (2, t)
            }
            kind.selectItem(at: index)
            kind.tag = i
            kind.target = self
            kind.action = #selector(kindChosen(_:))
            let plus = NSButton(image: NSImage(systemSymbolName: "plus.circle", accessibilityDescription: "Add an action after this one")!,
                                target: self, action: #selector(plusClicked(_:)))
            let minus = NSButton(image: NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Remove this action")!,
                                 target: self, action: #selector(minusClicked(_:)))
            for b in [plus, minus] { b.isBordered = false; b.tag = i }
            let head = NSStackView(views: [kind, NSView(), plus, minus])
            head.spacing = 4
            let field = NSTextField()
            field.stringValue = text
            field.placeholderString = index == 1 ? "Debugger command" : (index == 2 ? "Sound" : "Message")
            field.tag = i
            field.target = self
            field.action = #selector(actionTextChanged(_:))
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 300).isActive = true
            let row = NSStackView(views: [head, field])
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = 4
            actionsStack.addArrangedSubview(row)
            actionPopUps.append(kind)
            actionFields.append(field)
        }
        updateKeyLoop()
    }

    // MARK: Changes

    /// Reads the fixed controls into the breakpoint and reports it.
    @objc public func changed() {
        breakpoint.isEnabled = headerCheckbox.state == .on
        breakpoint.condition = conditionField.stringValue.trimmingCharacters(in: .whitespaces)
        breakpoint.ignoreCount = min(BreakpointEditorLayout.ignoreRange.upperBound, max(0, Int(ignoreField.stringValue) ?? 0))
        ignoreStepper.integerValue = breakpoint.ignoreCount
        breakpoint.autoContinue = continueCheckbox.state == .on
        report()
    }

    @objc func stepperChanged() {
        ignoreField.stringValue = String(ignoreStepper.integerValue)
        changed()
    }

    /// The Name field: an edit breaking `BreakpointName`'s rule is undone.
    public func setName(_ name: String) {
        if BreakpointName.isValid(name) {
            breakpoint.name = name
            report()
        }
        nameField.stringValue = breakpoint.name
    }

    public func controlTextDidChange(_ n: Notification) {
        guard let f = n.object as? NSTextField else { return }
        if f === nameField { setName(f.stringValue) } else if actionFields.contains(where: { $0 === f }) { actionTextChanged(f) }
        if f === conditionField { conditionTyped() }
    }

    // MARK: Condition completion (B7-F14)

    /// The caret in the Condition field (its end when it is not editing).
    var conditionCaret: Int {
        (conditionField.currentEditor() as? NSTextView)?.selectedRange().location ?? (conditionField.stringValue as NSString).length
    }

    /// The Condition field's text changed: the list follows the word typed.
    public func conditionTyped() {
        completion.update(text: conditionField.stringValue, caret: conditionCaret)
        showCompletion()
    }

    func showCompletion() {
        guard completion.isShown, isViewLoaded else { completionList.isHidden = true; return }
        view.layoutSubtreeIfNeeded()
        let f = conditionField.convert(conditionField.bounds, to: view)
        let h = CGFloat(BreakpointConditionCompletion.listHeight(count: completion.visible.count))
        // Under the field (the root is not flipped: below is smaller y).
        let y = view.isFlipped ? f.maxY + 2 : f.minY - 2 - h
        completionList.frame = NSRect(x: f.minX, y: y, width: f.width, height: h)
        completionList.names = completion.visible
        completionList.selected = completion.selected
        completionList.isHidden = false
    }

    /// Accepts a name (the selected one): it replaces the word typed.
    public func acceptCompletion(_ index: Int? = nil) {
        guard let r = completion.accept(index, text: conditionField.stringValue, caret: conditionCaret) else { return }
        conditionField.stringValue = r.text
        (conditionField.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: r.caret, length: 0))
        completionList.isHidden = true
        changed()
    }

    /// The arrows, Return, Tab and Escape while the list shows.
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === conditionField, completion.isShown, !completionList.isHidden else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)): completion.move(1); showCompletion(); return true
        case #selector(NSResponder.moveUp(_:)): completion.move(-1); showCompletion(); return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): acceptCompletion(); return true
        case #selector(NSResponder.cancelOperation(_:)): completion.close(); completionList.isHidden = true; return true
        default: return false
        }
    }

    @objc func addActionClicked() { addAction() }

    /// Add Action (or "+" after action `index`): a new Log Message.
    public func addAction(after index: Int? = nil) {
        let at = index.map { min($0 + 1, breakpoint.actions.count) } ?? breakpoint.actions.count
        breakpoint.actions.insert(.log(""), at: at)
        rebuildActions()
        report()
        view.window?.makeFirstResponder(actionFields.indices.contains(at) ? actionFields[at] : nil)
    }

    @objc func plusClicked(_ b: NSButton) { addAction(after: b.tag) }

    @objc func minusClicked(_ b: NSButton) {
        guard breakpoint.actions.indices.contains(b.tag) else { return }
        breakpoint.actions.remove(at: b.tag)
        rebuildActions()
        report()
    }

    @objc func kindChosen(_ p: NSPopUpButton) { setActionKind(p.indexOfSelectedItem, at: p.tag) }

    /// An action's kind (0 Log Message, 1 Debugger Command, 2 Sound); the
    /// text is kept between a message and a command.
    public func setActionKind(_ kind: Int, at i: Int) {
        guard breakpoint.actions.indices.contains(i) else { return }
        let text: String
        switch breakpoint.actions[i] {
        case .log(let t), .debuggerCommand(let t): text = t
        case .sound: text = ""
        }
        breakpoint.actions[i] = kind == 1 ? .debuggerCommand(text) : (kind == 2 ? .sound(BreakpointSound.names.first ?? "") : .log(text))
        rebuildActions()
        report()
    }

    @objc func actionTextChanged(_ f: NSTextField) { setActionText(f.stringValue, at: f.tag) }

    public func setActionText(_ text: String, at i: Int) {
        guard breakpoint.actions.indices.contains(i) else { return }
        switch breakpoint.actions[i] {
        case .log: breakpoint.actions[i] = .log(text)
        case .debuggerCommand: breakpoint.actions[i] = .debuggerCommand(text)
        case .sound: breakpoint.actions[i] = .sound(text)
        }
        report()
    }

    private func report() { onChange?(breakpoint) }
}

/// A button that is a stop in Tab's loop without Full Keyboard Access
/// (the popover's "Add Action", P-126).
public final class KeyLoopButton: NSButton {
    public override var canBecomeKeyView: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
}

/// The first action's kind pop-up, a stop in Tab's loop (P-126).
public final class KeyLoopPopUpButton: NSPopUpButton {
    public override var canBecomeKeyView: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
}

/// The Condition field's completion list (B7-F14): the names as rows, the
/// selected one highlighted, a click accepts one.
@MainActor
public final class ConditionCompletionListView: NSView {
    public var names: [String] = [] { didSet { needsDisplay = true; setAccessibilityValue(names.joined(separator: ", ")) } }
    public var selected = 0 { didSet { needsDisplay = true } }
    var onChoose: ((Int) -> Void)?
    public override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = 1
        setAccessibilityRole(.list)
        setAccessibilityLabel("Completions")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()
        layer?.borderColor = NSColor.separatorColor.cgColor
        let h = CGFloat(BreakpointConditionCompletion.rowHeight)
        let font = NSFont.monospacedSystemFont(ofSize: CGFloat(BreakpointConditionCompletion.fontSize), weight: .regular)
        for (i, n) in names.prefix(BreakpointConditionCompletion.maxRows).enumerated() {
            let r = NSRect(x: 2, y: 2 + CGFloat(i) * h, width: bounds.width - 4, height: h)
            if i == selected {
                NSColor.selectedContentBackgroundColor.setFill()
                NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            }
            let color: NSColor = i == selected ? .alternateSelectedControlTextColor : .labelColor
            (n as NSString).draw(at: NSPoint(x: r.minX + 6, y: r.minY + (h - font.boundingRectForFont.height) / 2 + 1),
                                 withAttributes: [.font: font, .foregroundColor: color])
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = Int((p.y - 2) / CGFloat(BreakpointConditionCompletion.rowHeight))
        if names.indices.contains(i) { onChoose?(i) }
    }
}
