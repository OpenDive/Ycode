import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
import YcodeProject
@testable import YcodeUI

/// B7-F15-CAPLIB (beta 7 fix round, second pass) on the macOS IDE: the
/// capability library as a panel over the workspace window, its filter
/// field, the first row selected with the rounded fill (not the system's
/// blue highlight), glyphs that are not tinted blue, the detail pane (a
/// centred bold title over a left-aligned description of its own), and
/// adding any row, the first included. The Linux half is
/// `B7F15CapLibShellTests` and the `YCODE_IDE_B7F15CAPLIB` walk. Windows
/// are ordered in only under the offscreen guard.
@MainActor
@Suite(.serialized) struct B7F15CapLibUITests {
    static let ycode = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let shots = ycode.appendingPathComponent(".build-ide/b7f15-caplib-shots")

    /// A macOS app's project editor (the Hello fixture) on Signing &
    /// Capabilities, in a window under the offscreen guard.
    func hostedMacEditor() throws -> (NSWindow, ProjectEditorController, URL) {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7f15-caplib-\(UUID().uuidString)")
        let proj = dir.appendingPathComponent("Hello.xcodeproj")
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        let src = Self.ycode.appendingPathComponent("Tests/YcodeProjectTests/Fixtures/Hello.xcodeproj/project.pbxproj")
        try FileManager.default.copyItem(at: src, to: proj.appendingPathComponent("project.pbxproj"))
        let text = try String(contentsOf: proj.appendingPathComponent("project.pbxproj"), encoding: .utf8)
        let pe = ProjectEditorController(model: ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: proj))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720), styleMask: [.titled, .closable, .resizable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentViewController = pe
        w.orderFront(nil)
        pe.select(target: "Hello", tab: .signing)
        return (w, pe, dir)
    }

    func panel(_ w: NSWindow) -> CapabilityLibraryPanel? {
        w.childWindows?.compactMap { $0 as? CapabilityLibraryPanel }.first { $0.isVisible }
    }

    func shot(_ view: NSView, _ name: String, dark: Bool) -> NSBitmapImageRep? {
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? FileManager.default.createDirectory(at: Self.shots, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: Self.shots.appendingPathComponent("mac-" + name + ".png"))
        return rep
    }

    /// The library in a borderless window that is never ordered in, at its size.
    func standalone(platforms: Set<String> = ["macOS"], present: Set<String> = []) -> CapabilityLibraryController {
        let lib = CapabilityLibraryController(present: present, platforms: platforms, error: nil)
        CapabilityLibraryController.lastFilter = ""
        lib.filter = ""
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: CapabilityCatalog.panelSize.width, height: CapabilityCatalog.panelSize.height),
                         styleMask: [.borderless], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentViewController = lib
        w.setContentSize(NSSize(width: CapabilityCatalog.panelSize.width, height: CapabilityCatalog.panelSize.height))
        Self.windows.append(w)
        return lib
    }

    nonisolated(unsafe) static var windows: [NSWindow] = []

    // MARK: Item 1: in-window panel

    @Test func theLibraryIsAPanelOverTheWorkspaceWindowWithTheCaretInItsFilter() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let (w, pe, dir) = try hostedMacEditor()
        defer { w.orderOut(nil); try? FileManager.default.removeItem(at: dir) }
        CapabilityLibraryController.lastFilter = ""
        let lib = pe.capabilityLibrary()
        let p = try #require(panel(w), "a panel over the workspace window, not a window of its own")
        #expect(p.parent === w && w.attachedSheet == nil)
        #expect(p.frame.size == NSSize(width: CapabilityCatalog.panelSize.width, height: CapabilityCatalog.panelSize.height))
        // Centred over the window.
        #expect(abs(p.frame.midX - w.frame.midX) <= 1 && abs(p.frame.midY - w.frame.midY) <= 1)
        // Item 2: the caret is in the borderless "Capabilities" field.
        #expect((p.firstResponder as? NSTextView)?.delegate === lib.searchField)
        #expect(lib.searchField.placeholderString == "Capabilities" && !lib.searchField.isBordered)
        if let content = p.contentView { _ = shot(content, "item1-panel-dark", dark: true) }
        // The filter is kept between openings; Escape closes.
        lib.searchField.stringValue = "Sand"
        lib.filter = "Sand"
        p.cancelOperation(nil)
        #expect(panel(w) == nil)
        let again = pe.capabilityLibrary()
        #expect(again.searchField.stringValue == "Sand" && again.items.map(\.name) == ["App Sandbox"])
        panel(w)?.cancelOperation(nil)
        CapabilityLibraryController.lastFilter = ""
    }

    // MARK: Item 2: the filter field

    @Test func typingFiltersAndNoMatchesShowsWhenNothingMatches() throws {
        let lib = standalone()
        #expect(lib.noMatches.isHidden && lib.items.count == CapabilityCatalog.macOSNames.count)
        lib.searchField.stringValue = "zzzz"
        lib.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: lib.searchField))
        #expect(lib.items.isEmpty && !lib.noMatches.isHidden && lib.noMatches.stringValue == "No Matches")
        #expect(lib.selected == nil && lib.detailName.stringValue.isEmpty)
        _ = shot(lib.view, "item2-no-matches", dark: true)
        lib.searchField.stringValue = "Hardened"
        lib.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: lib.searchField))
        #expect(lib.items.map(\.name) == ["Hardened Runtime"] && lib.noMatches.isHidden)
        // Return adds the selected capability.
        var added: [String] = []
        lib.onAdd = { added.append($0.name); return nil }
        let editor = NSTextView()
        #expect(lib.control(lib.searchField, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(added == ["Hardened Runtime"])
        CapabilityLibraryController.lastFilter = ""
    }

    // MARK: Item 3: selection and glyphs

    @Test func theFirstRowIsSelectedWithTheRoundedFillNotTheBlueHighlight() throws {
        let lib = standalone()
        let first = try #require(lib.items.first)
        #expect(lib.selected == first && lib.table.selectedRow == 0)
        let rowView = try #require(lib.table.rowView(atRow: 0, makeIfNecessary: true) as? CapabilityRowView)
        // The row draws as unselected inside (no white text, no tint).
        #expect(rowView.isSelected && rowView.interiorBackgroundStyle == .normal)
        let cell = try #require(lib.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let name = try #require(allViews(cell).compactMap { $0 as? NSTextField }.first)
        #expect(name.textColor != .alternateSelectedControlTextColor && name.textColor != .white)
        // The fill: #2E4661 in dark, inset 10 pt from the list's edge.
        rowView.appearance = NSAppearance(named: .darkAqua)
        #expect(hexValue(try #require(rowView.selectionFill.usingColorSpace(.sRGB))) == 0x2E4661)
        rowView.appearance = NSAppearance(named: .aqua)
        #expect(hexValue(try #require(rowView.selectionFill.usingColorSpace(.sRGB))) == CapabilityCatalog.selectionFill(dark: false))
        rowView.appearance = nil
        // In the image (an offscreen render over a clear backdrop reads a
        // little lighter, hence the tolerance): the first row's band and
        // its left edge.
        let rep = try #require(shot(lib.view, "item3-first-row-dark", dark: true))
        func close(_ c: NSColor, _ v: UInt32) -> Bool { self.close(c, v, tolerance: 24) }
        let scale = CGFloat(rep.pixelsWide) / lib.view.bounds.width
        func color(_ x: Int, _ y: Int) -> NSColor? { rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) }
        let probeX = Int(150 * scale)
        let bandY = try #require((0..<rep.pixelsHigh).first { y in color(probeX, y).map { close($0, 0x2E4661) } ?? false },
                                 "no #2E4661 fill in the list")
        let midY = bandY + Int(10 * scale)
        let inside = try #require(color(probeX, midY))
        #expect(close(inside, 0x2E4661), "fill \(hex(inside))")
        let leftEdge = try #require((0..<probeX).first { x in color(x, midY).map { close($0, 0x2E4661) } ?? false })
        #expect(abs(CGFloat(leftEdge) / scale - CGFloat(CapabilityCatalog.selectionInset)) <= 2, "fill starts at \(CGFloat(leftEdge) / scale)")
        // Only the first row is filled: the next row's band is not.
        let next = try #require(color(probeX, midY + Int(CapabilityCatalog.rowHeight * scale)))
        #expect(!close(next, 0x2E4661))
        // Not the system's selection colour.
        let system = NSColor.selectedContentBackgroundColor.usingColorSpace(.sRGB)
        #expect(system.map { !close(inside, hexValue($0)) } ?? true)
        _ = shot(lib.view, "item3-first-row-light", dark: false)
    }

    @Test func glyphsAreNotTintedBlue() {
        // The badges keep their subject colours; blue is one subject
        // (networking), not most of the list.
        for platform in ["macOS", "iOS"] {
            let items = CapabilityCatalog.library(platforms: [platform])
            let blue = items.filter { isBlue(CapabilityCatalog.badge($0).color) }
            #expect(blue.count * 3 < items.count, "\(platform): \(blue.count) of \(items.count) badges are blue")
        }
        // The badge view draws its own colour and a white glyph, on a
        // selected row as on any other.
        let d = CapabilityCatalog.library(platforms: ["macOS"])[0]
        let badge = CapabilityBadgeView(d, side: CapabilityBadge.rowSide)
        #expect(hexValue(badge.fillColor.usingColorSpace(.sRGB)!) == CapabilityCatalog.badge(d).color)
        #expect(!isBlue(CapabilityCatalog.badge(d).color))
    }

    // MARK: Item 4: the detail pane

    @Test func theDetailPaneHasABoldCentredTitleAndALeftAlignedDescriptionOfItsOwn() throws {
        let lib = standalone()
        for name in ["Account Creation Requires Phone Number", "Camera", "Hardened Runtime"] {
            lib.select(named: name)
            let d = try #require(lib.selected)
            #expect(lib.detailName.stringValue == name)
            #expect(lib.detailName.alignment == .center && lib.detailName.font == .boldSystemFont(ofSize: CapabilityCatalog.detailTitleSize))
            #expect(lib.detailText.alignment == .left)
            #expect(lib.detailText.stringValue == CapabilityCatalog.detailText(d) && !d.summary.isEmpty)
            #expect(lib.detailBadge != nil)
        }
        _ = shot(lib.view, "item4-detail-dark", dark: true)
        // Every listed capability has its own one-sentence description.
        let all = CapabilityCatalog.library(platforms: ["macOS"]) + CapabilityCatalog.library(platforms: ["iOS"])
        var texts: [String: String] = [:]
        for d in all { texts[d.name] = CapabilityCatalog.detailText(d) }
        #expect(Set(texts.values).count == texts.count)
        #expect(texts.values.allSatisfy { $0.hasSuffix(".") && $0.filter { $0 == "." }.count == 1 })
    }

    // MARK: Item 5: every row can be added, the first included

    @Test func theFirstRowAndEveryKnownRowCanBeAdded() throws {
        for platform in ["macOS", "iOS"] {
            let items = CapabilityCatalog.library(platforms: [platform])
            #expect(items.first?.canAdd == true, "\(platform)'s first row")
            let blocked = items.filter { !$0.canAdd }.map(\.name)
            #expect(Set(blocked).isSubset(of: CapabilityCatalog.payloadUnknown), "\(platform): \(blocked)")
        }
        // No two capabilities write the same thing (adding one would show both).
        let payloads = CapabilityCatalog.everything.filter(\.writesSomething)
            .map { ($0.entitlements.map(\.key) + $0.settings.map(\.name)).sorted().joined(separator: ",") }
        #expect(Set(payloads).count == payloads.count)
    }

    @Test func returnAndDoubleClickAddTheFirstRowInTheProject() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let (w, pe, dir) = try hostedMacEditor()
        defer { w.orderOut(nil); try? FileManager.default.removeItem(at: dir) }
        let target = try #require(pe.selectedTarget)
        CapabilityLibraryController.lastFilter = ""
        // Return on open adds the first row (selected on open).
        let lib = pe.capabilityLibrary()
        let first = try #require(lib.items.first)
        #expect(first.name == "Account Creation Requires Phone Number" && lib.selected == first)
        #expect(lib.control(lib.searchField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(panel(w) == nil, "adding closes the library")
        #expect(pe.model.presentCapabilities(target: target, configuration: pe.signingConfiguration).map(\.name).contains(first.name))
        let ents = pe.model.entitlements(target: target, configuration: pe.signingConfiguration).map(\.key)
        #expect(ents.contains("com.apple.developer.authentication-services.account-creation-requires-phone-number"))
        // A double-click on the (new) first addable row; then a privacy capability.
        let again = pe.capabilityLibrary()
        let row = try #require(again.items.firstIndex { $0.name == "Camera" })
        again.table.selectRowIndexes([row], byExtendingSelection: false)
        _ = again.table.target?.perform(again.table.doubleAction, with: again.table)
        #expect(pe.model.presentCapabilities(target: target, configuration: pe.signingConfiguration).map(\.name).contains("Camera"))
        let settings = pe.model.resolve(target: target, configuration: pe.signingConfiguration)?.settings
        #expect(settings?.isAssigned("INFOPLIST_KEY_NSCameraUsageDescription", inLevels: ["target"]) == true)
        // Both now show as sections on the tab.
        #expect(texts(pe.view).contains(first.name) && texts(pe.view).contains("Camera"))
        _ = shot(pe.view, "item5-added-first-row-and-camera", dark: true)
        // Added rows can't be added again.
        let third = pe.capabilityLibrary()
        third.select(named: first.name)
        #expect(!third.addSelectedCapability())
        panel(w)?.cancelOperation(nil)
    }

    // MARK: The recheck's sample project (read from a local path)

    /// `YCODE_B7F15_SAMPLE=<folder with Parity.xcodeproj>`: the sample is
    /// copied to a temporary folder; on its macOS app target the first row
    /// adds and the library closes. Skipped without the variable.
    @Test func theSampleProjectsFirstRowAdds() throws {
        guard let sample = ProcessInfo.processInfo.environment["YCODE_B7F15_SAMPLE"] else { return }
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7f15-sample-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: sample), to: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        let proj = dir.appendingPathComponent("Parity.xcodeproj")
        let text = try String(contentsOf: proj.appendingPathComponent("project.pbxproj"), encoding: .utf8)
        let pe = ProjectEditorController(model: ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: proj))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentViewController = pe
        w.orderFront(nil)
        defer { w.orderOut(nil) }
        pe.select(target: "Parity", tab: .signing)
        CapabilityLibraryController.lastFilter = ""
        let lib = pe.capabilityLibrary()
        #expect(panel(w) != nil)
        let first = try #require(lib.items.first)
        #expect(lib.selected == first && first.canAdd, "\(first.name)")
        #expect(lib.addSelectedCapability() && panel(w) == nil)
        #expect(pe.model.presentCapabilities(target: "Parity", configuration: pe.signingConfiguration).map(\.name).contains(first.name))
        _ = shot(pe.view, "sample-parity-first-row-added", dark: true)
    }

    // MARK: Helpers

    func allViews(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(allViews) }
    func texts(_ v: NSView) -> [String] { allViews(v).compactMap { ($0 as? NSTextField)?.stringValue } }

    func hexValue(_ c: NSColor) -> UInt32 {
        UInt32((c.redComponent * 255).rounded()) << 16 | UInt32((c.greenComponent * 255).rounded()) << 8 | UInt32((c.blueComponent * 255).rounded())
    }
    func hex(_ c: NSColor) -> String { String(format: "#%06X", hexValue(c)) }
    func close(_ c: NSColor, _ v: UInt32, tolerance: Int = 12) -> Bool {
        let h = hexValue(c)
        return [16, 8, 0].allSatisfy { abs(Int((h >> $0) & 0xFF) - Int((v >> $0) & 0xFF)) <= tolerance }
    }
    /// A hue between cyan-blue and indigo, saturated.
    func isBlue(_ v: UInt32) -> Bool {
        let c = NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        return c.saturationComponent > 0.35 && (0.53...0.72).contains(c.hueComponent)
    }
}
