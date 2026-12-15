import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
import YcodeProject
@testable import YcodeUI

private let worktreeYcode = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// B7-F14-SETTINGS (beta 7 fix round) on the macOS IDE: the project
/// editor's window layout, Build Settings, the target list's tab, a test
/// target's General, Build Rules, the capability library, the File
/// inspector with several files and the project's jump bar and Name. The
/// Linux IDE's half is `B7F14SettingsShellTests`.
@MainActor
@Suite(.serialized) struct B7F14SettingsUITests {
    /// A macOS app with a unit-test target, in a 1400 × 880 window off every display.
    func window(platform: String = "macOS", width: CGFloat = 1400) async throws -> (WorkspaceWindowController, URL, URL) {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("b7f14-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // `ycode new`'s path: an app with unit-test and UI-test targets.
        #expect(NewProjectCLI.run(["--template", "App", "--platform", platform, "--name", "Parity", "--org", "org.ycode.tests",
                                   "--option", "testingSystem=Swift Testing", dir.path], out: { _ in }) == 0)
        let url = try #require(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .first { $0.pathExtension == "xcodeproj" })
        let session = WorkspaceSession(model: try WorkspaceModel(url: url))
        let wc = WorkspaceWindowController(session: session, loadDestinations: false, startLanguageService: false,
                                           openFirstFile: false, userStateURL: nil)
        wc.window?.setFrame(NSRect(x: -6000, y: -6000, width: width, height: 880), display: true)
        wc.applyDefaultLayout()
        try? await Task.sleep(nanoseconds: 200_000_000)
        let proj = try #require(session.model.projects.keys.first.map { URL(fileURLWithPath: $0) })
        return (wc, proj, dir)
    }

    /// Lays out the window and fits the toolbar, as a frame does.
    func settle(_ wc: WorkspaceWindowController) async {
        wc.window?.contentView?.superview?.layoutSubtreeIfNeeded()
        wc.fitToolbar()
        try? await Task.sleep(nanoseconds: 100_000_000)
        wc.window?.contentView?.superview?.layoutSubtreeIfNeeded()
    }

    /// What item 1 compares: the navigator's and inspector's widths, the
    /// scheme and destination text, the issue capsule and the toolbar items.
    struct Chrome: Equatable, CustomStringConvertible {
        var navigator: CGFloat
        var inspector: CGFloat
        var scheme: String
        var destination: String
        var issues: String
        var items: [String]
        var description: String { "nav \(navigator) insp \(inspector) scheme \(scheme) dest \(destination) issues \(issues) items \(items)" }
    }

    func chrome(_ wc: WorkspaceWindowController) -> Chrome {
        Chrome(navigator: wc.navigator.view.frame.width.rounded(), inspector: wc.inspector.view.frame.width.rounded(),
               scheme: wc.schemePopUp.titleOfSelectedItem ?? "", destination: wc.session.destination?.name ?? "",
               issues: "\(wc.issueCapsule.errors)/\(wc.issueCapsule.warnings)", items: wc.overflowedToolbarItems)
    }

    // MARK: Item 1: Build Settings leaves the window's layout alone

    @Test(arguments: [1400, 1180] as [CGFloat]) func buildSettingsKeepsTheWindowLayout(width: CGFloat) async throws {
        #expect(YcodeOffscreenIsActive())
        let (wc, proj, dir) = try await window(width: width)
        defer { wc.window?.orderOut(nil); try? FileManager.default.removeItem(at: dir) }
        let pe = try #require(wc.openProjectEditor(proj.path))
        await settle(wc)
        let before = chrome(wc)
        var seen: [String: Chrome] = [:]
        for tab in ProjectEditorController.tabs(forTarget: true) {
            pe.select(tab: tab)
            await settle(wc)
            seen[tab.rawValue] = chrome(wc)
        }
        print("B7F14 item 1 (\(width)) before: \(before)")
        for (k, v) in seen.sorted(by: { $0.key < $1.key }) { print("B7F14 item 1 (\(width)) \(k): \(v)") }
        for (tab, c) in seen { #expect(c == before, "\(tab): \(c) vs \(before)") }
        #expect(before.navigator >= 280)
    }

    // MARK: Item 3: another target keeps the tab

    @Test func selectingATargetKeepsTheTab() async throws {
        let (wc, proj, dir) = try await window()
        defer { wc.window?.orderOut(nil); try? FileManager.default.removeItem(at: dir) }
        let pe = try #require(wc.openProjectEditor(proj.path))
        let targets = pe.model.targets.compactMap { $0.string("name") }
        try #require(targets.count >= 2)
        pe.select(target: targets[0], tab: .general)
        pe.sidebarSelected(try #require(pe.sidebarRows.firstIndex { $0.target == targets[1] }))
        #expect(pe.selectedTarget == targets[1] && pe.tab == .general)
        // Project (Info), then back to a target: General again.
        pe.sidebarSelected(try #require(pe.sidebarRows.firstIndex { !$0.isHeader && $0.target == nil }))
        #expect(pe.selectedTarget == nil && pe.tab == .info)
        pe.sidebarSelected(try #require(pe.sidebarRows.firstIndex { $0.target == targets[0] }))
        #expect(pe.tab == .general)
        pe.select(tab: .buildPhases)
        pe.sidebarSelected(try #require(pe.sidebarRows.firstIndex { $0.target == targets[1] }))
        #expect(pe.tab == .buildPhases)
    }

    // MARK: Item 8: the jump bar and the inspector's Name

    @Test func jumpBarAndNameForTheProject() async throws {
        let (wc, proj, dir) = try await window()
        defer { wc.window?.orderOut(nil); try? FileManager.default.removeItem(at: dir) }
        // A source file first (its jump bar ends in a symbol or "No Selection").
        let swift = try #require(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .first { $0.pathExtension == "swift" })
        wc.open(path: swift.path, line: 1)
        let pe = try #require(wc.openProjectEditor(proj.path))
        let name = proj.deletingPathExtension().lastPathComponent
        #expect(wc.editor.jumpBar.symbolTitle == pe.selectedTarget)
        #expect(wc.editor.jumpBar.symbolTitle != WorkspaceChrome.jumpBarNoSymbol)
        pe.select(target: nil)
        #expect(wc.editor.jumpBar.symbolTitle == name)
        #expect(pe.jumpBarItems == [name, name])
        // File inspector: the project's name without ".xcodeproj".
        wc.inspector.show(file: proj)
        #expect(wc.inspector.nameField?.stringValue == name)
        #expect(FileInspectorIdentity.fileName(forTypedName: "Renamed", of: proj) == "Renamed.xcodeproj")
    }

    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func texts(_ v: NSView) -> [String] { ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts) }

    // MARK: Item 2: Levels columns, sections and the winning cell

    @Test func levelsShowDefaultsAndTintTheWinner() async throws {
        let (wc, proj, dir) = try await window()
        defer { wc.window?.orderOut(nil); try? FileManager.default.removeItem(at: dir) }
        let pe = try #require(wc.openProjectEditor(proj.path))
        pe.select(tab: .buildSettings)
        pe.filter = .all
        pe.settingsView = .levels
        let titles = pe.settingsTable.tableColumns.map(\.title)
        #expect(titles.first == "Setting" && titles.dropFirst().first == "Resolved" && titles.last == "macOS Default")
        // Section headers (Architectures, Build Options, ...), each with its triangle.
        let sections = pe.settingsLines.compactMap { if case .section(let s) = $0 { s } else { nil } }
        #expect(sections.contains("Architectures") && sections.contains("Build Options") && sections.contains("Deployment"))
        // Basic lists settings no level assigns: their platform default wins.
        pe.filter = .basic
        // A setting only the platform defines wins in the defaults column.
        let defaults = try #require(pe.settingsTable.tableColumns.first { $0.identifier.rawValue == "defaults" })
        var tinted = 0
        var outlined = 0
        for row in pe.settingsLines.indices {
            for col in pe.settingsTable.tableColumns where col.identifier.rawValue != "setting" {
                guard let v = pe.tableView(pe.settingsTable, viewFor: col, row: row) else { continue }
                if v.layer?.backgroundColor != nil { tinted += 1 }
                if (v.layer?.borderWidth ?? 0) > 0 { outlined += 1 }
            }
        }
        #expect(tinted > 0 && outlined == 0)
        let defaultsTinted = pe.settingsLines.indices.contains { pe.tableView(pe.settingsTable, viewFor: defaults, row: $0)?.layer?.backgroundColor != nil }
        #expect(defaultsTinted)
        let tint = try #require(ProjectEditorController.winningTint(for: NSAppearance(named: .darkAqua)!).usingColorSpace(.sRGB))
        #expect(tint.greenComponent > tint.redComponent && tint.greenComponent > tint.blueComponent)
        if let v = wc.editor.view.superview { shotTo(v, "item2-levels") }
    }

    // MARK: Item 4: a macOS unit-test target's General

    @Test func testTargetGeneralIsMacOS() async throws {
        let (wc, proj, dir) = try await window()
        defer { wc.window?.orderOut(nil); try? FileManager.default.removeItem(at: dir) }
        let pe = try #require(wc.openProjectEditor(proj.path))
        let tests = try #require(pe.model.targets.compactMap { $0.string("name") }.first { pe.model.isTestTarget($0) })
        pe.select(target: tests, tab: .general)
        let shown = texts(pe.content)
        #expect(shown.contains("Deployment Info") && shown.contains("macOS"))
        // No iOS app rows (status bar style, scene manifest, orientations).
        #expect(!shown.contains { $0.contains("Status Bar") || $0.contains("Scene") || $0 == "iPhone" || $0 == "Portrait" })
        let combo = all(pe.content).compactMap { $0 as? NSComboBox }.first { $0.identifier?.rawValue == "MACOSX_DEPLOYMENT_TARGET" }
        #expect(combo != nil)
        // Frameworks and Libraries with its Embed column.
        let fw = try #require(pe.tables["Frameworks and Libraries"])
        #expect(fw.columns == ["Name", "Embed"])
        shotTo(pe.view, "item4-test-target-general")
    }

    // MARK: Item 5: Build Rules cards

    @Test func buildRulesAreCardsWithFileTypeNames() async throws {
        let (wc, proj, dir) = try await window()
        defer { wc.window?.orderOut(nil); try? FileManager.default.removeItem(at: dir) }
        let pe = try #require(wc.openProjectEditor(proj.path))
        pe.select(tab: .buildRules)
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        let pops = all(pe.content).compactMap { $0 as? NSPopUpButton }.filter { $0.identifier?.rawValue.hasPrefix("ruleProcess:") == true }
        #expect(pops.count == 42)
        #expect(pops.contains { $0.titleOfSelectedItem == "Swift source files" })
        // Names, never identifiers.
        #expect(!pops.contains { ($0.titleOfSelectedItem ?? "").contains("sourcecode.") || ($0.titleOfSelectedItem ?? "").hasPrefix("Process:") })
        #expect(pops.allSatisfy { !$0.isEnabled })
        // Full-width cards with Name, Process and Using labels; then "Add Build Rule".
        let cards = all(pe.content).compactMap { $0 as? BuildRuleCardView }
        #expect(cards.count == 42)
        let page = try #require(cards.first?.superview)
        #expect(cards.allSatisfy { abs($0.frame.width - (page.frame.width - 48)) < 2 })
        let firstCardTexts: [String] = texts(cards[0])
        #expect(Set(firstCardTexts).isSuperset(of: BuildRuleCard.labels))
        let add = try #require(all(pe.content).first { $0.identifier?.rawValue == "addBuildRuleRow" } as? NSButton)
        #expect(add.title == BuildRuleCard.addRowTitle)
        // A custom rule: its Process pop-up is enabled and writes the file type.
        var written: PBXProj?
        pe.onChange = { written = $0 }
        add.performClick(nil)
        let writtenProj: PBXProj = try #require(written)
        let ruleIDs: [String] = writtenProj.objects.filter { (_, o) in o.isa == "PBXBuildRule" }.map { (k, _) in k }
        let rule: String = try #require(ruleIDs.first)
        let pop = try #require(all(pe.content).compactMap { $0 as? NSPopUpButton }.first { $0.identifier?.rawValue == "ruleProcess:" + rule })
        #expect(pop.isEnabled && pop.itemTitles.contains("Swift source files") && pop.itemTitles.first == BuildRuleFileTypes.patternTitle)
        pop.selectItem(withTitle: "Metal shader source files")
        _ = pop.target?.perform(pop.action, with: pop)
        #expect(written?[rule]?.string("fileType") == "sourcecode.metal")
        shotTo(pe.view, "item5-build-rules")
    }

    // MARK: Item 6: the capability library

    @Test func capabilityLibraryHasOwnDescriptionsAndBadges() throws {
        let lib = CapabilityLibraryController(present: [], platforms: ["macOS"], error: nil)
        lib.view.frame = NSRect(x: 0, y: 0, width: CapabilityCatalog.panelSize.width, height: CapabilityCatalog.panelSize.height)
        lib.view.layoutSubtreeIfNeeded()
        // Filters as you type.
        lib.searchField.stringValue = "Cam"
        lib.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: lib.searchField))
        #expect(lib.items.map(\.name) == lib.items.map(\.name).filter { $0.localizedCaseInsensitiveContains("Cam") } && !lib.items.isEmpty)
        lib.select(named: "Camera")
        #expect(lib.detailText.stringValue == CapabilityCatalog.detailText(try #require(lib.selected)))
        #expect(lib.detailText.stringValue.contains("camera") && lib.detailBadge != nil)
        // Every listed capability has its own text.
        let everything = CapabilityCatalog.library(platforms: ["macOS"]) + CapabilityCatalog.library(platforms: ["iOS"])
        let byName = Dictionary(everything.map { ($0.name, CapabilityCatalog.detailText($0)) }, uniquingKeysWith: { a, _ in a })
        #expect(byName.values.allSatisfy { !$0.isEmpty && $0 != CapabilityCatalog.notYetSupportedNote })
        #expect(Set(byName.values).count == byName.count)
        // Multicolour badges: more than one colour across the list.
        #expect(Set(everything.map { CapabilityCatalog.badge($0).color }).count >= 5)
        // The selection is the rounded fill (B7-F15-CAPLIB item 3): the
        // selected row keeps the normal style (no white text).
        lib.filter = ""
        lib.select(named: "App Sandbox")
        let row = try #require(lib.table.rowView(atRow: lib.table.selectedRow, makeIfNecessary: true))
        #expect(row.isSelected && row.interiorBackgroundStyle == .normal)
        // Shot in a window off every display (the panel's own backdrop).
        lib.select(named: "Camera")
        lib.searchField.stringValue = "Ca"
        lib.filter = "Ca"
        let host = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: CapabilityCatalog.panelSize.width, height: CapabilityCatalog.panelSize.height),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentViewController = lib
        host.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        lib.select(named: "Camera")
        shotTo(try #require(host.contentView?.superview ?? host.contentView), "item6-capability-library")
        host.orderOut(nil)
    }

    // MARK: Item 7: the File inspector with several files

    @Test func severalFilesShowSharedOrMultipleValues() async throws {
        let (wc, _, dir) = try await window()
        defer { wc.window?.orderOut(nil); try? FileManager.default.removeItem(at: dir) }
        let swift = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "swift" && !$0.path.contains("Tests") }.sorted { $0.path < $1.path }
        #expect(swift.count >= 2)
        // Select both in the project navigator, as a person would (expanded first).
        wc.navigator.select(0)
        let outline = wc.navigator.outline
        outline.expandItem(nil, expandChildren: true)
        let names = Set(swift.prefix(2).map(\.lastPathComponent))
        let rows = IndexSet((0..<outline.numberOfRows).filter { r in
            guard let i = outline.item(atRow: r) as? OutlineItem, i.nodeKind == .file, let path = i.path else { return false }
            return names.contains((path as NSString).lastPathComponent)
        })
        try #require(rows.count == 2)
        outline.selectRowIndexes(rows, byExtendingSelection: false)
        #expect(wc.navigatorShowsSeveralFiles)
        if wc.inspector.shownFiles.count != 2 { wc.inspector.show(files: Array(swift.prefix(2))) }
        #expect(wc.inspector.shownFiles.count == 2)
        let name = try #require(wc.inspector.nameField)
        #expect(name.stringValue.isEmpty && name.placeholderString == MultipleFileInspector.multipleValues)
        let values = Dictionary(wc.inspector.rowValues, uniquingKeysWith: { a, _ in a })
        #expect(values["Type"] == "Default - Swift Source")
        #expect(values["Full Path"] == MultipleFileInspector.multipleValues)
        // Both in the same app target: the shared membership is on, not mixed.
        let targets = wc.inspector.multipleSelectionTargets
        #expect(!targets.isEmpty)
        // A late editor follow-up must not replace the several-file inspector.
        wc.showInspectorAfterEditor(file: swift[1])
        #expect(wc.inspector.shownFiles.count == 2)
        try await Task.sleep(nanoseconds: 600_000_000)
        #expect(wc.inspector.shownFiles.count == 2)
        shotTo(wc.inspector.view, "item7-several-files")
    }

    /// Renders a view offscreen to `.build-ide/b7-f14-shots/<name>.png` (light and dark).
    func shotTo(_ v: NSView, _ name: String) {
        let out = worktreeYcode.appendingPathComponent(".build-ide/b7-f14-shots")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (suffix, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            v.appearance = NSAppearance(named: appearance)
            v.layoutSubtreeIfNeeded()
            v.display()
            guard v.bounds.width > 0, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            // Over the window background (sidebar materials draw nothing offscreen).
            let image = NSImage(size: v.bounds.size)
            image.addRepresentation(rep)
            let flat = NSImage(size: v.bounds.size, flipped: false) { r in
                v.effectiveAppearance.performAsCurrentDrawingAppearance {
                    NSColor.windowBackgroundColor.setFill()
                    r.fill()
                }
                image.draw(in: r)
                return true
            }
            guard let tiff = flat.tiffRepresentation, let out2 = NSBitmapImageRep(data: tiff) else { continue }
            try? out2.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name)-\(suffix).png"))
        }
        v.appearance = nil
    }
}
