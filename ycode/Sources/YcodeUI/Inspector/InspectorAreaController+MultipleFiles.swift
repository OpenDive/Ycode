import AppKit
import YcodeIDECore

/// The File inspector with several files selected in the project navigator
/// (P-091, `MultipleFileInspector`; `workflows-observed.md` §4): Identity
/// and Type with "Multiple Values" for what differs, On Demand Resource
/// Tags (disabled), Target Membership as a table with a checkbox per target
/// for all the files (mixed when some are members) and Add / Remove / Edit
/// about "these files", and Text Settings.
extension InspectorAreaController {
    /// Shows the File inspector for several files (one file: `show(file:)`).
    public func show(files: [URL]) {
        guard files.count > 1 else {
            show(file: files.first)
            return
        }
        if files != shownFiles { selectedMemberships = [] }
        shownFiles = files
        select(selectedIndex)
    }

    /// The target checkboxes of the shown multiple selection (tests).
    public var multipleSelectionTargets: [MultipleFileInspector.Target] {
        MultipleFileInspector.targets(shownFiles.map { fileInfo?($0) ?? FileInspectorInfo() })
    }

    func multipleFileInspector() {
        typealias M = MultipleFileInspector
        fileControls = [:]
        content.edgeInsets.top = Self.contentTopInset - InspectorStyle.firstHeadingRaise
        let identityHeading = heading("Identity and Type")
        content.addArrangedSubview(identityHeading)
        content.setCustomSpacing(InspectorStyle.firstHeadingRaise, after: identityHeading)
        let infos = shownFiles.map { fileInfo?($0) ?? FileInspectorInfo() }
        shownInfo = nil
        let typeNames = zip(shownFiles, infos).map { Self.typeName(for: $0, recordedType: $1.recordedType) }
        // B7-F14-SETTINGS item 7: each field shows what the files share,
        // "Multiple Values" where they differ.
        let identity = M.identity(urls: shownFiles, infos: infos, typeNames: typeNames)
        // Name: empty with the "Multiple Values" placeholder when the names differ.
        let name = NSTextField(string: identity.name)
        name.font = .systemFont(ofSize: 11)
        InspectorStyle.fill(name)
        name.placeholderString = M.multipleValues
        name.isEnabled = false
        name.widthAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
        nameField = name
        content.addArrangedSubview(row("Name", name))
        rowValues.append(("Name", identity.name))
        let type = identity.type
        let typeRow = row("Type", popUp("Type", [type]))
        content.addArrangedSubview(typeRow)
        rowValues.append(("Type", type))
        let typeRule = addInnerRule()
        content.setCustomSpacing(0, after: typeRow)
        content.setCustomSpacing(InspectorStyle.afterTypeRule, after: typeRule)
        // Location: disabled, with a folder button.
        let location = popUp("Location", [M.location])
        location.isEnabled = false
        let choose = NSButton(image: NSImage(systemSymbolName: "folder", accessibilityDescription: "Choose location")!, target: nil, action: nil)
        choose.isBordered = false
        choose.toolTip = "Choose location"
        fileControls["Choose Location"] = choose
        let locationRow = row("Location", NSStackView(views: [location, choose]))
        content.addArrangedSubview(locationRow)
        content.setCustomSpacing(InspectorStyle.afterLocation, after: locationRow)
        let path = InspectorStyle.pathLabel(identity.fullPath)
        if identity.isMultiple("Full Path") { path.textColor = .placeholderTextColor }
        content.addArrangedSubview(row("Full Path", path))
        rowValues.append(("Full Path", identity.fullPath))
        addInnerRule()
        if let wc = identity.workingCopy, let rel = identity.relativePath {
            for (k, v) in [("Working Copy", wc), ("Relative Path", rel)] {
                let r = row(k, v)
                // "Multiple Values" is drawn in the placeholder style.
                if v == M.multipleValues { Self.dimValue(in: r) }
                content.addArrangedSubview(r)
                rowValues.append((k, v))
            }
        }
        onDemandResourceTags(resource: false)
        multipleMembershipTable(M.targets(infos))
        // The first file's settings stand for the selection.
        if let first = shownFiles.first { textSettings(first) }
    }

    /// Draws a row's value text in the placeholder style ("Multiple Values").
    static func dimValue(in row: NSView) {
        guard let value = (row as? NSStackView)?.arrangedSubviews.last as? NSTextField else { return }
        value.textColor = .placeholderTextColor
    }

