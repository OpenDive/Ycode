import Foundation
import OVPlatform
import OVRender
import Testing
#if OPENVIEWS_RENAMED
@testable import OpenViewsCore
@testable import OpenViews
#else
@testable import SwiftUICore
@testable import SwiftUI
#endif

// Beta 7 round 3: toolkit requests from B7-DEBUG — menus that open upward
// (`menuPlacement(.above)`), settable menu row heights (`menuRowHeight`),
// a settable window title (`WindowControls.title`), frames for identifiers
// set on containers, and the debugger's symbols.

/// A bottom bar with a "+" menu (the Debug navigator's).
struct B7BottomBarMenu: View {
    var placement: MenuPlacement = .above
    var atTop = false

    var body: some View {
        VStack(spacing: 0) {
            if !atTop { Spacer() }
            HStack {
                Menu("Add") {
                    Button("Swift Error Breakpoint") {}
                    Button("Exception Breakpoint") {}
                    Button("Symbolic Breakpoint") {}
                }
                .menuPlacement(placement)
                Spacer()
            }
            .frame(height: 28)
            .accessibilityIdentifier("bottom bar")
            if atTop { Spacer() }
        }
    }
}

/// A debug bar's thread pop-ups: a menu and a menu picker with 22-pt rows.
struct B7ThreadMenus: View {
    @State private var thread = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Menu("Threads") {
                Button("Thread 1 Queue: com.apple.main-thread") {}
                Button("Thread 2") {}
                Button("Thread 3") {}
            }
            Picker("Thread", selection: $thread) {
                ForEach(0..<4, id: \.self) { Text("Thread \($0 + 1)").tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            Spacer()
        }
        .padding(40)
        .menuRowHeight(22)
    }
}

/// Counts hover callbacks of a view that a menu command rebuilds (Run
/// re-opening the editor).
@MainActor
final class B7HoverCount {
    var active = 0
}

struct B7RunAndHover: View {
    let count: B7HoverCount
    @State private var running = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu("Product") { Button("Run") { running = true } }
                Spacer()
            }
            .frame(height: 28)
            // A new editor after Run (its identity changes).
            Group {
                if running { Color.gray.id("paused") } else { Color.white.id("idle") }
            }
            .onContinuousHover { phase in if case .active = phase { count.active += 1 } }
        }
    }
}

@MainActor
@Suite("Beta 7: debugger toolkit requests")
struct DebugToolkitTests {
    @Test func aMenuOpensAboveItsButton() throws {
        let h = CommandsHarness(menuBar: false) { B7BottomBarMenu() }
        let button = try #require(h.textFrame("Add"))
        h.click(CGPoint(x: button.midX, y: button.midY), at: 1)
        let p = try #require(h.popups.last)
        let w = try #require(p.platform as? HeadlessWindow)
        let bottom = w.popupOrigin.y + p.size.height
        // The menu's bottom 4 points (the menu gap) above the button's top.
        #expect(abs(bottom - (button.minY - 4)) <= 6, "menu bottom \(bottom), button top \(button.minY)")
        #expect(bottom <= button.minY)
        #expect(abs(w.popupOrigin.x - button.minX) <= 8)
        #expect(h.textFrame("Symbolic Breakpoint", in: p) != nil)
    }

    @Test func withNoRoomAboveTheMenuOpensBelow() throws {
        let h = CommandsHarness(menuBar: false) { B7BottomBarMenu(atTop: true) }
        let button = try #require(h.textFrame("Add"))
        h.click(CGPoint(x: button.midX, y: button.midY), at: 1)
        let p = try #require(h.popups.last)
        let w = try #require(p.platform as? HeadlessWindow)
        #expect(w.popupOrigin.y >= button.maxY, "menu top \(w.popupOrigin.y), button bottom \(button.maxY)")
    }

    @Test func theDefaultStaysBelow() throws {
        let h = CommandsHarness(menuBar: false) { B7BottomBarMenu(placement: .below, atTop: true) }
        let button = try #require(h.textFrame("Add"))
        h.click(CGPoint(x: button.midX, y: button.midY), at: 1)
        let w = try #require(h.popups.last?.platform as? HeadlessWindow)
        #expect(w.popupOrigin.y >= button.maxY)
    }

    @Test func placementPutsTheBottomEdgeAboveTheAnchor() {
        let area = CGRect(x: 0, y: 0, width: 800, height: 600)
        let anchor = CGRect(x: 10, y: 560, width: 30, height: 20)
        let o = PopupPlacement.origin(CGPoint(x: 10, y: 556), size: CGSize(width: 200, height: 90), anchor: anchor, area: area, upward: true)
        #expect(o == CGPoint(x: 10, y: 466))
        // No room above: below, at the same gap.
        let high = CGRect(x: 10, y: 20, width: 30, height: 20)
        let b = PopupPlacement.origin(CGPoint(x: 10, y: 16), size: CGSize(width: 200, height: 90), anchor: high, area: area, upward: true)
        #expect(b == CGPoint(x: 10, y: 44))
    }

