import AppKit
import YcodeIDECore

/// Beta 7 (B7-PROJECT) controls of the project editor's tabs: a test
/// bundle's Testing section (P-106), the Signing pop-ups (P-097) and the
/// Build Phases compiler flags (P-104). The data comes from the shared
/// model in `YcodeIDECore/Project`.
extension ProjectEditorController {
    // MARK: Testing (P-106)

    func testingBody(_ t: String) -> NSView {
        guard let s = model.testingSection(target: t, configuration: configuration) else { return NSView() }
        let host = NSPopUpButton(frame: .zero, pullsDown: false)
        host.addItems(withTitles: s.choices)
        host.selectItem(withTitle: s.hostApplication ?? ProjectEditorModel.noHostApplication)
        host.identifier = .init("hostApplication")
        host.controlSize = .small
        host.target = self
        host.action = #selector(hostApplicationChosen(_:))
        var rows: [(String, NSView)] = [("Host Application", host)]
        if s.showsAllowTestingHostAPIs {
            let allow = NSButton(checkboxWithTitle: ProjectEditorModel.allowTestingHostAPIsTitle, target: self,
                                 action: #selector(allowTestingHostAPIsToggled(_:)))
            allow.state = s.allowsTestingHostAPIs ? .on : .off
            allow.isEnabled = s.canAllowTestingHostAPIs
            allow.identifier = .init("allowTestingHostAPIs")
            allow.controlSize = .small
            rows.append(("", allow))
        }
        return grid(rows)
    }

    @objc func hostApplicationChosen(_ p: NSPopUpButton) { setHostApplication(p.titleOfSelectedItem ?? ProjectEditorModel.noHostApplication) }
    @objc func allowTestingHostAPIsToggled(_ b: NSButton) { setAllowsTestingHostAPIs(b.state == .on) }

    /// Chooses the selected test bundle's host application ("None" removes it).
    public func setHostApplication(_ host: String) {
        guard let t = selectedTarget else { return }
        model.setHostApplication(host, target: t)
        onChange?(model.proj)
        showTab()
    }

    public func setAllowsTestingHostAPIs(_ on: Bool) {
        guard let t = selectedTarget else { return }
        model.setAllowsTestingHostAPIs(on, target: t)
        onChange?(model.proj)
        showTab()
    }

    // MARK: Signing (P-097)

    /// The configuration a Signing edit writes: the scope's, or every one.
    var signingEditConfiguration: String? { signingScope == "All" ? nil : signingScope }

    @objc func teamChosen(_ p: NSPopUpButton) { setTeam(p.titleOfSelectedItem ?? ProjectEditorModel.noTeamTitle) }

    @objc func certificateChosen(_ p: NSPopUpButton) {
        let platform = String((p.identifier?.rawValue ?? "").dropFirst("signingCertificate:".count))
        setSigningCertificate(p.titleOfSelectedItem ?? "", platform: platform)
    }

    /// Chooses a team ("None" removes `DEVELOPMENT_TEAM`).
    public func setTeam(_ choice: String) {
        guard let t = selectedTarget else { return }
        model.setTeam(choice, target: t, configuration: signingEditConfiguration)
        onChange?(model.proj)
        showTab()
    }

    /// Chooses a Signing Certificate for a platform's box.
    public func setSigningCertificate(_ title: String, platform: String) {
        guard let t = selectedTarget else { return }
        model.setSigningCertificate(title, platform: platform, target: t, configuration: signingEditConfiguration)
        onChange?(model.proj)
        showTab()
    }

    // MARK: Build Phases compiler flags (P-104)

    /// A Compile Sources row's Compiler Flags field ("flags:<build file>").
    func compilerFlagsField(_ item: BuildPhaseItem) -> NSTextField {
        let f = NSTextField(string: item.compilerFlags ?? "")
        f.isBordered = false
        f.drawsBackground = false
        f.font = .systemFont(ofSize: 11)
        f.placeholderString = ""
        f.isEditable = item.id != nil
        f.identifier = .init("flags:" + (item.id ?? ""))
        f.delegate = self
        return f
    }

    /// Writes a build file's `COMPILER_FLAGS` (empty removes it).
    public func setCompilerFlags(_ flags: String, buildFile id: String) {
        model.setCompilerFlags(flags, buildFile: id)
        onChange?(model.proj)
    }

    /// A phase item's glyph (P-104).
    func phaseItemCell(_ item: BuildPhaseItem) -> NSView {
        let icon = NSImageView(image: Self.fileGlyphImage(item.glyph))
        icon.contentTintColor = .secondaryLabelColor
        icon.identifier = .init("glyph:" + item.glyph)
        icon.widthAnchor.constraint(equalToConstant: 14).isActive = true
        let name = NSTextField.cell(item.name, font: .systemFont(ofSize: 11))
        let row = NSStackView(views: [icon, name])
        row.spacing = 4
        return row
    }

    /// The image for a `BuildPhaseItem.glyph` name (no trademark symbols).
    static func fileGlyphImage(_ glyph: String) -> NSImage {
        let symbol = switch glyph {
        case "swift", "c": "chevron.left.forwardslash.chevron.right"
        case "header": "h.square"
        case "assetCatalog": "photo.on.rectangle"
        case "interfaceBuilder": "rectangle.on.rectangle"
        case "framework", "library": "building.columns"
        case "plist": "list.bullet.rectangle"
        case "strings": "character.bubble"
        case "script": "terminal"
        case "folder": "folder"
        case "package": "shippingbox"
        case "target": "app"
        default: "doc"
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: glyph) ?? NSImage()
    }
}
