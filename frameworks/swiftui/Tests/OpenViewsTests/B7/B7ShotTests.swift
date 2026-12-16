import Foundation
import OVPlatform
import OVRender
import Testing
#if OPENVIEWS_RENAMED
@testable import OpenViews
@testable import OpenViewsCore
#else
@testable import SwiftUI
@testable import SwiftUICore
#endif

// B7-OPENVIEWS: screenshots of the table states for the report
// (`OV_B7_SHOTS=<folder>`; skipped otherwise). Rendered headlessly at 2x
// through the window's real presenter.

@MainActor
@Suite("Beta 7: screenshots", .enabled(if: ProcessInfo.processInfo.environment["OV_B7_SHOTS"] != nil))
struct B7ShotTests {
    let folder = ProcessInfo.processInfo.environment["OV_B7_SHOTS"] ?? ""

    func save(_ h: Harness, _ name: String) {
        for (i, w) in h.backend.windows.enumerated() {
            guard let hw = w as? HeadlessWindow, let f = hw.lastFrame else { continue }
            let png = PNGCodec.encode(PixelImage(size: PixelSize(width: f.width, height: f.height), rgba: f.bytes))
            let suffix = i == 0 ? "" : "-popup\(i)"
            try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)\(suffix).png"))
        }
    }

    /// The main window with its open pop-ups drawn over it at their places.
    func saveComposite(_ h: Harness, _ name: String, scale: Double = 2) {
        let ws = h.backend.windows.compactMap { $0 as? HeadlessWindow }
        guard let main = ws.first, var f = main.lastFrame else { return }
        for w in ws.dropFirst() {
            guard let pf = w.lastFrame else { continue }
            let ox = Int((w.popupOrigin.x * scale).rounded()), oy = Int((w.popupOrigin.y * scale).rounded())
            for y in 0..<pf.height {
                let ty = oy + y
                guard ty >= 0, ty < f.height else { continue }
                for x in 0..<pf.width {
                    let tx = ox + x
                    guard tx >= 0, tx < f.width else { continue }
                    let si = (y * pf.width + x) * 4, di = (ty * f.width + tx) * 4
                    for k in 0..<4 { f.bytes[di + k] = pf.bytes[si + k] }
                }
            }
        }
        let png = PNGCodec.encode(PixelImage(size: PixelSize(width: f.width, height: f.height), rgba: f.bytes))
        try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    /// B7-DEBUG (round 3): the Debug navigator's "+" menu opening above its
    /// bottom bar, and a debug-bar thread menu with 22-point rows.
    @Test func debuggerMenus() {
        for dark in [true, false] {
            let bg = dark ? Color(white: 0.16) : Color.white
            let scheme: ColorScheme = dark ? .dark : .light
            let up = Harness(size: CGSize(width: 360, height: 260), scale: 2, presenter: true) {
                B7BottomBarMenu().background(bg).preferredColorScheme(scheme)
            }
            let add = CGPoint(x: 30, y: 246)
            up.pointer(.down, add, at: 1, kind: .mouse)
            up.pointer(.up, add, at: 1.05, kind: .mouse)
            up.run(until: 1.6)
            saveComposite(up, "b7-ov-menu-above-\(dark ? "dark" : "light")")
            let rows = Harness(size: CGSize(width: 420, height: 260), scale: 2, presenter: true) {
                B7ThreadMenus().background(bg).preferredColorScheme(scheme)
            }
            rows.run(until: 0.8)
            var threads = CGPoint(x: 60, y: 48)
            rows.window.graph.root?.forEachNode { n in
                if (n.view as? Text)?.plainString == "Threads", let f = HitTesting.frame(of: n, mirrorWidth: nil) {
                    threads = CGPoint(x: f.midX, y: f.midY)
                }
            }
            rows.pointer(.down, threads, at: 1, kind: .mouse)
            rows.pointer(.up, threads, at: 1.05, kind: .mouse)
            rows.run(until: 1.6)
            saveComposite(rows, "b7-ov-menu-rows22-\(dark ? "dark" : "light")")
        }
    }

    /// B7-DEBUG's symbols, and middle truncation in cells of falling width.
    @Test func debuggerSymbolsAndTruncation() {
        for dark in [true, false] {
            let fg = dark ? Color.white : Color.black
            let h = Harness(size: CGSize(width: 640, height: 300), scale: 2, presenter: true) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        ForEach(DebugToolkitTests.symbols, id: \.self) { n in
                            VStack(spacing: 6) {
                                Image(systemName: n).font(.system(size: 28))
                                Text(n).font(.system(size: 9)).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(width: 96, height: 90)
                        }
                    }
                    ForEach([240, 180, 130, 90], id: \.self) { w in
                        HStack(spacing: 8) {
                            Text("$(PROJECT_DIR)/Sources/Generated/Resources/Assets.xcassets")
                                .truncationMode(.middle).lineLimit(1)
                                .frame(width: CGFloat(w), alignment: .leading).clipped()
                                .background(fg.opacity(0.08))
                            Text("\(w) pt").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(dark ? Color(white: 0.12) : Color.white)
                .foregroundStyle(fg)
                .environment(\.colorScheme, dark ? .dark : .light)
            }
            h.run(until: 1.0)
            save(h, "b7-ov-debug-symbols-\(dark ? "dark" : "light")")
        }
    }

    struct Phases: View {
        let dark: Bool
        let alternating: Bool
        @State private var selection: Set<String> = ["Base SDK"]
        @State private var rows = b7Settings
        @State private var order = [KeyPathComparator(\B7Setting.name)]
        @State private var signing = true

        var body: some View {
            VStack(spacing: 0) {
                Table(rows, selection: $selection, sortOrder: $order) {
                    TableColumn("Setting", value: \.name)
                    TableColumn("Value", value: \.value) { r in Text(r.value) }
                        .width(min: 80, ideal: 200, max: 320)
                    TableColumn("Level") { r in Text("\(r.level)") }
                        .width(60)
                        .alignment(.trailing)
                }
                .alternatingRowBackgrounds(alternating ? .enabled : .disabled)
                .onChange(of: order) { _, new in rows.sort(using: new) }
                .frame(height: 150)
                Table(of: B7Setting.self) {
                    TableColumn("Name") { r in Text(r.name) }
                    TableColumn("Value") { r in Text(r.value) }.width(160)
                } rows: {
                    Section("Signing", isExpanded: $signing) {
                        TableRow(b7Settings[3])
                    }
                    DisclosureTableRow(B7Setting(name: "Search Paths", value: ""), isExpanded: .constant(true)) {
                        TableRow(B7Setting(name: "Header Search Paths", value: "$(SRCROOT)/include"))
                        TableRow(B7Setting(name: "Library Search Paths", value: ""))
                    }
                }
                .tableStyle(.bordered(alternatesRowBackgrounds: false))
                .padding(12)
            }
            .preferredColorScheme(dark ? .dark : .light)
        }
    }

    @Test func tables() {
        for dark in [true, false] {
            for alternating in [false, true] {
                let h = Harness(size: CGSize(width: 560, height: 330), scale: 2, presenter: true) {
                    Phases(dark: dark, alternating: alternating)
                }
                h.run(until: 1.0)
                let name = "b7-ov-table-\(dark ? "dark" : "light")\(alternating ? "-alternating" : "")"
                save(h, name)
                if !alternating {
                    // Reverse the sort with a header click, then widen Setting.
                    h.tap(CGPoint(x: 100, y: 14), at: 1.2, duration: 0.05)
                    h.run(until: 1.5)
                    h.pointer(.down, CGPoint(x: 301, y: 14), at: 1.6, kind: .mouse)
                    for i in 1...6 { h.pointer(.moved, CGPoint(x: 301 + CGFloat(i) * 10, y: 14), at: 1.6 + Double(i) * 0.02, kind: .mouse) }
                    h.pointer(.up, CGPoint(x: 361, y: 14), at: 1.8, kind: .mouse)
                    h.run(until: 2.0)
                    save(h, "\(name)-sorted-resized")
                }
            }
        }
    }

    /// The project editor's symbols (ProjectEditorToolkitTests' list), dark
    /// and light, 8 a row with their names under them.
    @Test func projectEditorSymbols() {
        let names = ProjectEditorToolkitTests.symbols
        for dark in [true, false] {
            let h = Harness(size: CGSize(width: 880, height: 110 * CGFloat((names.count + 7) / 8)), scale: 2, presenter: true) {
                let rows = stride(from: 0, to: names.count, by: 8).map { Array(names[$0..<min($0 + 8, names.count)]) }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows, id: \.self) { row in
                        HStack(spacing: 8) {
                            ForEach(row, id: \.self) { n in
                                VStack(spacing: 6) {
                                    Image(systemName: n).font(.system(size: 28))
                                    Text(n).font(.system(size: 9)).lineLimit(2).multilineTextAlignment(.center)
                                }
                                .frame(width: 102, height: 96)
                            }
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(dark ? Color(white: 0.12) : Color.white)
                .foregroundStyle(dark ? Color.white : Color.black)
                .environment(\.colorScheme, dark ? .dark : .light)
            }
            h.run(until: 1.0)
            save(h, "b7-ov-symbols-\(dark ? "dark" : "light")")
        }
    }
}
