import Foundation
import OVPlatform
import Testing
#if OPENVIEWS_RENAMED
@testable import OpenViewsCore
@testable import OpenViews
#else
@testable import SwiftUICore
@testable import SwiftUI
#endif

// #54 (the report of 2026-11-05): tooltips that stayed after a click, and
// tips drawn over an open sheet. Each test names the rule of
// `specs/ui/control-states.md` §8.2 (Ycode's design) it checks. The
// timings are the defaults (0.8-s delay, no hold or fade) unless a test
// says otherwise.

@MainActor
final class TipModel {
    var sheet = Controls<Bool>()
    var alert = Controls<Bool>()
    var popover = Controls<Bool>()
}

/// "Add" opens a sheet (Settings ▸ Accounts' + in the report); "Other" is a
/// second view with help; "Corner" sits where a desktop sheet's card does
/// not reach.
struct TipProbe: View {
    let model: TipModel
    @State private var sheet = false
    @State private var alert = false
    @State private var popover = false

    var body: some View {
        model.sheet.binding = $sheet
        model.alert.binding = $alert
        model.popover.binding = $popover
        return VStack(spacing: 40) {
            Button("Add") { sheet = true }.help("Add an account")
            Button("Other") {}.help("Another view")
            Color.gray.frame(width: 30, height: 20)
                .popover(isPresented: $popover) { Text("Popover body").padding() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomLeading) { Color.green.frame(width: 40, height: 40).help("Corner") }
        .sheet(isPresented: $sheet) {
            VStack(spacing: 20) {
                Text("Accounts Are Not Supported")
                Button("OK") { sheet = false }.help("Close the sheet")
            }
            .frame(width: 300, height: 160)
        }
        .alert("Alert title", isPresented: $alert) { Button("Dismiss") {} }
    }
}

@MainActor
@Suite("B7 tooltips: clicks, keys, sheets and pop-ups (control-states.md §8.2)", .serialized)
struct TooltipDismissalTests {
    func harness(desktop: Bool = false, _ model: TipModel) -> CommandsHarness {
        CommandsHarness(menuBar: false, desktop: desktop) { TipProbe(model: model) }
    }

    func tip(_ h: CommandsHarness) -> String? { h.main.services.tooltips.current?.text }

    func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

    /// Rests on `frame` from `t` until the default delay is over.
    func rest(_ h: CommandsHarness, on frame: CGRect, at t: TimeInterval) {
        h.hover(center(frame), at: t)
        h.run(until: t + TooltipTimings.delay + 0.1)
    }

    // MARK: Rule 1: presses

    @Test("§8.2 rule 1: a click before the delay cancels the tip; it waits for the pointer to leave and come back")
    func aClickBeforeTheDelayCancelsTheTip() {
        let h = harness(TipModel())
        guard let other = h.textFrame("Other") else { Issue.record("views"); return }
        // The report's walk: the pointer arrives and clicks at once.
        h.hover(center(other), at: 1.0)
        h.click(center(other), at: 1.2)
        h.run(until: 3.0)
        #expect(tip(h) == nil, "no tip after the click")
        #expect(h.textFrame("Another view") == nil)
        // Moving inside the view does not bring it back.
        h.hover(CGPoint(x: other.midX + 3, y: other.midY), at: 3.1)
        h.run(until: 4.5)
        #expect(tip(h) == nil)
        // Leaving and coming back does, after the full delay.
        h.hover(CGPoint(x: 700, y: 60), at: 4.6)
        h.hover(center(other), at: 4.7)
        h.run(until: 5.4)
        #expect(tip(h) == nil, "not before the delay")
        h.run(until: 5.6)
        #expect(tip(h) == "Another view")
    }

    @Test("§8.2 rule 1: a press of any button hides the tip, a secondary or middle click too")
    func anyButtonHidesTheTip() {
        let h = harness(TipModel())
        guard let other = h.textFrame("Other") else { Issue.record("views"); return }
        rest(h, on: other, at: 1.0)
        #expect(tip(h) == "Another view")
        h.click(center(other), button: 3, at: 2.0)
        #expect(tip(h) == nil, "secondary click")
        h.hover(CGPoint(x: 700, y: 60), at: 2.2)
        rest(h, on: other, at: 2.3)
        #expect(tip(h) == "Another view")
        h.click(center(other), button: 2, at: 3.3)
        #expect(tip(h) == nil, "middle click")
    }

