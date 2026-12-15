import AppKit
import YcodeIDECore

/// Build Rules as cards (B7-F14-SETTINGS item 5, `BuildRuleCard`): each
/// rule is a full-width rounded card with a right-aligned label column
/// (Name, Process, Using) and the values on the right; Process is a pop-up
/// showing the file type's name ("Swift source files"), enabled for the
/// target's own rules; "Copy to Target" (and a custom rule's trash) sit at
/// the card's top right. An "Add Build Rule" row ends the list.
extension ProjectEditorController {
    func buildRulesView(_ t: String) -> NSView {
        let plus = symbolButton("plus", BuildRuleCard.addRowHelp, #selector(addBuildRuleClicked), id: "addBuildRule")
        let scope = NSSegmentedControl(labels: ProjectEditorModel.buildRuleScopes, trackingMode: .selectOne, target: self,
                                       action: #selector(buildRuleScopeChosen(_:)))
        scope.selectedSegment = ProjectEditorModel.buildRuleScopes.firstIndex(of: buildRuleScope) ?? 0
        scope.identifier = .init("buildRuleScope")
        let bar = NSStackView(views: [plus, scope, filterField("buildRules", value: tabFilters["buildRules"] ?? "")])
        bar.spacing = 10
        var cards: [NSView] = []
        ruleCards = [:]
        // P-105: the target's own rules, then (scope All) the system rules
        // for its platform and product type.
        for r in model.buildRuleEntries(target: t, scope: buildRuleScope, filter: tabFilters["buildRules"] ?? "") {
            cards.append(buildRuleCard(r))
        }
        cards.append(addBuildRuleRow())
        return fullWidthPage(bar, cards)
    }

    /// One rule's card.
    func buildRuleCard(_ r: BuildRuleEntry) -> NSView {
        let name = NSTextField(labelWithString: r.title)
        name.font = .boldSystemFont(ofSize: 11)
        name.lineBreakMode = .byTruncatingTail
        // Process: a pop-up of file type names (the target's own rules
        // change it; a system rule's is read-only).
        let process = NSPopUpButton(frame: .zero, pullsDown: false)
        process.controlSize = .small
        process.font = .systemFont(ofSize: 11)
        let fileType = r.isSystem ? nil : model.buildRuleFileType(r.id)
        let shown = fileType.map(BuildRuleFileTypes.name) ?? r.processTitle
        if r.isEditable {
            process.addItems(withTitles: BuildRuleFileTypes.choices.map(\.title))
            if process.item(withTitle: shown) == nil { process.addItem(withTitle: shown) }
        } else {
            process.addItem(withTitle: shown)
        }
        process.selectItem(withTitle: shown)
        process.isEnabled = r.isEditable
        process.identifier = .init("ruleProcess:" + r.id)
        process.target = self
        process.action = #selector(ruleProcessChosen(_:))
        // workflows-observed.md §3: Process's accessibility value adds the
        // file type and patterns; Using's help gives the tool's identifier.
        if let detail = r.detail { process.setAccessibilityValueDescription(detail) }
        var processViews: [NSView] = [process]
        if fileType == BuildRuleFileTypes.patternProxy {
            let patterns = NSTextField(labelWithString: r.processTitle)
            patterns.font = .systemFont(ofSize: 11)
            processViews.append(patterns)
        }
        let using = NSTextField(labelWithString: r.usingTitle)
        using.font = .systemFont(ofSize: 11)
        using.toolTip = r.toolIdentifier
        let rows: [(String, NSView)] = [("Name", name), ("Process", NSStackView(views: processViews)), ("Using", using)]
        let grid = NSGridView(views: rows.map { label, value -> [NSView] in
            let l = NSTextField(labelWithString: label)
            l.font = .systemFont(ofSize: 11)
            l.textColor = .secondaryLabelColor
            l.alignment = .right
            return [l, value]
        })
        grid.column(at: 0).width = CGFloat(BuildRuleCard.labelColumnWidth)
        grid.column(at: 0).xPlacement = .trailing
        grid.columnSpacing = CGFloat(BuildRuleCard.labelGap)
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 6
        let copy = NSButton(title: BuildRuleEntry.copyTitle, target: self, action: #selector(copyRuleClicked(_:)))
        copy.identifier = .init("copy:" + r.id)
        copy.controlSize = .small
        var accessories: [NSView] = [copy]
        if r.isRemovable {
            let trash = symbolButton("trash", "Delete build rule", #selector(removeRuleClicked(_:)), id: "remove:" + r.id)
            trash.isBordered = false
            accessories.insert(trash, at: 0)
        }
        let side = NSStackView(views: accessories)
        side.spacing = 6
        let card = BuildRuleCardView()
        card.identifier = .init(r.isSystem ? "systemRule:" + r.id.dropFirst("system:".count) : "rule:" + r.id)
        card.setAccessibilityElement(true)
        card.setAccessibilityRole(.group)
        card.setAccessibilityLabel(r.title)
        ruleCards[r.title] = card
        for v in [grid, side] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(v)
        }
        let pad = CGFloat(BuildRuleCard.padding)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: card.topAnchor, constant: pad),
            grid.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: pad),
            grid.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -pad),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: side.leadingAnchor, constant: -pad),
            side.topAnchor.constraint(equalTo: card.topAnchor, constant: pad - 2),
            side.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -pad),
        ])
        return card
    }

    /// "Add Build Rule" after the last card.
    func addBuildRuleRow() -> NSView {
        let b = NSButton(title: BuildRuleCard.addRowTitle, image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil) ?? NSImage(),
                         target: self, action: #selector(addBuildRuleClicked))
        b.imagePosition = .imageLeading
        b.isBordered = false
        b.font = .systemFont(ofSize: 11)
        b.contentTintColor = .controlAccentColor
        b.toolTip = BuildRuleCard.addRowHelp
        b.identifier = .init("addBuildRuleRow")
        return b
    }

    /// A page whose cards span its width (less the insets).
    func fullWidthPage(_ bar: NSView, _ cards: [NSView]) -> NSView {
        let stack = NSStackView(views: [bar] + cards)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 24, bottom: 20, right: 24)
        let flipped = FlippedView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        flipped.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: flipped.topAnchor), stack.leadingAnchor.constraint(equalTo: flipped.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: flipped.trailingAnchor), stack.bottomAnchor.constraint(equalTo: flipped.bottomAnchor),
        ])
        for c in cards where c is BuildRuleCardView {
            c.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48).isActive = true
            c.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(BuildRuleCard.minimumWidth)).isActive = true
        }
        let scroll = NSScrollView()
        scroll.documentView = flipped
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        flipped.translatesAutoresizingMaskIntoConstraints = false
        let fill = flipped.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        fill.priority = .defaultHigh
        fill.isActive = true
        flipped.widthAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.widthAnchor).isActive = true
        return scroll
    }

    @objc func ruleProcessChosen(_ p: NSPopUpButton) {
        guard let id = p.identifier?.rawValue.dropFirst("ruleProcess:".count), let title = p.titleOfSelectedItem,
              let type = BuildRuleFileTypes.fileType(forTitle: title) else { return }
        setBuildRuleFileType(String(id), fileType: type)
    }

    /// A custom rule's Process choice.
    public func setBuildRuleFileType(_ id: String, fileType: String) {
        model.setBuildRuleFileType(id, fileType: fileType)
        onChange?(model.proj)
        if tab == .buildRules { showTab() }
    }
}

/// A rule's card: a rounded fill a step off the page, with a hairline.
final class BuildRuleCardView: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.cornerRadius = CGFloat(BuildRuleCard.cornerRadius)
        layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.08).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
}
