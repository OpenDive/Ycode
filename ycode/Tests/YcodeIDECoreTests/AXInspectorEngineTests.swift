import Foundation
import Testing
#if canImport(ImageIO)
import ImageIO
#endif
import YcodeSimFeatures
@testable import YcodeIDECore

/// The Accessibility Inspector's engine (B7-AXINSPECT): the snapshot model,
/// WCAG contrast, every audit check on fixture snapshots, the settings
/// commands, and the window model over `AXFixtureSource`. No simulator.
@MainActor
@Suite(.serialized) struct AXInspectorEngineTests {
    static func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> AXRect { AXRect(x: x, y: y, width: w, height: h) }

    static func screen(_ children: [AXInspectorElement], scale: Double = 1, contentSize: String? = "large") -> AXInspectorSnapshot {
        AXInspectorSnapshot(info: AXInspectorScreenInfo(appName: "T", bundleID: "t", screenWidth: 400, screenHeight: 800, scale: scale, contentSize: contentSize),
                   root: AXInspectorElement(id: "root", role: "Window", frame: r(0, 0, 400, 800), isAccessibilityElement: false, children: children))
    }

    // MARK: Contrast

    @Test func wcagRatios() {
        #expect(abs(WCAGContrast.ratio(.black, .white) - 21) < 0.01)
        #expect(abs(WCAGContrast.ratio(.white, .white) - 1) < 0.0001)
        // Published reference pairs: #767676 on white is the lightest grey passing 4.5:1.
        #expect(abs(WCAGContrast.ratio(AXColor(hex: "#767676")!, .white) - 4.54) < 0.01)
        #expect(abs(WCAGContrast.ratio(AXColor(hex: "#777777")!, .white) - 4.48) < 0.01)
        // Order doesn't matter.
        #expect(WCAGContrast.ratio(.white, AXColor(hex: "#0000FF")!) == WCAGContrast.ratio(AXColor(hex: "#0000FF")!, .white))
        #expect(AXColor(hex: "#0A84FF")?.hex == "#0A84FF")
        #expect(AXColor(hex: "zz") == nil)
    }

    @Test func dominantColorsPickTextOverBackground() {
        var p = AXPixels(width: 100, height: 40, scale: 1, fill: .white)
        // Glyph ink, plus a thin anti-aliased edge of a mid grey.
        p.fillRect(Self.r(10, 10, 60, 18), AXColor(hex: "#333333")!)
        p.fillRect(Self.r(10, 28, 60, 1), AXColor(hex: "#AAAAAA")!)
        let pair = WCAGContrast.dominantColors(in: p, rect: Self.r(0, 0, 100, 40))
        #expect(pair?.background == .white)
        #expect(pair?.foreground == AXColor(hex: "#333333"))
        // One colour: nothing to measure.
        #expect(WCAGContrast.dominantColors(in: AXPixels(width: 10, height: 10, scale: 1, fill: .white), rect: Self.r(0, 0, 10, 10)) == nil)
        // Outside the picture.
        #expect(WCAGContrast.dominantColors(in: p, rect: Self.r(200, 200, 10, 10)) == nil)
    }

    @Test func contrastCheckUsesTextSize() {
        let grey = AXColor(hex: "#949494")!   // 3.03:1 on white
        let small = AXInspectorElement(id: "s", role: "StaticText", label: "Small", traits: [.staticText], frame: Self.r(0, 0, 100, 20), text: AXTextInfo(fontSize: 15))
        let large = AXInspectorElement(id: "l", role: "StaticText", label: "Large", traits: [.staticText], frame: Self.r(0, 40, 100, 30), text: AXTextInfo(fontSize: 24))
        let bold = AXInspectorElement(id: "b", role: "StaticText", label: "Bold", traits: [.staticText], frame: Self.r(0, 80, 100, 20),
                             text: AXTextInfo(fontSize: 15, isBold: true))
        var p = AXPixels(width: 400, height: 800, scale: 1, fill: .white)
        for e in [small, large, bold] { p.fillRect(Self.r(e.frame.x + 10, e.frame.y + 4, 60, e.frame.height - 8), grey) }
        let issues = AXAuditEngine.run(Self.screen([small, large, bold]), pixels: p, kinds: [.contrast])
        #expect(issues.map(\.elementID) == ["s"])
        let m = issues.first?.contrast
        #expect(m?.required == 4.5 && m?.foreground == grey && m?.background == .white)
        #expect(m.map { abs($0.ratio - 3.03) < 0.02 } == true)
        #expect(issues.first?.title == "Contrast failed (3.03:1)")
        // Without a picture contrast is not checked.
        #expect(AXAuditEngine.run(Self.screen([small]), pixels: nil, kinds: [.contrast]).isEmpty)
    }

