import AppKit
import YcodeIDECore
import YcodeSimFeatures

/// The rows of the Accessibility Inspector's three sections (macOS), built
/// from `AXInspectorModel` (`specs/ide/accessibility-inspector.md` §3–§5);
/// the Linux `AXInspectorPanes` builds the same rows.
@MainActor
enum AXInspectorPaneViews {
    typealias L = AXInspectorLayout
    typealias K = AXInspectorConstants

    // MARK: Pieces

    /// A button running a closure.
    final class Action: NSButton {
        var run: () -> Void = {}
        convenience init(title: String, symbol: String? = nil, help: String? = nil, bezel: NSButton.BezelStyle = .rounded, run: @escaping () -> Void) {
            self.init(frame: .zero)
            self.title = title
            self.run = run
            bezelStyle = bezel
            if let symbol {
                image = NSImage(systemSymbolName: symbol, accessibilityDescription: help ?? title)
                imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            }
            toolTip = help
            if let help, title.isEmpty { setAccessibilityLabel(help) }
            target = self
            action = #selector(fire(_:))
        }
        @objc func fire(_ sender: Any?) { run() }
    }

    /// An icon-only borderless button (navigation, issue rows).
    static func icon(_ symbol: String, _ help: String, enabled: Bool = true, on: Bool = false, run: @escaping () -> Void) -> Action {
        let b = Action(title: "", symbol: symbol, help: help, bezel: .inline, run: run)
        b.isBordered = false
        b.isEnabled = enabled
        b.contentTintColor = on ? .controlAccentColor : .secondaryLabelColor
        b.widthAnchor.constraint(equalToConstant: 24).isActive = true
        return b
    }

    static func label(_ s: String, size: Double = L.bodyFontSize, weight: NSFont.Weight = .regular, color: NSColor = .labelColor,
                      wraps: Bool = false) -> NSTextField {
        let t = wraps ? NSTextField(wrappingLabelWithString: s) : NSTextField(labelWithString: s)
        t.font = .systemFont(ofSize: size, weight: weight)
        t.textColor = color
        t.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return t
    }

