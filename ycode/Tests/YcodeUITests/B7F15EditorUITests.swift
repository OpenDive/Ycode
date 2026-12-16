import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore
@testable import YcodeUI

private let ycodeDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// B7-F15-EDITOR on the macOS IDE (`docs/beta7/b7-f15-editor.md`): the
/// overlays over code are opaque (item 1), ⌃1–⌃6 never type (item 5), the
/// ⌃6 filter field is whole (item 5), and Find selects the first match
/// after the insertion point (item 6). Windows stay off every display.
@MainActor
@Suite(.serialized) struct B7F15EditorUITests {
    /// A long line that wraps (line 2): its annotation's box sits on the
    /// first row, over code.
    static let longLine = "    let banner = \"" + String(repeating: "M", count: 260) + "\" + suffix"
    static let file = "struct Shapes {\n\(longLine)\n    var area = 0\n    func total() -> Int { area + area }\n    func twice() -> Int { area * 2 }\n}\n"

    func withWindow(_ body: @MainActor (WorkspaceWindowController, URL) throws -> Void) throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let t = TestDefaults("b7-f15")
        let dir = ycodeDir.appendingPathComponent(".build-ide/b7-f15/\(UUID().uuidString)")
        let p = Preferences(defaults: t.defaults, themesDirectory: dir.appendingPathComponent("Themes"))
        let old = Preferences.shared
        Preferences.shared = p
        defer {
            Preferences.shared = old
            t.remove()
            try? FileManager.default.removeItem(at: dir)
        }
        let src = dir.appendingPathComponent("Pkg/Sources/Demo")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Demo\", targets: [.executableTarget(name: \"Demo\")])\n"
            .write(to: dir.appendingPathComponent("Pkg/Package.swift"), atomically: true, encoding: .utf8)
        try Self.file.write(to: src.appendingPathComponent("Shapes.swift"), atomically: true, encoding: .utf8)
        _ = NSApplication.shared
        let wc = WorkspaceWindowController(session: WorkspaceSession(model: try WorkspaceModel(url: dir.appendingPathComponent("Pkg"))),
                                           loadDestinations: false, startLanguageService: false, openFirstFile: false)
        wc.window?.appearance = NSAppearance(named: .darkAqua)
        wc.window?.setFrame(NSRect(x: -9000, y: -9000, width: 1400, height: 880), display: false)
        wc.applyDefaultLayout()
        defer { wc.window?.close() }
        try body(wc, src)
    }

    /// The view drawn into an sRGB bitmap at 2x (its own coordinates).
    static func render(_ v: NSView, _ rect: NSRect) -> NSBitmapImageRep? {
        v.window?.displayIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: rect)?.retagging(with: .sRGB) else { return nil }
        v.cacheDisplay(in: rect, to: rep)
        return rep
    }

    static func rgb(_ c: NSColor) -> (Int, Int, Int, Int) {
        let s = c.usingColorSpace(.sRGB) ?? c
        return (Int((s.redComponent * 255).rounded()), Int((s.greenComponent * 255).rounded()), Int((s.blueComponent * 255).rounded()),
                Int((s.alphaComponent * 255).rounded()))
    }

    /// A colour as this pipeline renders it (a view filled with it, cached
    /// the same way as the views under test).
    static func hex(_ v: UInt32) -> (Int, Int, Int) {
        final class Swatch: NSView {
            var color = NSColor.clear
            override func draw(_ dirtyRect: NSRect) { color.setFill(); bounds.fill() }
        }
        let sw = Swatch(frame: NSRect(x: 0, y: 0, width: 4, height: 4))
        sw.color = NSColor(editorHex: v)
        guard let rep = render(sw, sw.bounds), let c = rep.colorAt(x: 2, y: 2) else { return (-99, -99, -99) }
        let x = rgb(c)
        return (x.0, x.1, x.2)
    }

    static func near(_ a: (Int, Int, Int, Int), _ b: (Int, Int, Int)) -> Bool {
        abs(a.0 - b.0) <= 3 && abs(a.1 - b.1) <= 3 && abs(a.2 - b.2) <= 3
    }

    // MARK: Item 1

    /// An error on a wrapped line: its box is drawn above the text, opaque.
    /// The box's pixels (where the overlay alone draws) are the same in the
    /// whole window, so no code shows through or over it; its left padding
    /// is the band colour exactly.
    @Test func annotationBoxIsOpaqueOverCode() throws {
        try withWindow { wc, src in
            let path = src.appendingPathComponent("Shapes.swift").path
            wc.open(path: path, line: 1)
            let ed = wc.editor
            ed.setIssues([Diagnostic(severity: .error, message: "Cannot find 'suffix' in scope", location: .init(file: path, line: 2, column: 5))])
            wc.window?.layoutIfNeeded()
            let tv = ed.textView
            let overlay = try #require(tv.annotationOverlay)
            #expect(tv.subviews.contains { $0 === overlay })
            let r = try #require(tv.lineRect(2))
            #expect(r.height > Theme.lineHeight * 1.5, "line 2 should wrap: \(r)")
            let row = NSRect(x: 0, y: r.minY, width: tv.bounds.width, height: Theme.lineHeight)
            let alone = try #require(Self.render(overlay, row))
            let whole = try #require(Self.render(tv, row))
            #expect(alone.pixelsWide == whole.pixelsWide)
            let band = Self.hex(EditorAnnotationLook.band(error: true, dark: true))
            var boxPixels = 0, differing = 0, firstBoxX = Int.max
            for y in stride(from: 2, to: alone.pixelsHigh - 2, by: 3) {
                for x in 0..<alone.pixelsWide {
                    guard let a = alone.colorAt(x: x, y: y), a.alphaComponent > 0.99 else { continue }
                    boxPixels += 1
                    firstBoxX = min(firstBoxX, x)
                    if let w = whole.colorAt(x: x, y: y), !Self.near(Self.rgb(w), (Self.rgb(a).0, Self.rgb(a).1, Self.rgb(a).2)) { differing += 1 }
                }
            }
            #expect(boxPixels > 200, "the overlay drew no box")
            #expect(differing == 0, "\(differing) of \(boxPixels) box pixels differ in the window: something draws over the box")
            // The box's left padding: the band colour, opaque, over code.
            let pad = firstBoxX + 2
            if let c = whole.colorAt(x: pad, y: whole.pixelsHigh / 2) {
                #expect(Self.near(Self.rgb(c), band) && Self.rgb(c).3 == 255, "\(Self.rgb(c)) vs \(band)")
            }
            // Under the box there is code: the same spot without the issue is not the band.
            ed.setIssues([])
            let bare = try #require(Self.render(tv, row))
            var codeUnder = false
            for x in firstBoxX..<min(bare.pixelsWide, firstBoxX + 400) {
                if let c = bare.colorAt(x: x, y: bare.pixelsHigh / 2), !Self.near(Self.rgb(c), band),
                   !Self.near(Self.rgb(c), (Self.rgb(Theme.backgroundColor).0, Self.rgb(Theme.backgroundColor).1, Self.rgb(Theme.backgroundColor).2)) {
                    codeUnder = true
                    break
                }
            }
            #expect(codeUnder, "the test needs code under the box")
        }
    }

    /// Quick Help's popover body (a module's, and a symbol's that scrolls)
    /// is opaque: Quick Help's body colour, alpha 1, in both appearances.
    @Test func quickHelpPopoverBodyIsOpaque() throws {
        _ = NSApplication.shared
        var module = ModuleQuickHelp.document(article: "# ``Geometry``\n\nShapes and sizes.\n\n## Overview\n\nCircles and squares.\n")
        module.isModule = true
        let long = QuickHelpDocument(hover: "```swift\nfunc f()\n```\n" + (1...80).map { "Paragraph \($0)." }.joined(separator: "\n\n"))
        for dark in [true, false] {
            for doc in [module, long] {
                let vc = QuickHelpPopover.content(doc)
                let v = vc.view
                v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let rep = try #require(Self.render(v, v.bounds))
                let body = Self.hex(PopoverMaterial.quickHelpBody(dark: dark))
                // A corner, clear of the text.
                for (x, y) in [(2, 2), (rep.pixelsWide - 3, 2), (2, rep.pixelsHigh - 3)] {
                    let c = try #require(rep.colorAt(x: x, y: y))
                    #expect(Self.rgb(c).3 == 255 && Self.near(Self.rgb(c), body), "dark \(dark) module \(doc.isModule) at \(x),\(y): \(Self.rgb(c))")
                }
            }
        }
    }

    /// The sticky header fills with the editor's background at full
    /// opacity, whatever alpha the theme's colour has.
    @Test func stickyHeaderFillIsOpaque() {
        #expect(Self.rgb(EditorVeil.opaqueFill).3 == 255)
        #expect(Self.rgb(EditorVeil.fill).3 < 255, "the bars' veil stays translucent")
    }

    // MARK: Item 5

    @Test func jumpBarKeysComeFromTheMenuBar() {
        #expect(JumpBarMenuKeys.action(key: "1", modifiers: .control) == "showRelatedItemsMenu:")
        #expect(JumpBarMenuKeys.action(key: "3", modifiers: .control) == "showNextHistoryMenu:")
        #expect(JumpBarMenuKeys.action(key: "6", modifiers: .control) == "showDocumentItemsMenu:")
        #expect(JumpBarMenuKeys.action(key: "3", modifiers: []) == nil)
        #expect(JumpBarMenuKeys.action(key: "3", modifiers: [.control, .shift]) == nil)
        #expect(JumpBarMenuKeys.action(key: "7", modifiers: .control) == nil)
    }

    /// ⌃1–⌃6 reaching the text view (their menu item disabled: ⌃3 with no
    /// forward history) never type their digit.
    @Test func controlDigitsNeverType() throws {
        try withWindow { wc, src in
            wc.open(path: src.appendingPathComponent("Shapes.swift").path, line: 3)
            JumpBarMenuTesting.suppressPopUp = true
            defer { JumpBarMenuTesting.suppressPopUp = false }
            let ed = wc.editor
            wc.window?.makeFirstResponder(ed.textView)
            let before = ed.text
            for d in 1...6 {
                let codes: [Int: UInt16] = [1: 18, 2: 19, 3: 20, 4: 21, 5: 23, 6: 22]
                let e = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0,
                                                      windowNumber: wc.window?.windowNumber ?? 0, context: nil, characters: "\(d)",
                                                      charactersIgnoringModifiers: "\(d)", isARepeat: false, keyCode: codes[d]!))
                ed.textView.keyDown(with: e)
                #expect(ed.text == before, "⌃\(d) typed")
            }
            // A plain digit still types.
            let e = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: wc.window?.windowNumber ?? 0, context: nil, characters: "3",
                                                  charactersIgnoringModifiers: "3", isARepeat: false, keyCode: 20))
            ed.textView.keyDown(with: e)
            #expect(ed.text != before)
        }
    }

    /// ⌃6's filter field is whole once shown: inside its 30-point row,
    /// 22 points high, the row told to the open menu.
    @Test func documentItemsFilterFieldIsWhole() throws {
        try withWindow { wc, src in
            wc.open(path: src.appendingPathComponent("Shapes.swift").path, line: 3)
            JumpBarMenuTesting.suppressPopUp = true
            defer { JumpBarMenuTesting.suppressPopUp = false }
            #expect(NSApp.sendAction(#selector(WorkspaceWindowController.showDocumentItemsMenu(_:)), to: wc, from: nil))
            let m = try #require(wc.documentItemsFilterMenu)
            m.field.stringValue = "tw"
            m.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: m.field))
            #expect(m.isFieldRowShown)
            let f = m.fieldFrameInRow
            #expect(f.minY >= 0 && f.maxY <= m.fieldRow.bounds.height && f.height == 22, "\(f) in \(m.fieldRow.bounds)")
            #expect(f.minX >= 0 && f.maxX <= m.fieldRow.bounds.width)
            #expect(m.menu.items[0].view?.frame.height == CGFloat(JumpBarSegmentMenus.filterFieldRowHeight))
        }
    }

    // MARK: Item 6

    /// Typing a query selects the first match at or after the insertion
    /// point, scrolls to it, and highlights every match; the line number
    /// follows.
    @Test func findSelectsTheFirstMatchAfterTheInsertionPoint() throws {
        try withWindow { wc, src in
            wc.open(path: src.appendingPathComponent("Shapes.swift").path, line: 1)
            let ed = wc.editor
            let ns = ed.text as NSString
            // The insertion point on line 4 ("func total"): the first "area"
            // after it is on line 4, not line 3's.
            let caret = ns.range(of: "func total").location
            ed.textView.setSelectedRange(NSRange(location: caret, length: 0))
            #expect(ed.performFind(tag: 1) && ed.isShowingFindBar)
            ed.setFind("area")
            #expect(ed.find.matches.count == 4)
            #expect(ed.textView.findMatches.count == 4)
            let sel = ed.textView.selectedRange()
            #expect(ns.substring(with: sel) == "area")
            #expect(sel.location > caret && sel.location == ns.range(of: "area", range: NSRange(location: caret, length: ns.length - caret)).location)
            #expect(ed.textView.currentFindMatch == sel)
            #expect(ed.textView.lineIndex.line(at: sel.location) == 4)
            let shown = try #require(ed.textView.segmentRects(sel).first)
            #expect(ed.textView.visibleRect.intersects(shown))
        }
    }
}