    @Test func contrastAtTwiceTheScale() {
        let e = AXInspectorElement(id: "s", role: "StaticText", label: "x", traits: [.staticText], frame: Self.r(10, 10, 50, 20), text: AXTextInfo(fontSize: 13))
        var p = AXPixels(width: 800, height: 1600, scale: 2, fill: .black)
        p.fillRect(Self.r(15, 14, 30, 10), AXColor(hex: "#333333")!)
        let issues = AXAuditEngine.run(Self.screen([e], scale: 2), pixels: p, kinds: [.contrast])
        #expect(issues.count == 1 && issues[0].contrast?.background == .black)
    }

    // MARK: Element description

    @Test func missingAndPoorDescriptions() {
        let elements = [
            AXInspectorElement(id: "img", role: "Image", traits: [.image], frame: Self.r(0, 0, 50, 50)),
            AXInspectorElement(id: "btn", role: "Button", traits: [.button], frame: Self.r(0, 60, 50, 50)),
            AXInspectorElement(id: "file", role: "Button", label: "icon_star", traits: [.button], frame: Self.r(0, 120, 50, 50)),
            AXInspectorElement(id: "png", role: "Image", label: "hero.png", traits: [.image], frame: Self.r(0, 180, 50, 50)),
            AXInspectorElement(id: "typed", role: "Button", label: "Play button", traits: [.button], frame: Self.r(0, 240, 50, 50)),
            AXInspectorElement(id: "ok", role: "Button", label: "Play", traits: [.button], frame: Self.r(0, 300, 50, 50)),
            AXInspectorElement(id: "valueOnly", role: "StaticText", value: "42", traits: [.staticText], frame: Self.r(0, 360, 50, 50)),
            AXInspectorElement(id: "decor", role: "Image", traits: [.image], frame: Self.r(0, 420, 50, 50), isAccessibilityElement: false),
            AXInspectorElement(id: "plain", role: "Other", frame: Self.r(0, 480, 50, 50)),
            AXInspectorElement(id: "offscreen", role: "Button", traits: [.button], frame: Self.r(0, 900, 50, 50)),
        ]
        let issues = AXAuditEngine.run(Self.screen(elements), kinds: [.elementDescription])
        #expect(issues.map(\.elementID) == ["img", "btn", "file", "png", "typed"])
        #expect(issues[0].title == "Image has no description")
        #expect(issues[1].title == "Element has no description")
        #expect(issues[2].title == "Description looks like a file name")
        #expect(issues[4].title == "Description includes the element's type")
        #expect(issues.allSatisfy { !$0.fix.isEmpty && !$0.detail.isEmpty && $0.kind == .elementDescription })
    }

    // MARK: Hit region

    @Test func hitRegionBelowFortyFourPoints() {
        let elements = [
            AXInspectorElement(id: "small", role: "Button", label: "A", traits: [.button], frame: Self.r(0, 0, 30, 30)),
            AXInspectorElement(id: "short", role: "Button", label: "B", traits: [.button], frame: Self.r(0, 50, 200, 43.5)),
            AXInspectorElement(id: "fine", role: "Button", label: "C", traits: [.button], frame: Self.r(0, 100, 44, 44)),
            AXInspectorElement(id: "text", role: "StaticText", label: "D", traits: [.staticText], frame: Self.r(0, 150, 20, 20)),
            AXInspectorElement(id: "key", role: "Key", label: "q", traits: [.keyboardKey], frame: Self.r(0, 200, 30, 40)),
            AXInspectorElement(id: "act", role: "Other", label: "E", frame: Self.r(0, 250, 20, 20), actions: [.activate]),
        ]
        let issues = AXAuditEngine.run(Self.screen(elements), kinds: [.hitRegion])
        #expect(issues.map(\.elementID) == ["small", "short", "act"])
        #expect(issues[0].title == "Hit area is too small (30 \u{00D7} 30 pt)")
        #expect(issues[1].title == "Hit area is too small (200 \u{00D7} 43.5 pt)")
    }