    static func hstack(_ views: [NSView], spacing: Double = 8, inset: Double = L.contentPadding) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = spacing
        s.edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: L.contentPadding)
        return s
    }

    static func vstack(_ views: [NSView], spacing: Double = 2) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        return s
    }

    static func height(_ v: NSView, _ h: Double) -> NSView {
        v.heightAnchor.constraint(greaterThanOrEqualToConstant: h).isActive = true
        return v
    }

    static func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        return v
    }

    static func gap(_ h: Double) -> NSView {
        let v = NSView()
        v.heightAnchor.constraint(equalToConstant: h).isActive = true
        return v
    }

    static func placeholder(_ s: String) -> [NSView] {
        let t = label(s, color: .secondaryLabelColor, wraps: true)
        t.alignment = .center
        return [gap(20), hstack([spacer(), t, spacer()])]
    }

    static func image(_ p: AXPixels, maxHeight: Double, maxWidth: Double) -> NSImageView {
        let v = NSImageView()
        if let cg = AXInspectorScreenView.cgImage(p) {
            let pw = Double(p.width) / p.scale, ph = Double(p.height) / p.scale
            let s = min(1, maxHeight / max(1, ph), maxWidth / max(1, pw))
            v.image = NSImage(cgImage: cg, size: NSSize(width: pw * s, height: ph * s))
            v.widthAnchor.constraint(equalToConstant: pw * s).isActive = true
            v.heightAnchor.constraint(equalToConstant: ph * s).isActive = true
        }
        v.imageScaling = .scaleProportionallyUpOrDown
        v.wantsLayer = true
        v.layer?.cornerRadius = 4
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor.separatorColor.cgColor
        return v
    }

    /// A group header with its disclosure chevron.
    static func sectionHeader(_ title: String, model: AXInspectorModel) -> NSView {
        let open = model.isOpen(title)
        let b = Action(title: "", symbol: open ? L.disclosureOpen : L.disclosureClosed, help: open ? "Hide \(title)" : "Show \(title)",
                       bezel: .inline) { model.toggleSection(title) }
        b.isBordered = false
        b.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        let t = label(title, size: L.headerFontSize, weight: .semibold)
        let row = hstack([b, t, spacer()], spacing: 4, inset: L.contentPadding - 6)
        row.setAccessibilityIdentifier("axinspect section \(title)")
        return height(row, L.sectionHeaderHeight)
    }

    /// A title / value row (values can be selected and copied).
    static func valueRow(_ title: String, _ value: String) -> NSView {
        let t = label(title, color: .secondaryLabelColor)
        t.alignment = .right
        t.widthAnchor.constraint(equalToConstant: L.labelColumnWidth).isActive = true
        let placeholder = [K.emptyString, K.emptyArray, K.emptyDescription].contains(value)
        let v = label(value, color: placeholder ? .tertiaryLabelColor : .labelColor)
        v.isSelectable = !placeholder
        v.lineBreakMode = .byTruncatingMiddle
        let row = hstack([t, v, spacer()])
        row.setAccessibilityIdentifier("axinspect row \(title)")
        return height(row, L.rowHeight)
    }

    // MARK: Inspection (§3)

    static func inspection(_ model: AXInspectorModel) -> [NSView] {
        if let why = model.unavailable { return placeholder(model.target == nil ? K.noTargets : why) }
        guard let e = model.selected else { return placeholder(model.target == nil ? K.noTargets : "No element selected") }
        let titles = K.sectionTitles
        var out: [NSView] = []
        if model.isPreviewShown { out.append(preview(e, model: model)) }
        out.append(navigationBar(model))
        out.append(sectionHeader(titles[0], model: model))
        if model.isOpen(titles[0]) { out += model.basicRows.map { valueRow($0.title, $0.value) } }
        out.append(sectionHeader(titles[1], model: model))
        if model.isOpen(titles[1]) {
            for a in model.actions {
                let t = label(a.title, color: .secondaryLabelColor)
                t.alignment = .right
                t.widthAnchor.constraint(equalToConstant: L.labelColumnWidth).isActive = true
                let b = Action(title: K.perform) { Task { await model.perform(a) } }
                b.controlSize = .small
                b.setAccessibilityLabel("\(K.perform) \(a.title)")
                let row = hstack([t, b, spacer()])
                row.setAccessibilityIdentifier("axinspect action \(a.name)")
                out.append(height(row, 26))
            }
        }
        out.append(sectionHeader(titles[2], model: model))
        if model.isOpen(titles[2]) { out += model.elementRows.map { valueRow($0.title, $0.value) } }
        out.append(sectionHeader(titles[3], model: model))
        if model.isOpen(titles[3]) {
            var crumbs: [NSView] = []
            for (i, p) in model.breadcrumb.enumerated() {
                if i > 0 { crumbs.append(label("\u{203A}", color: .tertiaryLabelColor)) }
                let b = Action(title: p.role, bezel: .inline) { model.select(p.id) }
                b.isBordered = false
                b.font = .systemFont(ofSize: L.captionFontSize, weight: p.id == e.id ? .semibold : .regular)
                b.contentTintColor = p.id == e.id ? .labelColor : .secondaryLabelColor
                crumbs.append(b)
            }
            let crumbRow = hstack(crumbs + [spacer()], spacing: 3)
            crumbRow.setAccessibilityIdentifier("axinspect breadcrumb")
            out.append(height(crumbRow, L.rowHeight))
            out.append(gap(4))
            for row in model.treeRows { out.append(treeRow(row, selected: row.id == e.id, model: model)) }
        }
        out.append(sectionHeader(titles[4], model: model))
        if model.isOpen(titles[4]) {
            if model.notificationsNeedApp {
                out.append(height(hstack([label(K.targetAppRequired, color: .secondaryLabelColor), spacer()]), L.rowHeight))
            } else if model.notifications.isEmpty {
                out.append(height(hstack([label(K.noNotifications, color: .secondaryLabelColor), spacer()]), L.rowHeight))
            }
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss"
            for n in model.notifications.prefix(50) {
                let row = hstack([label(f.string(from: n.time), size: L.captionFontSize, color: .secondaryLabelColor),
                                  label(n.name, weight: .medium), label(n.text ?? "", color: .secondaryLabelColor), spacer()])
                row.setAccessibilityIdentifier("axinspect notification")
                out.append(height(row, L.rowHeight))
            }
        }
        return out
    }

    /// The element preview (§3.1): its part of the screen and what VoiceOver says.
    static func preview(_ e: AXInspectorElement, model: AXInspectorModel) -> NSView {
        var items: [NSView] = []
        if let p = model.previewPixels { items.append(image(p, maxHeight: L.previewHeight - 36, maxWidth: L.inspectorWidth - 2 * L.contentPadding)) }
        let spoken = label(e.spokenDescription, size: L.captionFontSize, color: .secondaryLabelColor, wraps: true)
        spoken.preferredMaxLayoutWidth = L.inspectorWidth - 2 * L.contentPadding
        items.append(spoken)
        let v = vstack(items, spacing: 6)
        v.alignment = .centerX
        let row = hstack([spacer(), v, spacer()])
        row.setAccessibilityIdentifier("axinspect preview")
        return height(row, 40)
    }

    /// First, Previous, Auto-navigate, Next, Last, Speak; Auto-Interact (§3.3).
    static func navigationBar(_ model: AXInspectorModel) -> NSView {
        let row = hstack([
            icon(L.firstSymbol, K.firstHelp, enabled: model.canSelectPrevious) { model.selectFirst() },
            icon(L.previousSymbol, K.previousHelp, enabled: model.canSelectPrevious) { model.selectPrevious() },
            icon(model.isAutoNavigating ? L.stopSymbol : L.playSymbol, K.autoNavigateHelp, on: model.isAutoNavigating) { model.toggleAutoNavigate() },
            icon(L.nextSymbol, K.nextHelp, enabled: model.canSelectNext) { model.selectNext() },
            icon(L.lastSymbol, K.lastHelp, enabled: model.canSelectNext) { model.selectLast() },
            icon(L.speakSymbol, K.speakHelp) { model.speak() },
            spacer(),
            icon("arrow.turn.down.right", model.autoInteract ? K.disableAutoInteract : K.enableAutoInteract, on: model.autoInteract) {
                model.autoInteract.toggle()
            },
        ], spacing: 4)
        row.setAccessibilityIdentifier("axinspect navigation")
        return height(row, L.navigationBarHeight)
    }

    static func treeRow(_ row: AXInspectorModel.TreeRow, selected: Bool, model: AXInspectorModel) -> NSView {
        let e = row.element
        let b = Action(title: e.displayName, bezel: .inline) { model.select(e.id) }
        b.isBordered = false
        b.alignment = .left
        b.font = .systemFont(ofSize: L.bodyFontSize, weight: selected ? .semibold : .regular)
        b.contentTintColor = selected ? .white : (e.isAccessibilityElement ? .labelColor : .secondaryLabelColor)
        b.lineBreakMode = .byTruncatingTail
        let r = hstack([b, spacer()], inset: L.contentPadding + Double(row.depth) * L.treeIndent)
        r.wantsLayer = true
        if selected {
            r.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            r.layer?.cornerRadius = 5
        }
        r.setAccessibilityIdentifier("axinspect tree \(e.id)")
        return height(r, L.rowHeight)
    }

    // MARK: Audit (§4)

    static func audit(_ model: AXInspectorModel) -> [NSView] {
        if model.target == nil || model.unavailable != nil { return placeholder(model.unavailable ?? K.noTarget) }
        let run = Action(title: model.isAuditing ? K.auditing : K.runAudit) { Task { await model.runAudit() } }
        run.keyEquivalent = "\r"
        run.isEnabled = model.snapshot != nil && !model.isAuditing
        run.setAccessibilityIdentifier("axinspect run audit")
        let options = NSPopUpButton(frame: .zero, pullsDown: true)
        options.addItem(withTitle: K.auditOptions)
        OptionTarget.shared.model = model
        func add(_ title: String, _ tag: String, on: Bool) {
            let i = NSMenuItem(title: title, action: #selector(OptionTarget.choose(_:)), keyEquivalent: "")
            i.state = on ? .on : .off
            i.representedObject = tag
            i.target = OptionTarget.shared
            options.menu?.addItem(i)
        }
        for k in AXAuditKind.allCases { add(k.title, "kind:" + k.rawValue, on: model.auditKinds.contains(k)) }
        options.menu?.addItem(.separator())
        add(K.groupByAudit, "group:audit", on: model.grouping == .audit)
        add(K.groupByScreen, "group:screen", on: model.grouping == .screen)
        options.menu?.addItem(.separator())
        add(model.showsIgnored ? K.hideIgnored : K.showIgnored, "ignored", on: false)
        options.setAccessibilityLabel(K.auditOptions)
        options.setAccessibilityIdentifier("axinspect options")
        let save = icon(L.saveSymbol, K.saveReport, enabled: !model.runs.isEmpty) { AXInspectorReportSaver.save(model) }
        let clear = icon(L.clearSymbol, K.clear, enabled: !model.runs.isEmpty) { model.requestClear() }
        var out: [NSView] = [height(hstack([run, options, spacer(), save, clear]), 40)]
        if model.isConfirmingClear {
            let row = hstack([label(K.clearResults, weight: .medium), spacer(),
                              Action(title: K.cancel) { model.isConfirmingClear = false },
                              Action(title: K.clear) { model.clearAudits() }])
            row.setAccessibilityIdentifier("axinspect confirm clear")
            out.append(height(row, 34))
        }
        guard !model.runs.isEmpty else { return out + placeholder("Run an audit to check the current screen.") }
        for g in model.resultGroups {
            let title = label(g.title, size: L.headerFontSize, weight: .semibold)
            title.setContentCompressionResistancePriority(.required, for: .horizontal)
            let header = hstack([title, label(g.summary, size: L.captionFontSize, color: .secondaryLabelColor), spacer()])
            header.setAccessibilityIdentifier("axinspect group \(g.title)")
            out.append(height(header, L.sectionHeaderHeight))
            if g.issues.isEmpty {
                let ok = NSImageView(image: NSImage(systemSymbolName: L.passedSymbol, accessibilityDescription: nil) ?? NSImage())
                ok.contentTintColor = .systemGreen
                out.append(height(hstack([ok, label(K.noIssues, color: .secondaryLabelColor), spacer()]), L.rowHeight))
            }
            for issue in g.issues { out += issueRows(issue, model: model) }
        }
        return out
    }

    /// The menu target of the Options items.
    @MainActor
    final class OptionTarget: NSObject {
        static let shared = OptionTarget()
        weak var model: AXInspectorModel?
        @objc func choose(_ sender: NSMenuItem) {
            guard let tag = sender.representedObject as? String, let model else { return }
            if tag.hasPrefix("kind:"), let k = AXAuditKind(rawValue: String(tag.dropFirst(5))) { model.toggleAuditKind(k) }
            if tag == "group:audit" { model.grouping = .audit }
            if tag == "group:screen" { model.grouping = .screen }
            if tag == "ignored" { model.showsIgnored.toggle() }
        }
    }

    /// An issue row: disclosure, type icon, description and element, then
    /// Capture, Fix suggestions and Show Element (§4.3). A click highlights
    /// the element; a double click shows it in Inspection.
    final class IssueRow: NSStackView {
        var onClick: () -> Void = {}
        var onDoubleClick: () -> Void = {}
        override func mouseDown(with event: NSEvent) {
            if event.clickCount >= 2 { onDoubleClick() } else { onClick() }
        }
    }

    static func issueRows(_ issue: AXAuditIssue, model: AXInspectorModel) -> [NSView] {
        let open = model.expandedIssues.contains(issue.id)
        let disclose = Action(title: "", symbol: open ? L.disclosureOpen : L.disclosureClosed, help: "Details", bezel: .inline) {
            model.toggleExplanation(issue)
        }
        disclose.isBordered = false
        disclose.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        let kindIcon = NSImageView(image: NSImage(systemSymbolName: L.issueSymbol, accessibilityDescription: issue.kind.title) ?? NSImage())
        kindIcon.contentTintColor = .systemYellow
        let text = vstack([label(issue.title, weight: .medium),
                           label("\(issue.kind.title) \u{00B7} \(issue.elementName)", size: L.captionFontSize, color: .secondaryLabelColor)], spacing: 1)
        let row = IssueRow(views: [disclose, kindIcon, text, spacer(),
                                   icon(L.captureSymbol, K.capture, on: model.captureShownIssues.contains(issue.id)) { model.toggleCapture(issue) },
                                   icon(L.fixSymbol, K.fixSuggestions, on: model.fixShownIssues.contains(issue.id)) { model.toggleFix(issue) },
                                   icon(L.showElementSymbol, K.showElement) { model.showElement(issue) }])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 0, left: L.contentPadding - 6, bottom: 0, right: L.contentPadding)
        row.onClick = { model.highlight(issue) }
        row.onDoubleClick = { model.showElement(issue) }
        row.wantsLayer = true
        if model.selectedIssueID == issue.id {
            row.layer?.backgroundColor = NSColor.selectedContentBackgroundColor.withAlphaComponent(0.25).cgColor
            row.layer?.cornerRadius = 6
        }
        row.setAccessibilityIdentifier("axinspect issue \(issue.id)")
        var out: [NSView] = [height(row, L.issueRowHeight)]
        if open { out.append(note(issue.detail, color: .secondaryLabelColor)) }
        if model.fixShownIssues.contains(issue.id) { out.append(note(issue.fix, color: .labelColor, boxed: true, title: K.fixSuggestions)) }
        if model.captureShownIssues.contains(issue.id), let p = model.capture(issue) {
            let row = hstack([image(p, maxHeight: 220, maxWidth: 200), spacer()], inset: L.contentPadding + 38)
            row.setAccessibilityIdentifier("axinspect capture")
            out.append(row)
            out.append(gap(6))
        }
        return out
    }

    static func note(_ s: String, color: NSColor, boxed: Bool = false, title: String? = nil) -> NSView {
        let t = label(s, size: L.captionFontSize, color: color, wraps: true)
        t.preferredMaxLayoutWidth = L.inspectorWidth - 2 * L.contentPadding - 54
        var views: [NSView] = [t]
        if let title { views.insert(label(title, size: L.captionFontSize, weight: .semibold), at: 0) }
        let content = vstack(views, spacing: 3)
        let wrap = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(content)
        let inset = L.contentPadding + 38
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: inset + (boxed ? 8 : 0)),
            content.trailingAnchor.constraint(lessThanOrEqualTo: wrap.trailingAnchor, constant: -L.contentPadding - (boxed ? 8 : 0)),
            content.topAnchor.constraint(equalTo: wrap.topAnchor, constant: boxed ? 8 : 2),
            content.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: boxed ? -8 : -6),
        ])
        if boxed {
            let box = NSView()
            box.wantsLayer = true
            box.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.12).cgColor
            box.layer?.cornerRadius = 8
            box.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(box, positioned: .below, relativeTo: content)
            NSLayoutConstraint.activate([
                box.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: inset),
                box.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -L.contentPadding),
                box.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 2),
                box.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -4),
            ])
        }
        return wrap
    }

    // MARK: Settings (§5)

    static func settings(_ model: AXInspectorModel) -> [NSView] {
        guard model.target != nil else { return placeholder(K.noTarget) }
        var out: [NSView] = [gap(6)]
        for s in AXInspectorSetting.allCases { out.append(settingRow(s, model: model)) }
        out.append(dynamicTypeRow(model))
        return out
    }

    /// The switches' and slider's targets (controls hold theirs weakly).
    final class SwitchTarget: NSObject {
        let run: (Bool) -> Void
        init(_ run: @escaping (Bool) -> Void) { self.run = run }
        @objc func changed(_ sender: NSSwitch) { run(sender.state == .on) }
        @objc func slid(_ sender: NSSlider) { run(true) }
    }

    /// The live rows' targets; emptied when the section is built again.
    static var targets: [SwitchTarget] = []

    static func settingRow(_ s: AXInspectorSetting, model: AXInspectorModel) -> NSView {
        let sw = NSSwitch()
        sw.controlSize = .small
        sw.state = model.settings.isOn(s) ? .on : .off
        sw.isEnabled = model.isAvailable(s)
        let target = SwitchTarget { on in Task { await model.set(s, on: on) } }
        targets.append(target)
        sw.target = target
        sw.action = #selector(SwitchTarget.changed(_:))
        sw.setAccessibilityLabel(s.title)
        let title = label(s.title, color: model.isAvailable(s) ? .labelColor : .secondaryLabelColor)
        let row = hstack([title, spacer(), sw])
        if let help = model.unavailableHelp(s) {
            row.toolTip = help
            sw.toolTip = help
            title.toolTip = help
        }
        row.setAccessibilityIdentifier("axinspect setting \(s.rawValue)")
        return height(row, L.settingRowHeight)
    }

    static func dynamicTypeRow(_ model: AXInspectorModel) -> NSView {
        let sizes = ContentSize.allCases
        let slider = NSSlider(value: Double(model.settings.contentSize.index), minValue: 0, maxValue: Double(sizes.count - 1), target: nil, action: nil)
        slider.numberOfTickMarks = sizes.count
        slider.allowsTickMarkValuesOnly = true
        slider.controlSize = .small
        slider.setAccessibilityLabel(L.dynamicTypeTitle)
        let target = SwitchTarget { [weak slider] _ in
            guard let slider else { return }
            let size = sizes[max(0, min(sizes.count - 1, Int(slider.doubleValue.rounded())))]
            Task { await model.setContentSize(size) }
        }
        targets.append(target)
        slider.target = target
        slider.action = #selector(SwitchTarget.slid(_:))
        let title = vstack([label(L.dynamicTypeTitle), label(model.settings.contentSize.title, size: L.captionFontSize, color: .secondaryLabelColor)], spacing: 0)
        let slide = hstack([label("A", size: 10, color: .secondaryLabelColor), slider, label("A", size: 17, color: .secondaryLabelColor)], inset: 0)
        let column = vstack([title, slide], spacing: 6)
        let row = hstack([column, spacer()])
        slider.widthAnchor.constraint(equalToConstant: L.inspectorWidth - 2 * L.contentPadding - 44).isActive = true
        row.setAccessibilityIdentifier("axinspect setting dynamic-type")
        return height(row, 60)
    }
}

