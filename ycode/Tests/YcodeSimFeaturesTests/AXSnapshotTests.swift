import Foundation
import Testing
@testable import YcodeSimFeatures

// The screen-as-text contract (docs/beta7/b7-simagent.md): JSON, references,
// queries, conditions, text, and the driver against a fake device.

private func settingsScreen(searchValue: String? = nil, generalID: String = "0x10", extraRow: Bool = false,
                            focusedSearch: Bool = false, pid: Int = 412) -> AXSnapshot {
    var rows: [AXElement] = [
        AXElement(guestID: generalID, role: .cell, label: "General", frame: AXFrame(x: 0, y: 300, width: 402, height: 52),
                  traits: [.button], className: "PSTableCell", actions: ["activate"]),
        AXElement(guestID: "0x11", role: .cell, label: "Accessibility", frame: AXFrame(x: 0, y: 352, width: 402, height: 52),
                  traits: [.button], className: "PSTableCell"),
        AXElement(guestID: "0x12", role: .cell, label: "Privacy & Security", frame: AXFrame(x: 0, y: 1200, width: 402, height: 52),
                  traits: [.button], onScreen: false, className: "PSTableCell"),
    ]
    if extraRow {
        rows.insert(AXElement(guestID: "0x13", role: .cell, label: "Wi-Fi", frame: AXFrame(x: 0, y: 248, width: 402, height: 52),
                              traits: [.button], className: "PSTableCell"), at: 0)
    }
    let search = AXElement(guestID: "0x20", role: .searchField, label: "Search", value: searchValue, placeholder: "Search",
                           frame: AXFrame(x: 16, y: 140, width: 370, height: 36), traits: [.searchField], focused: focusedSearch,
                           className: "UISearchTextField")
    let table = AXElement(guestID: "0x30", role: .table, frame: AXFrame(x: 0, y: 180, width: 402, height: 694),
                          isAccessibilityElement: false, className: "UITableView", children: rows)
    let window = AXElement(guestID: "0x01", role: .window, frame: AXFrame(x: 0, y: 0, width: 402, height: 874),
                           isAccessibilityElement: false, className: "UIWindow",
                           children: [AXElement(guestID: "0x02", role: .header, label: "Settings",
                                                frame: AXFrame(x: 16, y: 96, width: 200, height: 41), traits: [.header]),
                                      search, table])
    return AXSnapshot(app: AXApp(bundleID: "com.apple.Preferences", name: "Settings", pid: pid, state: "active"),
                      screen: AXScreen(width: 402, height: 874, scale: 3, orientation: "portrait"), elements: [window],
                      keyboardShown: focusedSearch)
}

@Suite struct AXSnapshotModelTests {
    @Test func referencesParseAndPrint() {
        #expect(AXRef("@e12")?.number == 12)
        #expect(AXRef("e3")?.number == 3)
        #expect(AXRef("7")?.description == "@e7")
        #expect(AXRef("@x1") == nil)
        #expect(AXRef("@e0") == nil)
    }

    @Test func jsonRoundTripIsStableAndLeavesDefaultsOut() throws {
        var s = settingsScreen()
        AXReferenceTable().assign(&s)
        let json = s.jsonString()
        let back = try AXSnapshot.decode(Data(json.utf8))
        #expect(back == s)
        #expect(back.jsonString() == json)
        // Defaults are absent; refs are strings.
        #expect(!json.contains("\"enabled\""))
        #expect(json.contains("\"ref\":\"@e1\""))
        #expect(json.contains("\"onScreen\":false"))
        #expect(json.contains("\"element\":false"))
    }