    // MARK: Clipped text and Dynamic Type

    @Test func clippedTextNowAndAtLargerSizes() {
        let elements = [
            AXInspectorElement(id: "cut", role: "StaticText", label: "Long text", traits: [.staticText], frame: Self.r(0, 0, 50, 20), text: AXTextInfo(isTruncated: true)),
            AXInspectorElement(id: "oneLine", role: "StaticText", label: String(repeating: "x", count: 30), traits: [.staticText], frame: Self.r(0, 30, 250, 20),
                      text: AXTextInfo(fontSize: 15, lines: 1)),
            AXInspectorElement(id: "wraps", role: "StaticText", label: String(repeating: "x", count: 30), traits: [.staticText], frame: Self.r(0, 60, 250, 20),
                      text: AXTextInfo(fontSize: 15, lines: 0)),
            AXInspectorElement(id: "short", role: "StaticText", label: "OK", traits: [.staticText], frame: Self.r(0, 90, 250, 20), text: AXTextInfo(fontSize: 15, lines: 1)),
            AXInspectorElement(id: "fixed", role: "StaticText", label: String(repeating: "x", count: 30), traits: [.staticText], frame: Self.r(0, 120, 250, 20),
                      text: AXTextInfo(fontSize: 15, lines: 1, scalesWithDynamicType: false)),
        ]
        let issues = AXAuditEngine.run(Self.screen(elements), kinds: [.clippedText])
        #expect(issues.map(\.elementID) == ["cut", "oneLine"])
        #expect(issues[0].title == "Text is clipped")
        #expect(issues[1].title == "Text may be clipped at larger text sizes")
        // Already at the largest size: 30 × 15 × 0.52 = 234 < 250 fits.
        #expect(AXAuditEngine.run(Self.screen(elements, contentSize: "accessibility-extra-extra-extra-large"), kinds: [.clippedText]).map(\.elementID) == ["cut"])
        let dyn = AXAuditEngine.run(Self.screen(elements), kinds: [.dynamicType])
        #expect(dyn.map(\.elementID) == ["fixed"])
        #expect(AXAuditEngine.bodySize(nil) == 17 && AXAuditEngine.bodySize("accessibility-medium") == 28)
        #expect(AXInspectorConstants.bodySizes.count == ContentSize.allCases.count)
    }

    // MARK: Traits

    @Test func traitChecks() {
        let elements = [
            AXInspectorElement(id: "slider", role: "Slider", label: "Volume", traits: [.adjustable], frame: Self.r(0, 0, 200, 44), actions: [.activate]),
            AXInspectorElement(id: "goodSlider", role: "Slider", label: "Volume", traits: [.adjustable], frame: Self.r(0, 50, 200, 44), actions: [.increment, .decrement]),
            AXInspectorElement(id: "both", role: "Button", label: "Go", traits: [.button, .staticText], frame: Self.r(0, 100, 200, 44)),
            AXInspectorElement(id: "header", role: "Other", traits: [.header], frame: Self.r(0, 150, 200, 44)),
        ]
        #expect(AXAuditEngine.run(Self.screen(elements), kinds: [.traits]).map(\.elementID) == ["slider", "both", "header"])
    }

    // MARK: The sample