    @Test("§8.2 rule 1: a press that only closes a pop-up still hides the window's tip")
    func aPressThatClosesAPopUpHidesTheTip() {
        let m = TipModel()
        let h = harness(m)
        guard let other = h.textFrame("Other") else { Issue.record("views"); return }
        m.popover.value = true
        h.run(until: 1.0)
        #expect(h.popups.count == 1)
        rest(h, on: other, at: 1.1)
        #expect(tip(h) == "Another view")
        // The press closes the popover and is not delivered.
        h.click(center(other), at: 2.2)
        #expect(h.popups.isEmpty)
        #expect(tip(h) == nil)
    }

    // MARK: Rule 2: keys

    @Test("§8.2 rule 2: a key hides the tip and cancels a waiting one, also when an onKeyPress handler takes it")
    func aKeyHidesTheTipWhoeverTakesIt() {
        let log = KeyLog()
        let h = CommandsHarness(menuBar: false) {
            KeyPressProbe(log: log).help("Editor area")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        h.run(until: 0.8)
        let p = CGPoint(x: 400, y: 250)
        h.hover(p, at: 1.0)
        h.run(until: 1.9)
        #expect(tip(h) == "Editor area")
        h.key(.upArrow, at: 2.0)
        #expect(log.entries == ["up"], "the handler took the key")
        #expect(tip(h) == nil)
        // A key while the pointer waits: no tip at the end of the delay.
        h.hover(CGPoint(x: 5, y: 5), at: 2.1)
        h.hover(p, at: 2.2)
        h.key(.upArrow, at: 2.5)
        h.run(until: 3.5)
        #expect(tip(h) == nil)
    }

    // MARK: Rule 3: presentations and pop-ups that open

    @Test("§8.2 rule 3: the click that opens a sheet leaves no tip over it (Settings ▸ Accounts' + in the report)")
    func theClickThatOpensASheetLeavesNoTip() {
        let h = harness(desktop: true, TipModel())
        guard let add = h.textFrame("Add") else { Issue.record("views"); return }
        h.hover(center(add), at: 1.0)
        h.click(center(add), at: 1.2)
        h.run(until: 3.5)
        #expect(!h.main.services.presentations.isEmpty, "the sheet is up")
        #expect(tip(h) == nil)
        #expect(h.textFrame("Add an account") == nil)
    }

    @Test("§8.2 rule 3: a sheet that opens without a click hides the tip at once")
    func aSheetFromAStateChangeHidesTheTip() {
        let m = TipModel()
        let h = harness(m)
        guard let other = h.textFrame("Other") else { Issue.record("views"); return }
        rest(h, on: other, at: 1.0)
        #expect(tip(h) == "Another view")
        m.sheet.value = true
        h.run(until: 2.0)
        #expect(!h.main.services.presentations.isEmpty)
        #expect(tip(h) == nil)
        #expect(h.textFrame("Another view") == nil)
    }

    @Test("§8.2 rule 3: a sheet that opens while the pointer waits cancels the waiting tip")
    func aSheetCancelsAWaitingTip() {
        let m = TipModel()
        let h = harness(desktop: true, m)
        guard let corner = h.frame(where: { ($0 as? Color) == .green }) else { Issue.record("views"); return }
        h.hover(center(corner), at: 1.0)
        h.run(until: 1.3)
        m.sheet.value = true
        h.run(until: 3.0)
        #expect(tip(h) == nil)
    }

    @Test("§8.2 rule 3: an alert that opens hides the tip")
    func anAlertHidesTheTip() {
        let m = TipModel()
        let h = harness(m)
        guard let other = h.textFrame("Other") else { Issue.record("views"); return }
        rest(h, on: other, at: 1.0)
        #expect(tip(h) == "Another view")
        m.alert.value = true
        h.run(until: 2.0)
        #expect(h.textFrame("Alert title") != nil)
        #expect(tip(h) == nil)
    }

    @Test("§8.2 rule 3: a popover that opens without a click hides the tip")
    func aPopoverHidesTheTip() {
        let m = TipModel()
        let h = harness(m)
        guard let other = h.textFrame("Other") else { Issue.record("views"); return }
        rest(h, on: other, at: 1.0)
        #expect(tip(h) == "Another view")
        m.popover.value = true
        h.run(until: 2.0)
        #expect(h.popups.count == 1)
        #expect(tip(h) == nil)
    }

    @Test("§8.2 rule 3: a held or fading tip goes at once when a sheet opens (Ycode's timings)")
    func aHeldTipGoesWhenASheetOpens() {
        let saved = (TooltipTimings.delay, TooltipTimings.hold, TooltipTimings.fade, TooltipTimings.grace)
        TooltipTimings.delay = 1.56
        TooltipTimings.hold = 0.35
        TooltipTimings.fade = 0.46
        TooltipTimings.grace = 0
        defer { (TooltipTimings.delay, TooltipTimings.hold, TooltipTimings.fade, TooltipTimings.grace) = saved }
        let m = TipModel()
        let h = harness(m)
        guard let other = h.textFrame("Other") else { Issue.record("views"); return }
        h.hover(center(other), at: 1.0)
        h.run(until: 2.7)
        #expect(tip(h) == "Another view")
        // Leaving: the tip is held for 350 ms.
        h.hover(CGPoint(x: 700, y: 60), at: 3.0)
        h.run(until: 3.1)
        #expect(tip(h) == "Another view")
        m.sheet.value = true
        h.run(until: 3.15)
        #expect(tip(h) == nil)
        #expect(!h.main.services.tooltips.fading)
    }

    // MARK: Rules 4 and 5: while a presentation is up; stacking

    @Test("§8.2 rules 4 and 5: views a sheet covers show no tip; the sheet's own controls do, drawn above it")
    func onlyTheSheetsOwnViewsShowTips() {
        let m = TipModel()
        let h = harness(desktop: true, m)
        guard let corner = h.frame(where: { ($0 as? Color) == .green }) else { Issue.record("views"); return }
        m.sheet.value = true
        h.run(until: 1.5)
        guard let card = h.textFrame("Accounts Are Not Supported"), let ok = h.textFrame("OK") else {
            Issue.record("sheet")
            return
        }
        // The corner is outside the desktop sheet's card: the pointer
        // reaches the view there, but the view is covered.
        #expect(!card.intersects(corner))
        rest(h, on: corner, at: 2.0)
        #expect(tip(h) == nil, "a covered view shows no tip")
        #expect(h.textFrame("Corner") == nil)
        // The sheet's own button shows its tip.
        rest(h, on: ok, at: 3.0)
        #expect(tip(h) == "Close the sheet")
        // Rule 5: the tooltip layer comes after (draws above) the
        // presentation layer, so that tip is not hidden by the card.
        let keys = h.main.graph.root?.childKeys ?? []
        guard let sheetLayer = keys.firstIndex(of: AnyHashable(2)), let tipLayer = keys.firstIndex(of: AnyHashable("tooltip")) else {
            Issue.record("layers \(keys)")
            return
        }
        #expect(tipLayer > sheetLayer)
        // Moving from the sheet's button to the covered view: no swap to it.
        h.hover(center(corner), at: 4.1)
        h.run(until: 5.5)
        #expect(tip(h) == nil)
    }

    @Test("§8.2 rule 4: after the sheet has gone the views show their tips again")
    func tipsComeBackAfterTheSheet() {
        let m = TipModel()
        let h = harness(desktop: true, m)
        guard let corner = h.frame(where: { ($0 as? Color) == .green }) else { Issue.record("views"); return }
        m.sheet.value = true
        h.run(until: 1.5)
        m.sheet.value = false
        h.run(until: 2.5)
        #expect(h.main.services.presentations.isEmpty)
        rest(h, on: corner, at: 3.0)
        #expect(tip(h) == "Corner")
    }

    // MARK: Rule 6: a presentation that closes

    @Test("§8.2 rule 6: a sheet that closes takes its controls' tips with it at once")
    func aClosingSheetTakesItsTips() {
        let m = TipModel()
        let h = harness(desktop: true, m)
        m.sheet.value = true
        h.run(until: 1.5)
        guard let ok = h.textFrame("OK") else { Issue.record("sheet"); return }
        rest(h, on: ok, at: 2.0)
        #expect(tip(h) == "Close the sheet")
        // Closed by a state change (no click): the tip goes as the sheet
        // starts to slide out, not after it.
        m.sheet.value = false
        h.run(until: 3.0)
        #expect(!h.main.services.presentations.isEmpty, "still sliding out")
        #expect(tip(h) == nil)
    }
}