    @Test func menuRowsTakeTheSetHeight() throws {
        let h = CommandsHarness(menuBar: false) { B7ThreadMenus() }
        let button = try #require(h.textFrame("Threads"))
        h.click(CGPoint(x: button.midX, y: button.midY), at: 1)
        let p = try #require(h.popups.last)
        #expect(abs(p.size.height - (2 * MenuMetrics.verticalPadding + 3 * 22)) <= 0.5, "menu height \(p.size.height)")
        let r2 = try #require(h.textFrame("Thread 2", in: p)), r3 = try #require(h.textFrame("Thread 3", in: p))
        #expect(abs((r3.midY - r2.midY) - 22) <= 0.5)
    }

    @Test func menuPickerRowsTakeTheSetHeight() throws {
        let h = CommandsHarness(menuBar: false, desktop: true) { B7ThreadMenus() }
        let button = try #require(h.textFrame("Thread 2"))
        h.click(CGPoint(x: button.midX, y: button.midY), at: 1)
        let p = try #require(h.popups.last)
        let w = try #require(p.platform as? HeadlessWindow)
        #expect(abs(p.size.height - (2 * MenuMetrics.verticalPadding + 4 * 22)) <= 0.5, "menu height \(p.size.height)")
        // P-217 with 22-pt rows: the chosen row (Thread 2) on the button.
        let row = try #require(h.textFrame("Thread 2", in: p))
        #expect(abs(w.popupOrigin.y + row.midY - button.midY) <= 1, "row \(w.popupOrigin.y + row.midY) button \(button.midY)")
    }

    @Test func theWindowTitleIsSettable() throws {
        let probe = B7ControlsProbe()
        let h = DecoratedHarness { B7ControlsView(probe: probe) }
        let controls = try #require(probe.controls)
        let first = controls.title
        controls.title = "Hello — Paused"
        h.run(until: 1.0)
        #expect(h.platform.title == "Hello — Paused")
        #expect(controls.title == "Hello — Paused")
        #expect(first != controls.title)
        #expect(h.host.windows.first { !$0.isPopup }?.accessibilityTree().label == "Hello — Paused")
    }

    @Test func identifiersOnContainersGiveTheContainersFrame() throws {
        let h = CommandsHarness(menuBar: false) {
            VStack(spacing: 0) {
                Spacer()
                HStack(spacing: 8) {
                    Text("Filter")
                    Text("Status").accessibilityIdentifier("status")
                    Spacer()
                }
                .frame(height: 28)
                .accessibilityIdentifier("debug bar")
                Button("Continue") {}.accessibilityIdentifier("continue")
            }
        }
        h.run(until: 1)
        let frames = OpenViewsAutomation.identifiedFrames(in: h.main)
        let bar = try #require(frames["debug bar"])
        #expect(abs(bar.width - h.main.size.width) <= 0.5, "bar \(bar)")
        #expect(abs(bar.height - 28) <= 0.5)
        // Leaves and controls keep their own frames.
        let status = try #require(frames["status"]), statusText = try #require(h.textFrame("Status"))
        #expect(status == statusText)
        let cont = try #require(frames["continue"])
        #expect(cont.height < 40 && cont.width < 200)
    }

    /// Item 5 (B7-DEBUG): the first synthesized move after Product ▸ Run,
    /// chosen with clicks as the walk does, reaches the rebuilt view's
    /// hover, also when it comes before the next frame.
    @Test func theFirstMoveAfterAMenuCommandHovers() throws {
        let count = B7HoverCount()
        let h = CommandsHarness(menuBar: false, desktop: true) { B7RunAndHover(count: count) }
        let title = try #require(h.textFrame("Product"))
        h.click(CGPoint(x: title.midX, y: title.midY), at: 1)
        let p = try #require(h.popups.last)
        let item = try #require(h.textFrame("Run", in: p))
        // The release that chooses Run and the first move in the same turn.
        h.backend.post(.pointer(PointerEvent(window: p.platform.id, kind: .mouse, phase: .down, location: CGPoint(x: item.midX, y: item.midY),
                                             button: 1, timestamp: 1.5)), at: 1.5)
        h.backend.post(.pointer(PointerEvent(window: p.platform.id, kind: .mouse, phase: .up, location: CGPoint(x: item.midX, y: item.midY),
                                             button: 1, isPressed: false, timestamp: 1.55)), at: 1.55)
        h.backend.post(.pointer(PointerEvent(window: h.windowID, kind: .mouse, phase: .moved, location: CGPoint(x: 300, y: 300), button: 0,
                                             isPressed: false, timestamp: 1.55)), at: 1.55)
        h.run(until: 1.6)
        #expect(h.popups.isEmpty)
        #expect(count.active == 1, "hover callbacks after the first move: \(count.active)")
        h.hover(CGPoint(x: 310, y: 300), at: 1.7)
        #expect(count.active == 2)
    }

    static let symbols = ["record.circle", "xmark.octagon.fill", "square.3.layers.3d.down.right", "circle.hexagongrid", "location",
                          "location.fill"]

    @Test func theDebuggerSymbolsAreDrawnOnTheirGrid() {
        for name in Self.symbols {
            let art = SymbolArtwork.all[name]
            #expect(art != nil, "\(name)")
            let items = art?.contents(in: CGRect(x: 0, y: 0, width: 24, height: 24),
                                      paint: .color(RenderColor(red: 0, green: 0, blue: 0, alpha: 1))) ?? []
            #expect(!items.isEmpty, "\(name)")
        }
    }
}