    @Test func sampleScreenHasEveryKind() async throws {
        let source = AXFixtureSource()
        let t = AXFixtureSource.target
        let s = try await source.snapshot(of: t)
        let p = await source.screenshot(of: t)
        #expect(p?.width == 786 && p?.height == 1704)
        let issues = AXAuditEngine.run(s, pixels: p)
        let kinds = Set(issues.map(\.kind))
        #expect(kinds == Set(AXAuditKind.allCases))
        let byKind = Dictionary(grouping: issues, by: \.kind).mapValues { $0.map(\.elementID) }
        #expect(byKind[.elementDescription] == ["hero", "favorite", "share", "alerts"])
        #expect(byKind[.hitRegion] == ["favorite", "share"])
        #expect(byKind[.contrast]?.contains("details") == true)
        #expect(byKind[.contrast]?.contains("start") == false)
        #expect(byKind[.clippedText] == ["details"])
        #expect(byKind[.traits] == ["distance"])
        #expect(byKind[.dynamicType] == ["elevation"])
        #expect(byKind[.elementDetection] == ["synced"])
        #expect(issues.first { $0.elementID == "synced" }?.isIgnoredElement == true)
    }

    @Test func snapshotJSONRoundTrip() throws {
        let (s, _) = AXFixtureSource.sample()
        let data = try s.encoded()
        let back = try AXInspectorSnapshot.decode(data)
        #expect(back == s)
        #expect(try back.encoded() == data)
        // Lenient reading: traits in UIKit spelling, unknown traits dropped, defaults.
        let json = #"{"info":{"appName":"A","platform":"iOS","screenWidth":10,"screenHeight":10,"scale":1},"#
            + #""root":{"id":"r","traits":["staticText","Button","bogus"],"actions":["activate","scroll_left","custom:Delete"]}}"#
        let d = try AXInspectorSnapshot.decode(Data(json.utf8))
        #expect(d.root.traits == [.staticText, .button] && d.root.role == "Other" && d.root.isAccessibilityElement)
        #expect(d.root.actions == [.activate, .scrollLeft, .custom("Delete")])
    }

    @Test func hitTestPathAndOrder() {
        let (s, _) = AXFixtureSource.sample()
        #expect(s.hitTest(x: 320, y: 335)?.id == "favorite")
        #expect(s.hitTest(x: 60, y: 790)?.id == "tab-explore")
        // Between elements: the deepest container.
        #expect(s.hitTest(x: 200, y: 700)?.id == "content")
        #expect(s.path(to: "share").map(\.id) == ["app", "window", "content", "share"])
        #expect(s.path(to: "nope").isEmpty)
        #expect(s.navigationOrder.first?.id == "title" && s.navigationOrder.last?.id == "tab-profile")
        #expect(s.navigationOrder.allSatisfy { $0.isAccessibilityElement })
    }

    // MARK: Settings commands

