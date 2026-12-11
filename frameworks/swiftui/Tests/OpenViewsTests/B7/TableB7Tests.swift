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

// Beta 7 (#54): `Table` with sortable, resizable columns — the width rules,
// divider drags within limits, sort indicators, selection (single, multiple,
// select all, empty-area click), the primary action, context menus, outline
// rows, written-out rows and sections, and the looks.

// MARK: - Fixtures

struct B7Setting: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let value: String
    var level = 0
    var children: [B7Setting]?
}

let b7Settings = [
    B7Setting(name: "Architectures", value: "arm64"),
    B7Setting(name: "Base SDK", value: "iOS"),
    B7Setting(name: "Build Active Architecture Only", value: "Yes"),
    B7Setting(name: "Code Signing Identity", value: "Apple Development"),
]

@MainActor
final class B7TableProbe {
    var single: String?
    var multiple: Set<String> = []
    var order: [KeyPathComparator<B7Setting>] = []
    var primary: [Set<String>] = []
    var menus: [Set<String>] = []
}

/// Name (flexible), Value (min 80, ideal 200, max 320), Level (fixed 60).
struct B7SettingsTable: View {
    let probe: B7TableProbe
    var multiple = true
    @State private var rows = b7Settings
    @State private var single: String?
    @State private var selection: Set<String> = []
    @State private var order = [KeyPathComparator(\B7Setting.name)]

    var body: some View {
        Group {
            if multiple {
                Table(rows, selection: Binding(get: { selection }, set: { selection = $0; probe.multiple = $0 }),
                      sortOrder: Binding(get: { order }, set: { order = $0; probe.order = $0 })) { columns }
            } else {
                Table(rows, selection: Binding(get: { single }, set: { single = $0; probe.single = $0 }),
                      sortOrder: Binding(get: { order }, set: { order = $0; probe.order = $0 })) { columns }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            Button("Copy") { probe.menus.append(ids) }
        } primaryAction: { ids in
            probe.primary.append(ids)
        }
        .onChange(of: order) { _, new in rows.sort(using: new) }
    }

    @TableColumnBuilder<B7Setting>
    var columns: TupleTableColumnContent<B7Setting> {
        TableColumn("Setting", value: \.name)
        TableColumn("Value", value: \.value) { r in Text(r.value) }
            .width(min: 80, ideal: 200, max: 320)
        TableColumn("Level") { r in Text("L\(r.level)") }
            .width(60)
            .alignment(.trailing)
    }
}

@MainActor
func b7Drag(_ h: CommandsHarness, from start: CGPoint, dx: CGFloat, at t: TimeInterval) {
    let w = h.windowID
    h.backend.post(.pointer(PointerEvent(window: w, kind: .mouse, phase: .down, location: start, button: 1, timestamp: t)), at: t)
    for i in 1...10 {
        let p = CGPoint(x: start.x + dx * CGFloat(i) / 10, y: start.y)
        h.backend.post(.pointer(PointerEvent(window: w, kind: .mouse, phase: .moved, location: p, button: 1, timestamp: t + Double(i) * 0.02)),
                       at: t + Double(i) * 0.02)
    }
    let end = CGPoint(x: start.x + dx, y: start.y)
    h.backend.post(.pointer(PointerEvent(window: w, kind: .mouse, phase: .up, location: end, button: 1, isPressed: false, timestamp: t + 0.3)),
                   at: t + 0.3)
    h.run(until: t + 0.5)
}

@MainActor
func b7Click(_ h: CommandsHarness, _ p: CGPoint, modifiers: KeyModifiers, at t: TimeInterval) {
    let w = h.windowID
    h.backend.post(.pointer(PointerEvent(window: w, phase: .down, location: p, modifiers: modifiers, timestamp: t)), at: t)
    h.backend.post(.pointer(PointerEvent(window: w, phase: .up, location: p, isPressed: false, modifiers: modifiers, timestamp: t + 0.05)),
                   at: t + 0.05)
    h.run(until: t + 0.06)
}

// MARK: - Width rules

@MainActor
@Suite("Beta 7: table column widths")
struct TableColumnLayoutTests {
    let flexible = TableColumnWidth.flexible
    let fixed60 = TableColumnWidth(fixed: 60)
    let ranged = TableColumnWidth(fixed: nil, min: 80, ideal: 200, max: 320)

    @Test func flexibleColumnsShareWhatTheOthersLeave() {
        let w = TableColumnLayout.widths([flexible, ranged, fixed60, flexible], total: 800, user: nil)
        #expect(w == [270, 200, 60, 270])
    }