    @Test func referencesSurviveScrollingAndTypingButNotChange() {
        let table = AXReferenceTable()
        var a = settingsScreen()
        table.assign(&a)
        let general = AXQuery(label: "General").first(in: a)!.ref!
        let search = AXQuery(role: .searchField).first(in: a)!.ref!
        // Same objects, a value typed and rows moved: same references.
        var b = settingsScreen(searchValue: "wifi", extraRow: true, focusedSearch: true)
        table.assign(&b)
        #expect(AXQuery(label: "General").first(in: b)?.ref == general)
        #expect(AXQuery(role: .searchField).first(in: b)?.ref == search)
        #expect(b.focused == search)
        let wifi = AXQuery(label: "Wi-Fi").first(in: b)!.ref!
        #expect(wifi.number > general.number)
        // A new object in the same place keeps the reference (containers that rebuild elements)…
        var c = settingsScreen(generalID: "0x99")
        table.assign(&c)
        #expect(AXQuery(label: "General").first(in: c)?.ref == general)
        // …but a changed label is a new element.
        var d = settingsScreen()
        d.elements[0].children[2].children[0].label = "General Settings"
        table.assign(&d)
        #expect(AXQuery(label: "General Settings").first(in: d)!.ref != general)
        // A new process starts afresh, and never reuses old numbers.
        var e = settingsScreen(pid: 999)
        table.assign(&e)
        #expect(AXQuery(label: "General").first(in: e)!.ref!.number > general.number)
    }

    @Test func queriesMatchCaseAndDiacriticsInsensitively() {
        var s = settingsScreen()
        AXReferenceTable().assign(&s)
        #expect(AXQuery(label: "general").first(in: s)?.label == "General")
        #expect(AXQuery(labelContains: "PRIV", onScreenOnly: false).first(in: s)?.label == "Privacy & Security")
        #expect(AXQuery(labelContains: "PRIV").all(in: s).isEmpty)   // off screen
        #expect(AXQuery(role: .cell).all(in: s).count == 2)
        #expect(AXQuery(role: .cell, index: 1).first(in: s)?.label == "Accessibility")
        #expect(AXQuery(pattern: "^acc").first(in: s)?.label == "Accessibility")
        #expect(AXQuery(traits: [.header]).first(in: s)?.label == "Settings")
    }

    @Test func aNegativeIndexFindsNothing() {
        var s = settingsScreen()
        AXReferenceTable().assign(&s)
        let picked = AXQuery(role: .cell, index: -1).first(in: s)
        #expect(picked == nil)
        #expect(!AXCondition(.exists, AXQuery(role: .cell, index: -1)).evaluate(s).ok)
    }

    @Test func conditionsExplainThemselves() {
        var s = settingsScreen(searchValue: "Wi-Fi")
        AXReferenceTable().assign(&s)
        #expect(AXCondition(.exists, AXQuery(label: "General")).evaluate(s).ok)
        #expect(!AXCondition(.gone, AXQuery(label: "General")).evaluate(s).ok)
        #expect(AXCondition(.text, AXQuery(role: .searchField), text: "wi-?fi").evaluate(s).ok)
        #expect(AXCondition(.text, AXQuery(role: .searchField), text: "Wi-Fi", exact: true).evaluate(s).ok)
        #expect(AXCondition(.count, AXQuery(role: .cell), count: 2).evaluate(s).ok)
        let miss = AXCondition(.exists, AXQuery(label: "Bluetooth")).evaluate(s)
        #expect(!miss.ok && miss.detail.contains("no element matches"))
    }

    @Test func hitTestFindsTheDeepestElement() {
        var s = settingsScreen()
        AXReferenceTable().assign(&s)
        #expect(s.hitTest(x: 100, y: 320)?.label == "General")
        #expect(s.hitTest(x: 100, y: 150)?.role == .searchField)
        #expect(s.hitTest(x: 100, y: 10)?.role == .window)
    }

    @Test func textFormIsOneLinePerElement() {
        var s = settingsScreen(focusedSearch: true)
        AXReferenceTable().assign(&s)
        s.notes = [AXSnapshot.scopeNote]
        let text = AXText.render(s)
        #expect(text.hasPrefix("Settings (com.apple.Preferences, pid 412) · 402x874 pt · 7 elements · keyboard shown · focus @e3"))
        #expect(text.contains("\n  @e3 searchField \"Search\" placeholder=\"Search\" [focused] @16,140 370x36"))
        #expect(text.contains("\n    @e5 cell \"General\" [button] @0,300 402x52"))
        #expect(text.contains("(1 element off screen not shown)"))
        #expect(text.hasSuffix("Note: " + AXSnapshot.scopeNote))
        #expect(!text.contains("Privacy"))
        #expect(AXText.render(s, options: { var o = AXText.Options(); o.offScreen = true; return o }()).contains("[button, offscreen]"))
    }