    @Test func settingsCommands() throws {
        #expect(AXInspectorSetting.allCases.count == 10)
        #expect(AXInspectorSetting.reduceMotion.commandWords(on: true) == ["accessibility", "reduce-motion", "on"])
        #expect(AXInspectorSetting.buttonShapes.commandWords(on: false) == ["accessibility", "show-borders", "off"])
        #expect(AXInspectorSetting.grayscale.commandWords(on: true) == ["ui", "color-filter", "grayscale"])
        // §8: the guest keys of these are OPEN, so they have no command.
        for s in [AXInspectorSetting.invertColors, .fullKeyboardAccess, .differentiateWithoutColor, .onOffLabels, .boldText] {
            #expect(s.commandWords(on: true) == nil && !s.isSupportedOnSimulator)
        }
        // Every command parses with the simulator's own grammar.
        for s in AXInspectorSetting.allCases where s.isSupportedOnSimulator {
            for on in [true, false] { _ = try SimSettingsCommand.parse(try #require(s.commandWords(on: on))) }
        }
        for c in ContentSize.allCases { #expect(try SimSettingsCommand.parse(AXTargetSettings.contentSizeWords(c)) == .set(.contentSize(c))) }
        var state = SimSettingsState()
        state.switches[.reduceMotion] = true
        state.colorFilter = .grayscale
        state.contentSize = .accessibilityLarge
        let settings = AXTargetSettings(state: state)
        #expect(settings.isOn(.reduceMotion) && settings.isOn(.grayscale) && !settings.isOn(.boldText))
        #expect(settings.contentSize == .accessibilityLarge)
    }

    // MARK: Audit types, fix suggestions, the report, the calculator

    @Test func auditTypeBits() {
        #expect(AXAuditKind.contrast.xcuiBit == 1 && AXAuditKind.elementDetection.xcuiBit == 2 && AXAuditKind.hitRegion.xcuiBit == 4)
        #expect(AXAuditKind.elementDescription.xcuiBit == 8 && AXAuditKind.dynamicType.xcuiBit == 1 << 16)
        #expect(AXAuditKind.clippedText.xcuiBit == 1 << 17 && AXAuditKind.traits.xcuiBit == 1 << 18)
        #expect(AXAuditKind.kinds(xcuiMask: ~0) == Set(AXAuditKind.allCases))
        #expect(AXAuditKind.kinds(xcuiMask: 1 | 4) == [.contrast, .hitRegion])
        #expect(AXAuditKind.allCases.map(\.title) == ["Element description", "Hit region", "Contrast", "Element detection", "Clipped text", "Traits", "Dynamic Type"])
    }

    @Test func contrastSuggestions() throws {
        let grey = try #require(AXColor(hex: "#A8A8AC"))
        let m = AXContrastMeasure(foreground: grey, background: .white, ratio: WCAGContrast.ratio(grey, .white), required: 4.5)
        let text = AXAuditEngine.contrastSuggestion(m)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.count == 2 && lines[0].hasPrefix("Try text color #") && lines[0].contains(", or background color #"))
        #expect(lines[1] == "Fails for all sizes.")
        // The suggested colour passes, and is the nearest that does.
        let fg = try #require(WCAGContrast.passingColor(moving: grey, against: .white, ratio: 4.5))
        #expect(WCAGContrast.ratio(fg, .white) >= 4.5 && WCAGContrast.ratio(fg, .white) < 4.7)
        #expect(WCAGContrast.passLine(3.2) == "Passes 18pt Regular and 14pt Bold." && WCAGContrast.passLine(7) == "Passes for any size.")
        // White can't be moved to pass against white by going lighter, but darker works.
        #expect(WCAGContrast.passingColor(moving: .white, against: .white, ratio: 4.5) != nil)
    }

    @Test func reportAndCapture() async throws {
        let m = AXInspectorModel(source: AXFixtureSource())
        await m.refreshTargets()
        let run = try #require(await m.runAudit())
        let issue = try #require(run.issues.first { $0.kind == .hitRegion })
        let cap = try #require(m.capture(issue))
        let blue = cap.color(x: Int((issue.frame.x - 1) * cap.scale), y: Int((issue.frame.midY) * cap.scale))
        #expect(blue == AXColor(r: 0, g: 122, b: 255))
        let html = m.reportHTML()
        #expect(html.hasPrefix("<!DOCTYPE html>") && html.contains("<h2>Audit 1") && html.contains("Issue:") && html.contains("Fix Suggestion:"))
        #expect(html.contains("data:image/png;base64,") && html.components(separatedBy: "<tr>").count == run.visibleIssues(showIgnored: false).count + 2)
        let png = AXPNG.encode(AXPixels(width: 2, height: 2, scale: 1, fill: .black))
        #expect(png.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        #expect(AXPNG.crc32(Array("IEND".utf8)) == 0xAE42_6082 && AXPNG.adler32(Array("Wikipedia".utf8)) == 0x11E6_0398)
        // The compressed picture decodes to the same pixels.
        let pic = try #require(m.pixels).fitted(maxWidth: 120)
        let encoded = AXPNG.encode(pic)
        #expect(encoded.count < pic.rgba.count / 4)
        #if canImport(ImageIO)
        let src = try #require(CGImageSourceCreateWithData(encoded as CFData, nil))
        let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        #expect(img.width == pic.width && img.height == pic.height)
        var back = [UInt8](repeating: 0, count: pic.width * pic.height * 4)
        let ctx = try #require(CGContext(data: &back, width: pic.width, height: pic.height, bitsPerComponent: 8, bytesPerRow: pic.width * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: pic.width, height: pic.height))
        #expect(back == pic.rgba)
        #endif
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("axinspect-\(UUID().uuidString).html")
        defer { try? FileManager.default.removeItem(at: url) }
        try m.saveReport(to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == html)
    }

    @Test func calculator() throws {
        var c = AXContrastCalculator(foreground: try #require(AXColor(hex: "#767676")), background: .white, fontSize: 17)
        #expect(c.ratioText == "4.5:1" && c.passes && c.resultLine == "Passes at 17pt Regular" && c.passLine == "Passes for any size.")
        c.foreground = try #require(AXColor(hex: "#949494"))
        #expect(c.ratioText == "3.0:1" && !c.passes && c.resultLine == "Fails at 17pt Regular (needs 4.5:1)")
        c.isBold = true
        #expect(c.passes && c.resultLine == "Passes at 17pt Bold")
        c.swap()
        #expect(c.foreground == .white)
    }

    // MARK: The window model

    @Test func modelInspectsAndNavigates() async {
        let m = AXInspectorModel(source: AXFixtureSource())
        var changes = 0
        m.onChange = { changes += 1 }
        await m.refreshTargets()
        #expect(m.target == AXFixtureSource.target && m.targetTitle == "iPhone 18 Pro \u{2014} Trails")
        #expect(m.processes == ["All processes", "Trails"] && m.collapsedSections == ["Actions", "Element", "Hierarchy", "Notifications"])
        #expect(m.selectedID == "title" && changes > 0)
        #expect(!m.canSelectPrevious && m.canSelectNext)
        m.selectNext()
        #expect(m.selectedID == "hero")
        m.selectPrevious()
        m.selectPrevious()
        #expect(m.selectedID == "title")
        // The pointer: nothing until inspecting.
        m.hover(x: 320, y: 335)
        #expect(m.hoverID == nil)
        #expect(m.click(x: 320, y: 335) == nil)
        m.isInspecting = true
        m.hover(x: 320, y: 335)
        #expect(m.hoverID == "favorite" && m.highlights.map(\.kind) == [.selection, .hover])
        m.pane = .audit
        m.click(x: 350, y: 335)
        #expect(m.selectedID == "share" && m.pane == .inspection && m.hoverID == nil && !m.isInspecting)
        #expect(m.basicRows.map(\.value) == ["share_icon", "Empty string", "Button", "Empty string", "Empty string", "Empty array"])
        #expect(m.breadcrumb.map(\.id) == ["app", "window", "content", "share"])
        #expect(m.treeRows.first?.depth == 0 && m.treeRows.contains { $0.id == "share" && $0.depth == 3 })
        m.select("start")
        #expect(m.elementRows.map(\.title) == AXInspectorConstants.elementRows)
        #expect(m.elementRows.map(\.value) == ["x=20 y=412 w=353 h=50", "x=196.5 y=437", "en", "True", "False", "False", "True"])
        #expect(m.basicRows.last?.value == "Start Hike, Start, Go")
        #expect(m.selected?.spokenDescription == "Start Hike, Button, Starts recording your route.")
        m.toggleSection("Element")
        #expect(m.isOpen("Element"))
        // First, last, and Auto-Interact off: siblings only.
        m.selectLast()
        #expect(m.selectedID == "tab-profile")
        m.selectFirst()
        #expect(m.selectedID == "title")
        m.select("tab-saved")
        m.autoInteract = false
        #expect(m.navigationList.map(\.id) == ["tab-explore", "tab-saved", "tab-profile"])
        m.selectNext()
        m.selectNext()
        #expect(m.selectedID == "tab-profile" && !m.canSelectNext)
        // Speak.
        var spoken: [String] = []
        m.onSpeak = { spoken.append($0) }
        m.speak()
        #expect(spoken == ["Profile, Button"] && m.status == "Profile, Button")
    }

    @Test func modelPerformsActions() async {
        let source = AXFixtureSource()
        let m = AXInspectorModel(source: source)
        await m.refreshTargets()
        m.select("alerts")
        #expect(m.actions == [.activate])
        await m.perform(.activate)
        #expect(m.selected?.value == "1" && m.status.hasPrefix("Activate:"))
        m.select("distance")
        await m.perform(.increment)
        #expect(m.status.contains("doesn't answer Increment") && m.selected?.value == "5 mi")
        m.select("tab-saved")
        await m.perform(.activate)
        #expect(m.snapshot?.element("tab-saved")?.has(.selected) == true && m.snapshot?.element("tab-explore")?.has(.selected) == false)
        #expect(await source.performed == ["activate alerts", "increment distance", "activate tab-saved"])
        #expect(m.notifications.map(\.name).contains("Value Changed"))
    }

    @Test func modelAudits() async {
        let m = AXInspectorModel(source: AXFixtureSource())
        await m.refreshTargets()
        let first = await m.runAudit()
        #expect(first?.name == "Audit 1" && (first?.issues.count ?? 0) >= 10)
        m.auditKinds = [.hitRegion]
        let second = await m.runAudit()
        #expect(second?.name == "Audit 2" && second?.issues.count == 2 && second?.summary == "2 issues: 2 Hit region")
        #expect(m.runs.map(\.number) == [2, 1])
        let issue = second!.issues[0]
        m.pane = .audit
        m.highlight(issue)
        #expect(m.highlights == [AXInspectorModel.Highlight(frame: issue.frame, kind: .issue)])
        m.toggleExplanation(issue)
        m.toggleFix(issue)
        #expect(m.expandedIssues.contains(issue.id) && m.fixShownIssues.contains(issue.id))
        m.showElement(issue)
        #expect(m.pane == .inspection && m.selectedID == issue.elementID)
        // Group by Screen: both audits were of one screen.
        m.grouping = .screen
        #expect(m.resultGroups.map(\.title) == ["Screen 1"] && m.resultGroups.first?.run.number == 2)
        m.grouping = .audit
        #expect(m.resultGroups.map(\.title) == ["Audit 2", "Audit 1"])
        // Ignored elements' issues only on request.
        let all = first!.issues.count
        #expect(m.resultGroups[1].issues.count == all - 1)
        m.showsIgnored = true
        #expect(m.resultGroups[1].issues.count == all)
        m.requestClear()
        #expect(m.isConfirmingClear)
        m.clearAudits()
        #expect(m.runs.isEmpty && !m.isConfirmingClear)
        #expect(m.runs.isEmpty)
        let none = AXAuditRun(number: 1, date: Date(), appName: "x", issues: [], kinds: [])
        #expect(none.summary == AXInspectorConstants.noIssues)
    }

    /// A simulator snapshot (b7-simagent.md §1.1's form) as the inspector's tree.
    @Test func liveSnapshotMapping() throws {
        let json = """
        {"version": 1, "sequence": 7, "device": "U",
         "app": {"bundleID": "com.example.trails", "name": "Trails", "pid": 412, "state": "active"},
         "screen": {"width": 402, "height": 874, "scale": 3, "orientation": "portrait"},
         "focused": "@e4", "keyboardShown": true,
         "elements": [
           {"ref": "@e1", "role": "window", "element": false, "class": "UIWindow",
            "frame": {"x": 0, "y": 0, "width": 402, "height": 874},
            "children": [
              {"ref": "@e4", "role": "searchField", "label": "Search", "placeholder": "Search",
               "traits": ["searchField"], "focused": true, "actions": ["activate"],
               "frame": {"x": 16, "y": 140, "width": 370, "height": 36}},
              {"ref": "@e5", "role": "text", "label": "Trails", "traits": ["staticText", "header"],
               "frame": {"x": 16, "y": 96, "width": 200, "height": 41}},
              {"ref": "@e6", "role": "button", "label": "Delete", "enabled": false, "selected": true,
               "actions": ["activate", "magicTap", "custom:Archive", "scroll"],
               "frame": {"x": 300, "y": 20, "width": 30, "height": 30}}
            ]}
         ],
         "notes": []}
        """
        let live = try JSONDecoder().decode(AXSnapshot.self, from: Data(json.utf8))
        let s = AXInspectorSnapshot(live: live, platform: "iOS", contentSize: "large")
        #expect(s.info.appName == "Trails" && s.info.bundleID == "com.example.trails" && s.info.screenWidth == 402 && s.info.scale == 3)
        #expect(s.root.id == AXInspectorSnapshot.applicationID && s.root.role == "Application" && !s.root.isAccessibilityElement)
        let window = try #require(s.element("@e1"))
        #expect(window.role == "Window" && !window.isAccessibilityElement && window.children.map(\.id) == ["@e4", "@e5", "@e6"])
        let search = try #require(s.element("@e4"))
        #expect(search.role == "SearchField" && search.value == "Search" && search.isFocused && search.has(.searchField) && search.actions == [.activate])
        let title = try #require(s.element("@e5"))
        #expect(title.role == "StaticText" && title.has(.staticText) && title.has(.header))
        let delete = try #require(s.element("@e6"))
        #expect(delete.has(.notEnabled) && delete.has(.selected) && delete.actions == [.activate, .magicTap, .custom("Archive")])
        #expect(delete.liveRef == AXRef(6) && s.root.liveRef == nil)
        #expect(AXInspectorAction.activate.liveAction(on: AXRef(6)) == .perform("activate", on: .ref(AXRef(6))))
        #expect(AXInspectorAction.magicTap.liveAction(on: AXRef(6)) == .perform("magicTap", on: .ref(AXRef(6))))
        #expect(AXInspectorAction.scrollDown.liveAction(on: AXRef(6)) == .scroll(.down, in: .ref(AXRef(6)), pages: 1))
        #expect(AXInspectorElement.liveRole(AXRole("group")) == "Other" && AXInspectorElement.liveRole(.navigationBar) == "NavigationBar")
        #expect(!AXInspectorSnapshot.isBackground(live))
        // The home screen in front: the app is in the background, no elements.
        var back = live
        back.app.state = "background"
        back.elements = []
        #expect(AXInspectorSnapshot.isBackground(back))
        // The audit runs on it: the button is too small and the trait check passes.
        let issues = AXAuditEngine.run(s, kinds: [.hitRegion])
        #expect(issues.contains { $0.elementID == "@e6" && $0.kind == .hitRegion })
        // A cell's row (button and static text) is not a trait conflict; the same pair alone is.
        let row = AXInspectorElement(id: "r", role: "Button", label: "General", traits: [.button, .staticText], frame: AXRect(x: 0, y: 0, width: 300, height: 52))
        #expect(AXAuditEngine.traits(row, inCell: true).isEmpty && !AXAuditEngine.traits(row).isEmpty)
    }

    @Test func modelSettings() async {
        let source = AXFixtureSource()
        let m = AXInspectorModel(source: source)
        #expect(!m.isAvailable(.reduceMotion))
        await m.refreshTargets()
        #expect(m.isAvailable(.reduceMotion) && !m.isAvailable(.boldText) && m.unavailableHelp(.boldText) == AXInspectorConstants.unknownGuestSetting)
        await m.set(.reduceMotion, on: true)
        await m.set(.boldText, on: true)
        await m.set(.grayscale, on: true)
        await m.setContentSize(.accessibilityExtraExtraExtraLarge)
        #expect(m.settings.isOn(.reduceMotion) && !m.settings.isOn(.boldText) && m.settings.isOn(.grayscale))
        #expect(m.settings.contentSize == .accessibilityExtraExtraExtraLarge)
        #expect(m.snapshot?.info.contentSize == "accessibility-extra-extra-extra-large")
        #expect(await source.sent == [["accessibility", "reduce-motion", "on"], ["ui", "color-filter", "grayscale"],
                                      ["ui", "content_size", "accessibility-extra-extra-extra-large"]])
    }

    @Test func modelWithoutSimulators() async {
        let m = AXInspectorModel(source: AXFixtureSource(available: false))
        await m.refreshTargets()
        #expect(m.target == nil && m.snapshot == nil && m.targetTitle == "No target" && m.status == AXInspectorConstants.noTargets)
        #expect(await m.runAudit() == nil)
        #expect(m.basicRows.isEmpty && m.actions.isEmpty && !m.canSelectNext)
    }
}