    @Test func withoutFlexibleColumnsTheLastResizableOneFills() {
        let a = TableColumnWidth(fixed: nil, min: 50, ideal: 100, max: nil)
        let w = TableColumnLayout.widths([a, ranged, fixed60], total: 800, user: nil)
        // ranged grows to its maximum (320); the rest goes to `a`.
        #expect(w == [420, 320, 60])
        #expect(w.reduce(0, +) == 800)
    }

    @Test func narrowTablesShrinkToTheMinimumsAndThenOverflow() {
        let w = TableColumnLayout.widths([flexible, ranged, fixed60], total: 300, user: nil)
        #expect(w == [40, 200, 60])
        let tiny = TableColumnLayout.widths([flexible, ranged, fixed60], total: 100, user: nil)
        #expect(tiny == [40, 80, 60])
    }

    @Test func dividersOnlyWhereAResizableColumnFollows() {
        let specs = [flexible, fixed60, ranged, fixed60]
        #expect(TableColumnLayout.hasHandle(after: 0, specs))
        #expect(!TableColumnLayout.hasHandle(after: 1, specs))
        #expect(!TableColumnLayout.hasHandle(after: 2, specs))
        #expect(!TableColumnLayout.hasHandle(after: 3, specs))
    }

    @Test func dragsTradeWidthWithTheNextResizableColumnWithinLimits() {
        let specs = [flexible, fixed60, ranged]
        let base: [CGFloat] = [540, 60, 200]
        // Widening the first column takes from `ranged` (fixed60 is skipped).
        #expect(TableColumnLayout.resize(0, by: 100, from: base, specs) == [640, 60, 100])
        // `ranged` cannot go under 80: the drag stops there.
        #expect(TableColumnLayout.resize(0, by: 500, from: base, specs) == [660, 60, 80])
        // Narrowing gives to `ranged` up to its maximum 320.
        #expect(TableColumnLayout.resize(0, by: -300, from: base, specs) == [420, 60, 320])
        // The first column's own minimum (40) also stops the drag.
        let wide = TableColumnLayout.resize(0, by: -600, from: [100, 60, 200], [flexible, fixed60, TableColumnWidth.flexible])
        #expect(wide == [40, 60, 260])
    }

    @Test func userWidthsSurviveATableResize() {
        let specs = [flexible, ranged, fixed60]
        let user = TableUserWidths(widths: [300, 240, 60], total: 600)
        // 200 more points: the last resizable column (ranged) takes 80 to its
        // maximum, the first takes the rest.
        #expect(TableColumnLayout.widths(specs, total: 800, user: user) == [420, 320, 60])
        // Narrower: ranged gives up to its minimum first.
        #expect(TableColumnLayout.widths(specs, total: 500, user: user) == [300, 140, 60])
    }
}

// MARK: - The table

@MainActor
@Suite("Beta 7: tables")
struct TableB7Tests {
    func header(_ h: CommandsHarness, _ i: Int) -> CGRect? { h.identified("table header \(i)") }