    @Test func actionsRoundTripThroughJSON() throws {
        let actions: [AXAction] = [
            .snapshot,
            .tap(.ref(AXRef(3)), count: 1),
            .tap(.point(x: 10, y: 20), count: 2),
            .longPress(.element(AXQuery(label: "General")), seconds: 1.5),
            .type("wifi", into: .element(AXQuery(role: .searchField)), replace: true, submit: false),
            .swipe(from: .point(x: 200, y: 600), to: .point(x: 200, y: 300), seconds: 0.3),
            .scroll(.down, in: nil, pages: 0.6),
            .scrollTo(AXQuery(label: "Privacy & Security"), direction: .down, maxSwipes: 5),
            .press(.home, seconds: 0.1),
            .perform("increment", on: AXQuery(identifier: "volume")),
            .wait(AXCondition(.text, AXQuery(role: .searchField), text: "wifi"), timeout: 5),
            .expect(AXCondition(.gone, AXQuery(label: "Spinner"))),
        ]
        for a in actions {
            let back = try AXAction.decode(try a.jsonData())
            #expect(back == a)
        }
        let decoded = try AXAction.decode(Data(#"{"op":"tap","target":{"query":{"ref":"@e9"}}}"#.utf8))
        #expect(decoded == .tap(.ref(AXRef(9)), count: 1))
    }

    @Test func channelFramesRoundTrip() throws {
        var buffer = AXAgentChannel.frame(["id": 1, "op": "snapshot"])! + AXAgentChannel.frame(["event": "hello", "pid": 4])!
        buffer += [0, 0]   // a partial next frame stays
        let frames = try AXAgentChannel.takeFrames(&buffer)
        #expect(frames.count == 2)
        #expect(frames[0]["op"] as? String == "snapshot")
        #expect(buffer == [0, 0])
        var huge: [UInt8] = [0x7F, 0, 0, 0]
        #expect(throws: AXAgentChannel.ChannelError.self) { try AXAgentChannel.takeFrames(&huge) }
    }

    @Test func keysCoverUSText() {
        #expect(AXKeys.usage(for: "a")! == (0x04, false))
        #expect(AXKeys.usage(for: "W")! == (0x1A, true))
        #expect(AXKeys.usage(for: "-")! == (0x2D, false))
        #expect(AXKeys.usage(for: "é") == nil)
    }
}

// MARK: - The driver against a fake device

/// A device whose screen changes when something is tapped or typed.
private final class FakeDevice: AXDeviceBackend {
    var screens: [AXSnapshot]
    var index = 0
    var clock = 0.0
    var touches: [[AXTouchStep]] = []
    var keys: [(UInt16, Bool)] = []
    var inserted = ""
    var buttons: [(AXButton, Bool)] = []
    var performed: [(String, String)] = []
    var typedText = ""
    /// What a touch at a point does (advance to a screen).
    var onTouch: ((Double, Double) -> Void)?
    /// A screen change that shows from a time on (content still moving).
    var pending: (index: Int, at: Double)?

    init(_ screens: [AXSnapshot]) { self.screens = screens }

    func rawSnapshot(timeout: Double) throws -> AXSnapshot {
        clock += 0.05
        if let p = pending, clock >= p.at { index = p.index; pending = nil }
        var s = screens[index]
        if !typedText.isEmpty {
            s.elements[0].children[1].value = typedText
        }
        return s
    }
    func touch(_ steps: [AXTouchStep]) throws {
        touches.append(steps)
        clock += steps.reduce(0) { $0 + $1.delay }
        if let first = steps.first { onTouch?(first.x, first.y) }
    }
    func key(usage: UInt16, down: Bool) throws {
        keys.append((usage, down))
        guard down else { return }
        if (0x04...0x1D).contains(usage) { typedText.append(Character(UnicodeScalar(UInt8(usage - 0x04 + 0x61)))) }
        if usage == 0x2C { typedText.append(" ") }
    }
    func button(_ button: AXButton, down: Bool) throws { buttons.append((button, down)) }
    func perform(_ action: String, guestID: String) throws { performed.append((action, guestID)) }
    func insertText(_ text: String) throws { inserted += text; typedText += text }
    func sleep(_ seconds: Double) { clock += seconds }
    func now() -> Double { clock }
}

@Suite struct AXDriverTests {
    @Test func tapByReferenceTouchesTheCentreAndReturnsTheNextScreen() throws {
        let device = FakeDevice([settingsScreen(), settingsScreen(extraRow: true)])
        device.onTouch = { _, y in if y > 290 { device.index = 1 } }
        let driver = AXDriver(backend: device, device: "test")
        let first = try driver.snapshot()
        let general = AXQuery(label: "General").first(in: first)!.ref!
        let r = driver.run(.tap(.ref(general), count: 1))
        #expect(r.ok, "\(r.message)")
        #expect(device.touches.count == 1)
        #expect(device.touches[0].first == AXTouchStep(x: 201, y: 326, phase: .began))
        #expect(device.touches[0].last?.phase == .ended)
        #expect(r.snapshot?.device == "test")
        #expect(r.snapshot.map { !AXQuery(label: "Wi-Fi").all(in: $0).isEmpty } == true)
        #expect(r.message.contains("tapped \(general) cell \"General\""))
        #expect(r.timings["settle"] != nil && r.timings["input"] != nil)
    }

    @Test func staleAndOffScreenTargetsAreExplained() {
        let device = FakeDevice([settingsScreen()])
        let driver = AXDriver(backend: device)
        let r = driver.run(.tap(.ref(AXRef(99)), count: 1))
        #expect(!r.ok && r.message.contains("@e99 is not on the screen any more"))
        let off = driver.run(.tap(.element(AXQuery(label: "Privacy & Security")), count: 1))
        #expect(!off.ok && off.message.contains("off the screen"), "\(off.message)")
        #expect(device.touches.isEmpty)
    }

    @Test func typeFocusesTheFieldThenTypesKeysAndTheRestByInsertion() throws {
        let device = FakeDevice([settingsScreen(), settingsScreen(focusedSearch: true)])
        device.onTouch = { _, y in if y < 180 { device.index = 1 } }
        let driver = AXDriver(backend: device)
        let r = driver.run(.type("wifi é", into: .element(AXQuery(role: .searchField)), replace: false, submit: true))
        #expect(r.ok, "\(r.message)")
        #expect(device.touches.count == 1)
        #expect(device.inserted == "é")
        #expect(device.keys.contains { $0 == (AXKeys.returnKey, true) })
        #expect(r.element?.value == "wifi é")
        let wait = driver.run(.wait(AXCondition(.text, AXQuery(role: .searchField), text: "wifi"), timeout: 1))
        #expect(wait.ok)
        let expect = driver.run(.expect(AXCondition(.text, AXQuery(role: .searchField), text: "bluetooth")))
        #expect(!expect.ok && expect.message.hasPrefix("expectation failed"))
    }

    @Test func waitTimesOutWithTheReason() {
        let device = FakeDevice([settingsScreen()])
        let driver = AXDriver(backend: device)
        let r = driver.run(.wait(AXCondition(.exists, AXQuery(label: "Bluetooth")), timeout: 2))
        #expect(!r.ok && r.message.contains("timed out after 2.0 s"))
        #expect(device.clock >= 2)
    }

    @Test func scrollMovesTheFingerAgainstTheDirectionAwayFromEdges() {
        let screen = AXScreen(width: 402, height: 874)
        let down = AXDriver.scrollPath(.down, around: (201, 437), screen: screen, area: nil, pages: 0.6)
        #expect(down.from.y > down.to.y)
        #expect(down.to.y >= 874 * 0.15 && down.from.y <= 874 * 0.85)
        let left = AXDriver.scrollPath(.left, around: (201, 437), screen: screen, area: nil, pages: 0.6)
        #expect(left.from.x < left.to.x)
    }

    @Test func pressAndPerformGoToTheDevice() {
        let device = FakeDevice([settingsScreen()])
        let driver = AXDriver(backend: device)
        #expect(driver.run(.press(.home, seconds: 0.1)).ok)
        #expect(device.buttons.map(\.1) == [true, false])
        let r = driver.run(.perform("activate", on: AXQuery(label: "General")))
        #expect(r.ok)
        #expect(device.performed.first?.1 == "0x10")
        #expect(!driver.run(.perform("increment", on: AXQuery(label: "General"))).ok)
    }
}

// MARK: - B7-SIMFIX (docs/beta7/b7-simfix.md)

/// A SwiftUI-style form the system runs letterboxed: a 375x667 pt screen
/// with a small switch at its right edge.
private func letterboxedForm() -> AXSnapshot {
    let toggle = AXElement(guestID: "0x40", role: .switch, label: "Show details", value: "0",
                           frame: AXFrame(x: 290, y: 440, width: 51, height: 31), traits: [.button])
    let stepperPlus = AXElement(guestID: "0x41", role: .button, label: "Increment",
                                frame: AXFrame(x: 300, y: 380, width: 47, height: 32), traits: [.button])
    let window = AXElement(guestID: "0x01", role: .window, frame: AXFrame(x: 0, y: 0, width: 375, height: 667),
                           isAccessibilityElement: false, children: [toggle, stepperPlus])
    return AXSnapshot(app: AXApp(bundleID: "com.example.MacroApp", name: "MacroApp", pid: 90, state: "active"),
                      screen: AXScreen(width: 375, height: 667, scale: 3, orientation: "portrait"), elements: [window])
}

/// A list scrolled by `offset` points: rows "Row 0"… 60 pt apart.
private func listScreen(offset: Double) -> AXSnapshot {
    let rows = (0..<20).map { i -> AXElement in
        let y = 100 + Double(i) * 60 - offset
        return AXElement(guestID: "0x\(100 + i)", role: .cell, label: "Row \(i)", frame: AXFrame(x: 0, y: y, width: 402, height: 52),
                         traits: [.button], onScreen: y + 52 > 0 && y < 874)
    }
    let window = AXElement(guestID: "0x01", role: .window, frame: AXFrame(x: 0, y: 0, width: 402, height: 874),
                           isAccessibilityElement: false, children: rows)
    return AXSnapshot(app: AXApp(bundleID: "com.example.List", name: "List", pid: 7, state: "active"),
                      screen: AXScreen(width: 402, height: 874, scale: 3, orientation: "portrait"), elements: [window])
}

@Suite struct AXSimFixTests {
    @Test func aLetterboxedAppIsPlacedOnThePanel() throws {
        let placed = letterboxedForm().placed(onPanelWidth: 466, height: 678)
        #expect(placed.screen.width == 466 && placed.screen.height == 678)
        #expect(placed.screen.appFrame == AXFrame(x: 45.5, y: 5.5, width: 375, height: 667))
        let toggle = try #require(AXQuery(label: "Show details").first(in: placed))
        #expect(toggle.frame == AXFrame(x: 335.5, y: 445.5, width: 51, height: 31))
        #expect(placed.elements[0].frame == AXFrame(x: 45.5, y: 5.5, width: 375, height: 667))
        #expect(placed.notes.contains { $0.contains("letterboxed") })
        #expect(AXText.header(placed).contains("app letterboxed 375x667 at 45.5,5.5"))
        // An app that fills the panel, or an unknown panel, is unchanged.
        let full = settingsScreen()
        #expect(full.placed(onPanelWidth: 402, height: 874) == full)
        #expect(full.placed(onPanelWidth: 402.3, height: 874) == full)
        #expect(letterboxedForm().placed(onPanelWidth: 0, height: 0) == letterboxedForm())
        // The screen survives the JSON form (the control socket's reply).
        let back = try JSONDecoder().decode(AXSnapshot.self, from: JSONEncoder().encode(placed))
        #expect(back.screen.appFrame == placed.screen.appFrame)
    }

    @Test func tapsOnALetterboxedAppHitSmallControlsAndAnyPanelPoint() throws {
        let device = FakeDevice([letterboxedForm().placed(onPanelWidth: 466, height: 678)])
        let driver = AXDriver(backend: device)
        let first = try driver.snapshot()
        let toggle = try #require(AXQuery(label: "Show details").first(in: first)?.ref)
        #expect(driver.run(.tap(.ref(toggle), count: 1)).ok)
        #expect(device.touches.last?.first == AXTouchStep(x: 361, y: 461, phase: .began))
        #expect(driver.run(.tap(.element(AXQuery(label: "Increment")), count: 1)).ok)
        #expect(device.touches.last?.first == AXTouchStep(x: 369, y: 401.5, phase: .began))
        // Points past the app's own width but on the panel are taken.
        #expect(driver.run(.tap(.point(x: 440, y: 300), count: 1)).ok)
        let off = driver.run(.tap(.point(x: 470, y: 300), count: 1))
        #expect(!off.ok && off.message.contains("466x678"))
    }

    @Test func scrollToWaitsForContentThatMovesLate() throws {
        // The swipe's content moves only after the first settle has ended:
        // an unchanged first look is not the end.
        let device = FakeDevice([listScreen(offset: 0), listScreen(offset: 400)])
        device.onTouch = { _, _ in device.pending = (1, device.clock + 1.0) }
        let r = AXDriver(backend: device).run(.scrollTo(AXQuery(label: "Row 15"), direction: .down, maxSwipes: 3))
        #expect(r.ok, "\(r.message)")
        #expect(device.touches.count == 1)
        #expect(r.element?.frame.y == 600)
    }

    @Test func scrollToStopsAtTheEndAndReadsFreshBeforeEachSwipe() {
        let device = FakeDevice([listScreen(offset: 0), listScreen(offset: 400), listScreen(offset: 500)])
        device.onTouch = { _, _ in
            // The first swipe moves 400 pt, then 100 more just after its
            // settle has ended (0.9 s with the default timings: momentum);
            // the second swipe is at the end. Compared with that settled
            // screen rather than a fresh one, it would look like a move.
            if device.index == 0 { device.index = 1; device.pending = (2, device.clock + 0.92) }
        }
        let r = AXDriver(backend: device).run(.scrollTo(AXQuery(label: "Row 99"), direction: .down, maxSwipes: 5))
        #expect(!r.ok && r.message.contains("reached the end"), "\(r.message)")
        #expect(device.touches.count == 2)
    }

    @Test func agentLaunchesKeepTheRunsEnvironment() {
        let lib = "/private/var/tmp/ycode/lib/libYcodeUIAgent.dylib"
        #expect(AXAgentChannel.launchEnvironment([], library: lib) == ["DYLD_INSERT_LIBRARIES=" + lib, "NSUnbufferedIO=YES"])
        let run = ["NSUnbufferedIO=YES", "DYLD_INSERT_LIBRARIES=/g/libGauge.dylib:" + lib, "MY_FLAG=1"]
        #expect(AXAgentChannel.launchEnvironment(run, library: lib) == run)
        #expect(AXAgentChannel.launchEnvironment(["DYLD_INSERT_LIBRARIES=/g/libGauge.dylib", "NSUnbufferedIO=NO"], library: lib)
                == ["DYLD_INSERT_LIBRARIES=/g/libGauge.dylib:" + lib, "NSUnbufferedIO=NO"])
    }

    @Test func accessibilityIsTurnedOnWithTheSettingsCommands() {
        let words = AXAgentChannel.accessibilitySettings
        #expect(words.first == ["settings", "write", "com.apple.Accessibility", "ApplicationAccessibilityEnabled", "int:1"])
        #expect(words.last == ["settings", "notify", "com.apple.accessibility.cache.app.ax", "com.apple.accessibility.application.status"])
        #expect(words.allSatisfy { SimSettingsCommand.verbs.contains($0[0]) })
    }
}