    /// Target Membership: a bordered table, one row per target (checkbox,
    /// glyph, name, "Default"), then Add, Remove and Edit.
    private func multipleMembershipTable(_ targets: [MultipleFileInspector.Target]) {
        typealias M = MultipleFileInspector
        content.addArrangedSubview(heading("Target Membership"))
        let table = NSStackView()
        table.orientation = .vertical
        table.alignment = .leading
        table.spacing = 2
        table.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 0, right: 4)
        table.wantsLayer = true
        table.layer?.borderWidth = 1
        table.layer?.borderColor = InspectorStyle.tableBorder.cgColor
        table.heightAnchor.constraint(greaterThanOrEqualToConstant: InspectorStyle.membershipTableHeight).isActive = true
        fileControls["Target Membership Table"] = table
        for t in targets {
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(multipleMembershipClicked(_:)))
            box.controlSize = .small
            box.allowsMixedState = true
            box.state = switch t.state { case .on: .on; case .off: .off; case .mixed: .mixed }
            box.isEnabled = t.isEditable
            box.identifier = .init(t.targetID)
            box.toolTip = M.membershipHelp(t.name)
            box.setAccessibilityLabel(t.name)
            fileControls["Target \(t.name)"] = box
            let icon = NSImageView(image: InspectorStyle.targetIcon())
            icon.setAccessibilityLabel("Target")
            let name = NSTextField(labelWithString: t.name)
            name.font = .systemFont(ofSize: 11)
            let kind = NSTextField(labelWithString: M.membershipKind)
            kind.font = .systemFont(ofSize: 10)
            kind.textColor = .secondaryLabelColor
            let text = NSStackView(views: [name, kind])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 0
            let r = NSStackView(views: [box, icon, text])
            r.spacing = 4
            table.addArrangedSubview(r)
            rowValues.append(("Target", t.name))
        }
        func small(_ symbol: String, _ tip: String, enabled: Bool, _ sel: Selector?) -> NSButton {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(), target: self, action: sel)
            b.isBordered = false
            b.toolTip = tip
            b.isEnabled = enabled
            b.widthAnchor.constraint(equalToConstant: 20).isActive = true
            return b
        }
        let add = small("plus", M.addHelp, enabled: true, #selector(multipleAddClicked(_:)))
        let remove = small("minus", M.removeHelp, enabled: M.removeEnabled, nil)
        let edit = small("pencil", M.editHelp, enabled: M.editEnabled, nil)
        fileControls["Add Target"] = add
        fileControls["Remove Target"] = remove
        fileControls["Edit Target Membership"] = edit
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .vertical)
        table.addArrangedSubview(spacer)
        let rule = NSBox.hairline()
        table.addArrangedSubview(rule)
        rule.widthAnchor.constraint(equalTo: table.widthAnchor).isActive = true
        var footer: [NSView] = []
        for b in [add, remove, edit] {
            if !footer.isEmpty {
                let line = NSBox()
                line.boxType = .separator
                line.heightAnchor.constraint(equalToConstant: 13).isActive = true
                footer.append(line)
            }
            footer.append(b)
        }
        let buttons = NSStackView(views: footer)
        buttons.spacing = 2
        buttons.heightAnchor.constraint(equalToConstant: InspectorStyle.membershipFooterHeight).isActive = true
        table.addArrangedSubview(buttons)
        table.setCustomSpacing(0, after: rule)
        table.setCustomSpacing(0, after: spacer)
        content.addArrangedSubview(table)
        table.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -Self.horizontalInsets).isActive = true
    }

    @objc private func multipleMembershipClicked(_ b: NSButton) {
        guard let id = b.identifier?.rawValue, let t = multipleSelectionTargets.first(where: { $0.targetID == id }) else { return }
        setMultipleMembership(t, member: MultipleFileInspector.newMembership(after: t.state))
    }

    /// Add: the targets not every file is in; choosing one adds them all.
    @objc private func multipleAddClicked(_ b: NSButton) {
        let menu = NSMenu()
        for t in multipleSelectionTargets where t.state != .on && t.isEditable {
            let item = menu.addItem(withTitle: t.name, action: #selector(multipleAddChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = t.targetID
        }
        guard b.window?.isVisible == true, !menu.items.isEmpty else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height), in: b)
    }

    @objc private func multipleAddChosen(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let t = multipleSelectionTargets.first(where: { $0.targetID == id }) else { return }
        setMultipleMembership(t, member: true)
    }

    /// Adds every selected file to the target, or removes them all.
    public func setMultipleMembership(_ t: MultipleFileInspector.Target, member: Bool) {
        guard t.isEditable else { return }
        for f in shownFiles { onSetMembership?(f, t.targetID, member) }
        select(selectedIndex)
    }
}