    @Test func headerLayoutDividersAndResizeStopAtTheLimits() {
        let probe = B7TableProbe()
        let h = CommandsHarness(menuBar: false) { B7SettingsTable(probe: probe) }
        guard let name = header(h, 0), let value = header(h, 1), let level = header(h, 2) else { Issue.record("headers"); return }
        #expect(abs(name.width - 540) < 0.5 && abs(value.width - 200) < 0.5 && abs(level.width - 60) < 0.5)
        // No handle after Value (Level is fixed): a drag there changes nothing.
        b7Drag(h, from: CGPoint(x: value.maxX, y: value.midY), dx: -50, at: 0.6)
        #expect(abs((header(h, 1)?.width ?? 0) - 200) < 0.5)
        // Widening Setting by 300 stops when Value reaches its minimum (80).
        b7Drag(h, from: CGPoint(x: name.maxX + 2, y: name.midY), dx: 300, at: 1.0)
        guard let n2 = header(h, 0), let v2 = header(h, 1), let l2 = header(h, 2) else { Issue.record("headers"); return }
        #expect(abs(n2.width - 660) < 1 && abs(v2.width - 80) < 1 && abs(l2.width - 60) < 0.5)
        #expect(abs(n2.maxX - v2.minX) < 0.5 && abs(v2.maxX - l2.minX) < 0.5)
        // Cells follow their columns; the Level column is right-aligned.
        if let cell = h.textFrame("arm64") { #expect(cell.minX >= v2.minX - 0.5 && cell.maxX <= v2.maxX + 0.5) }
        if let lv = h.textFrame("L0") { #expect(abs(lv.maxX - (l2.maxX - TableMetrics.cellPadding)) < 1.5) }
        // No sort happened.
        #expect(probe.order.isEmpty)
    }

    @Test func headerClicksToggleTheSortAndItsChevron() {
        let probe = B7TableProbe()
        let h = CommandsHarness(menuBar: false) { B7SettingsTable(probe: probe) }
        func chevron() -> String? {
            var out: String?
            h.main.graph.root?.forEachNode { n in
                if out == nil, let img = n.view as? Image, case .system(let s) = img.source, s.hasPrefix("chevron.") {
                    out = s
                }
            }
            return out
        }
        #expect(chevron() == "chevron.up")
        guard let name = header(h, 0), let value = header(h, 1) else { Issue.record("headers"); return }
        h.click(CGPoint(x: name.midX, y: name.midY), at: 1.0)
        h.run(until: 1.2)
        #expect(probe.order.first?.order == .reverse)
        #expect(chevron() == "chevron.down")
        let names = b7Settings.map(\.name).sorted(by: >)
        let ys = names.compactMap { h.textFrame($0)?.minY }
        #expect(ys.count == names.count && ys == ys.sorted())
        h.click(CGPoint(x: value.midX, y: value.midY), at: 1.5)
        #expect(probe.order.first?.keyPath == \B7Setting.value && probe.order.first?.order == .forward)
        // The fixed Level column has no comparator: no change.
        guard let level = header(h, 2) else { return }
        h.click(CGPoint(x: level.midX, y: level.midY), at: 2.0)
        #expect(probe.order.first?.keyPath == \B7Setting.value)
    }

    @Test func singleSelectionAndKeyboard() {
        let probe = B7TableProbe()
        let h = CommandsHarness(menuBar: false) { B7SettingsTable(probe: probe, multiple: false) }
        guard let base = h.textFrame("Base SDK") else { Issue.record("rows"); return }
        h.click(CGPoint(x: base.midX, y: base.midY), at: 1.0)
        #expect(probe.single == "Base SDK")
        h.key(.downArrow, at: 1.2)
        #expect(probe.single == "Build Active Architecture Only")
        h.key(.end, at: 1.3)
        #expect(probe.single == "Code Signing Identity")
        h.key(.home, at: 1.4)
        #expect(probe.single == "Architectures")
        // A click under the last row clears the selection.
        h.click(CGPoint(x: 300, y: 400), at: 1.6)
        #expect(probe.single == nil)
    }

    @Test func multipleSelectionTogglesExtendsAndSelectsAll() {
        let probe = B7TableProbe()
        let h = CommandsHarness(menuBar: false) { B7SettingsTable(probe: probe) }
        guard let a = h.textFrame("Architectures"), let c = h.textFrame("Code Signing Identity") else { Issue.record("rows"); return }
        h.click(CGPoint(x: a.midX, y: a.midY), at: 1.0)
        b7Click(h, CGPoint(x: c.midX, y: c.midY), modifiers: .shift, at: 1.2)
        #expect(probe.multiple == Set(b7Settings.map(\.name)))
        h.click(CGPoint(x: a.midX, y: a.midY), at: 1.5)
        #expect(probe.multiple == ["Architectures"])
        h.key(.character("a"), .control, at: 1.7)
        #expect(probe.multiple.count == b7Settings.count)
    }

    @Test func doubleClickRunsThePrimaryActionAndRowsHaveTheSelectionMenu() {
        let probe = B7TableProbe()
        let h = CommandsHarness(menuBar: false) { B7SettingsTable(probe: probe) }
        guard let b = h.textFrame("Base SDK") else { Issue.record("rows"); return }
        let p = CGPoint(x: b.midX, y: b.midY)
        h.click(p, at: 1.0)
        h.click(p, at: 1.15)
        h.run(until: 1.6)
        #expect(probe.primary == [["Base SDK"]])
        // A secondary click on a row outside the selection: the row alone.
        guard let c = h.textFrame("Code Signing Identity") else { return }
        h.click(CGPoint(x: c.midX, y: c.midY), button: 3, at: 2.0)
        h.run(until: 2.2)
        #expect(h.popups.count == 1)
        h.choose("Copy", at: 2.4)
        #expect(probe.menus == [["Code Signing Identity"]])
        #expect(probe.multiple == ["Base SDK"])
    }

    // MARK: Outline rows

    struct Tree: View {
        let probe: B7TableProbe
        @State private var selection: String?
        let data = [
            B7Setting(name: "Ycode", value: "project", children: [
                B7Setting(name: "App", value: "target", level: 1, children: [
                    B7Setting(name: "main.swift", value: "file", level: 2),
                ]),
                B7Setting(name: "Tests", value: "target", level: 1, children: []),
            ]),
            B7Setting(name: "README.md", value: "file"),
        ]

        var body: some View {
            Table(data, children: \.children, selection: Binding(get: { selection }, set: { selection = $0; probe.single = $0 })) {
                TableColumn("Name") { r in Text(r.name) }
                TableColumn("Kind") { r in Text(r.value) }.width(100)
            }
        }
    }

    @Test func outlineRowsIndentExpandAndCollapse() {
        let probe = B7TableProbe()
        let h = CommandsHarness(menuBar: false) { Tree(probe: probe) }
        guard let ycode = h.textFrame("Ycode"), let readme = h.textFrame("README.md") else { Issue.record("rows"); return }
        // Collapsed at first; leaves keep the chevron's space.
        #expect(h.textFrame("App") == nil)
        #expect(abs(ycode.minX - readme.minX) < 0.5)
        #expect(abs(ycode.minX - (TableMetrics.cellPadding + TableMetrics.chevronWidth + 4)) < 1)
        // Right expands the selected row; its children come in one level deeper.
        h.click(CGPoint(x: ycode.midX, y: ycode.midY), at: 1.0)
        h.key(.rightArrow, at: 1.2)
        h.run(until: 1.4)
        guard let app = h.textFrame("App"), let tests = h.textFrame("Tests") else { Issue.record("children"); return }
        #expect(abs(app.minX - ycode.minX - TableMetrics.indent) < 1)
        #expect(app.minY > ycode.minY && tests.minY > app.minY && (h.textFrame("README.md")?.minY ?? 0) > tests.minY)
        // A click on App's chevron expands it.
        h.click(CGPoint(x: app.minX - 4 - TableMetrics.chevronWidth / 2, y: app.midY), at: 1.6)
        h.run(until: 1.8)
        #expect(h.textFrame("main.swift") != nil)
        // Left on Ycode collapses everything under it.
        h.key(.leftArrow, at: 2.0)
        h.run(until: 2.2)
        #expect(h.textFrame("App") == nil && h.textFrame("main.swift") == nil)
        #expect(probe.single == "Ycode")
    }

    // MARK: Written-out rows

    struct Written: View {
        let probe: B7TableProbe
        @State private var selection: Set<String> = []
        @State private var signingExpanded = true

        var body: some View {
            Table(of: B7Setting.self, selection: Binding(get: { selection }, set: { selection = $0; probe.multiple = $0 })) {
                TableColumn("Setting") { r in Text(r.name) }
                TableColumn("Value") { r in Text(r.value) }
            } rows: {
                Section("Architectures") {
                    ForEach(b7Settings.prefix(2)) { s in
                        TableRow(s)
                    }
                }
                Section("Signing", isExpanded: $signingExpanded) {
                    TableRow(b7Settings[3])
                        .contextMenu { Button("Reveal") { probe.menus.append(["reveal"]) } }
                }
                DisclosureTableRow(B7Setting(name: "Search Paths", value: "")) {
                    TableRow(B7Setting(name: "Header Search Paths", value: "$(SRCROOT)"))
                }
            }
        }
    }

    @Test func sectionsDisclosureRowsAndRowMenus() {
        let probe = B7TableProbe()
        let h = CommandsHarness(menuBar: false) { Written(probe: probe) }
        guard let arch = h.textFrame("Architectures"), let signing = h.textFrame("Signing"),
              let code = h.textFrame("Code Signing Identity"), let search = h.textFrame("Search Paths")
        else { Issue.record("rows"); return }
        #expect(arch.minY < signing.minY && signing.minY < code.minY && code.minY < search.minY)
        #expect(h.textFrame("Header Search Paths") == nil)
        // A row's own menu wins over the table's.
        h.click(CGPoint(x: code.midX, y: code.midY), button: 3, at: 1.0)
        h.run(until: 1.2)
        h.choose("Reveal", at: 1.4)
        #expect(probe.menus == [["reveal"]])
        // Collapsing the Signing section hides its rows (a header click).
        h.click(CGPoint(x: signing.midX, y: signing.midY), at: 2.0)
        h.run(until: 2.2)
        #expect(h.textFrame("Code Signing Identity") == nil)
        // Section headers are not selectable rows; Ctrl+A takes the four rows.
        guard let base = h.textFrame("Base SDK") else { return }
        h.click(CGPoint(x: base.midX, y: base.midY), at: 2.5)
        h.key(.character("a"), .control, at: 2.7)
        #expect(probe.multiple == ["Architectures", "Base SDK", "Search Paths"])
    }

    // MARK: Looks

    @Test func alternatingRowsAreOffByDefaultAndHeadersCanHide() {
        #expect(TableLook().alternates == false)
        #expect(InsetTableStyle()._ovTableLook.alternates)
        #expect(!InsetTableStyle.inset(alternatesRowBackgrounds: false)._ovTableLook.alternates)
        #expect(BorderedTableStyle()._ovTableLook.bordered)
        let probe = B7TableProbe()
        let h = CommandsHarness(menuBar: false) { B7SettingsTable(probe: probe).tableColumnHeaders(.hidden) }
        #expect(h.identified("table header 0") == nil)
        // The first row starts at the top.
        if let a = h.textFrame("Architectures") { #expect(a.minY < TableMetrics.rowHeight) }
    }

    // MARK: Row height, separators, stripes (workflows-observed.md)

    @Test func rowHeightSetsTheRowPitch() {
        let probe = B7TableProbe()
        // 11-point text fits a 19-point row (rows grow to fit taller cells).
        let h = CommandsHarness(menuBar: false) { B7SettingsTable(probe: probe).tableRowHeight(19).font(.system(size: 11)) }
        guard let a = h.textFrame("Architectures"), let b = h.textFrame("Base SDK") else {
            Issue.record("rows not found"); return
        }
        #expect(abs((b.midY - a.midY) - 19) < 0.5, "pitch \(b.midY - a.midY) text \(a.height)")
        let tall = CommandsHarness(menuBar: false) { B7SettingsTable(probe: probe).font(.system(size: 11)) }
        if let c = tall.textFrame("Architectures"), let d = tall.textFrame("Base SDK") {
            #expect(abs((d.midY - c.midY) - TableMetrics.rowHeight) < 0.5)
        }
    }

    /// Distinct colours down a column of the window's last frame at `x`.
    func column(_ h: Harness, x: Int, from y0: Int, to y1: Int) -> [UInt32] {
        guard let hw = h.backend.windows.first as? HeadlessWindow, let f = hw.lastFrame else { return [] }
        return (max(0, y0)..<min(f.height, y1)).map { y in
            let i = (y * f.width + x) * 4
            return UInt32(f.bytes[i]) << 16 | UInt32(f.bytes[i + 1]) << 8 | UInt32(f.bytes[i + 2])
        }
    }

    /// Runs of one colour down a column (the number of colour changes + 1).
    func runs(_ c: [UInt32]) -> Int { c.isEmpty ? 0 : 1 + zip(c, c.dropFirst()).filter { $0 != $1 }.count }

    struct Plain: View {
        var body: some View {
            Table(Array(b7Settings.prefix(3))) {
                TableColumn("Setting") { r in Text(r.name) }
            }
        }
    }

    @Test func separatorsUnderRowsUnlessTheRowsAlternate() {
        // x near the right edge: no text there. Rows: y 29 (under the
        // header and its rule) to 29 + 3 × 24.
        let shown = Harness(size: CGSize(width: 300, height: 200), presenter: true) { Plain() }
        shown.run(until: 1.0)
        let a = column(shown, x: 290, from: 30, to: 29 + 72 + 2)
        let hidden = Harness(size: CGSize(width: 300, height: 200), presenter: true) { Plain().tableRowSeparators(.hidden) }
        hidden.run(until: 1.0)
        let b = column(hidden, x: 290, from: 30, to: 29 + 72 + 2)
        // Three rows with a line under each: 3 lines → at least 6 changes.
        #expect(runs(a) >= 6, "runs \(runs(a))")
        #expect(runs(b) == 1, "runs \(runs(b))")
        #expect(TableLook().alternates == false)
    }

    @Test func alternatingStripesContinueBelowTheRows() {
        let striped = Harness(size: CGSize(width: 300, height: 260), presenter: true) {
            Plain().alternatingRowBackgrounds(.enabled)
        }
        striped.run(until: 1.0)
        // Below the three rows (y 29 + 72 = 101) to the bottom: stripes of 24.
        let below = column(striped, x: 290, from: 104, to: 256)
        #expect(runs(below) >= 4, "runs \(runs(below))")
        let plain = Harness(size: CGSize(width: 300, height: 260), presenter: true) { Plain().tableRowSeparators(.hidden) }
        plain.run(until: 1.0)
        #expect(runs(column(plain, x: 290, from: 104, to: 256)) == 1)
    }
}