extension AXInspectorPaneViews {
    // MARK: Color Contrast Calculator (§6)

    /// A hex field's target: a valid hex sets the colour.
    final class HexTarget: NSObject, NSTextFieldDelegate {
        let set: (AXColor) -> Void
        init(_ set: @escaping (AXColor) -> Void) { self.set = set }
        @objc func commit(_ sender: NSTextField) {
            if let c = AXColor(hex: sender.stringValue) { set(c) } else { NSSound.beep() }
        }
    }

    static var hexTargets: [HexTarget] = []

    static func swatch(_ c: AXColor) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(srgbRed: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255, alpha: 1).cgColor
        v.layer?.cornerRadius = 4
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor.separatorColor.cgColor
        v.widthAnchor.constraint(equalToConstant: 22).isActive = true
        v.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return v
    }

    static func colorRow(_ title: String, _ c: AXColor, id: String, set: @escaping (AXColor) -> Void) -> NSView {
        let t = label(title, color: .secondaryLabelColor)
        t.alignment = .right
        t.widthAnchor.constraint(equalToConstant: 84).isActive = true
        let field = NSTextField(string: c.hex)
        field.font = .monospacedSystemFont(ofSize: L.bodyFontSize, weight: .regular)
        field.widthAnchor.constraint(equalToConstant: 90).isActive = true
        let target = HexTarget(set)
        hexTargets.append(target)
        field.target = target
        field.action = #selector(HexTarget.commit(_:))
        field.setAccessibilityLabel(title)
        let row = hstack([t, swatch(c), field, spacer()])
        row.setAccessibilityIdentifier("axinspect calculator \(id)")
        return height(row, 30)
    }

    static func calculator(_ model: AXInspectorModel) -> [NSView] {
        hexTargets.removeAll()
        let c = model.calculator
        let header = hstack([label(K.calculatorTitle, size: L.headerFontSize, weight: .semibold), spacer(),
                             icon("arrow.left.arrow.right", "Swap colors") { model.calculator.swap() },
                             icon("xmark", "Close") { model.isCalculatorShown = false }])
        header.setAccessibilityIdentifier("axinspect calculator")
        let sample = label("Aa  The quick brown fox", size: min(28, c.fontSize), weight: c.isBold ? .bold : .regular,
                           color: NSColor(srgbRed: Double(c.foreground.r) / 255, green: Double(c.foreground.g) / 255, blue: Double(c.foreground.b) / 255, alpha: 1))
        sample.drawsBackground = true
        sample.backgroundColor = NSColor(srgbRed: Double(c.background.r) / 255, green: Double(c.background.g) / 255, blue: Double(c.background.b) / 255, alpha: 1)
        let size = NSStepper()
        size.minValue = 6
        size.maxValue = 96
        size.increment = 1
        size.doubleValue = c.fontSize
        let sizeTarget = SwitchTarget { [weak size] _ in if let size { model.calculator.fontSize = size.doubleValue } }
        targets.append(sizeTarget)
        size.target = sizeTarget
        size.action = #selector(SwitchTarget.slid(_:))
        size.setAccessibilityLabel("Font size")
        let bold = NSButton(checkboxWithTitle: "Bold", target: nil, action: nil)
        bold.state = c.isBold ? .on : .off
        let boldTarget = SwitchTarget { [weak bold] _ in if let bold { model.calculator.isBold = bold.state == .on } }
        targets.append(boldTarget)
        bold.target = boldTarget
        bold.action = #selector(SwitchTarget.slid(_:))
        let sizeLabel = label("Font size", color: .secondaryLabelColor)
        sizeLabel.alignment = .right
        sizeLabel.widthAnchor.constraint(equalToConstant: 84).isActive = true
        let ratio = label(c.ratioText, size: 22, weight: .semibold)
        ratio.setAccessibilityIdentifier("axinspect calculator ratio")
        let verdict = NSImageView(image: NSImage(systemSymbolName: c.passes ? L.passedSymbol : L.issueSymbol, accessibilityDescription: nil) ?? NSImage())
        verdict.contentTintColor = c.passes ? .systemGreen : .systemYellow
        let result = vstack([label(c.resultLine, weight: .medium), label(c.passLine, size: L.captionFontSize, color: .secondaryLabelColor)], spacing: 1)
        result.setAccessibilityIdentifier("axinspect calculator result")
        return [
            gap(6), height(header, L.sectionHeaderHeight),
            colorRow("Text", c.foreground, id: "text") { model.calculator.foreground = $0 },
            colorRow("Background", c.background, id: "background") { model.calculator.background = $0 },
            height(hstack([sizeLabel, label("\(AXRect.num(c.fontSize)) pt"), size, bold, spacer()]), 30),
            height(hstack([sample, spacer()]), 40),
            height(hstack([ratio, verdict, result, spacer()]), 44),
            gap(6),
        ] + [{ let b = NSBox(); b.boxType = .separator; return b }()]
    }
}

/// Save Audit Report As… (§4.4): a save panel attached to the window.
@MainActor
enum AXInspectorReportSaver {
    /// Tests replace it (no panel on screen).
    static var choose: (String, @escaping (URL?) -> Void) -> Void = { name, done in
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.html]
        if let w = AccessibilityInspectorWindowController.shared?.window {
            panel.beginSheetModal(for: w) { r in done(r == .OK ? panel.url : nil) }
        } else {
            done(panel.runModal() == .OK ? panel.url : nil)
        }
    }

    static func save(_ model: AXInspectorModel) {
        choose("Accessibility Audit.html") { url in
            guard let url else { return }
            do { try model.saveReport(to: url) } catch { NSSound.beep() }
        }
    }
}
