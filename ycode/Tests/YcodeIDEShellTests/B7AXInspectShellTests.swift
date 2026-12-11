import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// B7-AXINSPECT on the Linux IDE's model: Ycode ▸ Open Developer Tool ▸
/// Accessibility Inspector opens the window's scene with or without a
/// workspace, and the window's model drives the shared core over the
/// sample (`AXFixtureSource`), as the macOS window does
/// (`B7AXInspectUITests`).
@MainActor
@Suite(.serialized) struct B7AXInspectShellTests {
    static func app() -> ShellAppModel {
        ShellAppModel(recentProjects: RecentProjects(defaults: UserDefaults(suiteName: "b7-axinspect-\(UUID().uuidString)")!),
                      engine: { ScriptedEngine(lines: [], issues: []) })
    }

    static func wait(_ cond: () -> Bool) async {
        for _ in 0..<200 where !cond() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    @Test func menuItemOpensTheWindow() async throws {
        ShellAXInspector.reset()
        ShellAXInspector.makeSource = { AXFixtureSource() }
        defer {
            ShellAXInspector.reset()
            ShellAXInspector.makeSource = { AXInspectorSources.standard() }
        }
        let app = Self.app()
        var opened: [String] = []
        app.openWindow = { opened.append($0) }
        let item = try B7CarryShellTests.item(AXInspectorConstants.menuAction)
        #expect(item.title == "Accessibility Inspector")
        // Enabled with only Welcome open.
        #expect(app.workspace == nil && ShellMenuModel.isEnabled(item, app: app))
        ShellMenuModel.perform(item, app: app)
        #expect(opened == [ShellAppModel.accessibilityInspectorWindowID] && ShellAXInspector.shared.wantsWindow)
        let m = ShellAXInspector.shared
        await Self.wait { m.core.snapshot != nil }
        #expect(m.core.target == AXFixtureSource.target && m.revision > 0)
        // The same model when chosen again.
        ShellMenuModel.perform(item, app: app)
        #expect(ShellAXInspector.shared === m && opened.count == 2)
    }

    @Test func windowModelDrivesTheCore() async {
        let source = AXFixtureSource()
        let m = ShellAXInspectorModel(source: source)
        m.refresh()
        await Self.wait { m.core.snapshot != nil }
        let r0 = m.revision
        m.core.select("distance")
        #expect(m.revision > r0)
        m.perform(.activate)
        await Self.wait { m.core.status.hasPrefix("Activate") }
        #expect(m.core.status == "Activate: Slider \u{201C}Distance\u{201D}")
        m.runAudit()
        await Self.wait { !m.core.runs.isEmpty }
        #expect(m.core.runs.first?.name == "Audit 1")
        m.set(.grayscale, on: true)
        await Self.wait { m.core.settings.isOn(.grayscale) }
        m.setContentSize(.extraLarge)
        await Self.wait { m.core.settings.contentSize == .extraLarge }
        #expect(await source.sent == [["ui", "color-filter", "grayscale"], ["ui", "content_size", "extra-large"]])
        m.choose(AXFixtureSource.target)
        await Self.wait { m.core.runs.isEmpty == false }
        #expect(m.core.runs.count == 1)
    }

    @Test func standardSourceWithoutSimulators() async {
        // Without the sample and without a live source: nothing to inspect.
        let saved = AXInspectorSources.live
        AXInspectorSources.live = nil
        defer { AXInspectorSources.live = saved }
        if !AXFixtureSource.isRequested {
            let s = AXInspectorSources.standard()
            #expect(await s.targets().isEmpty)
        }
        AXInspectorSources.live = { AXFixtureSource() }
        #expect(await AXInspectorSources.standard().targets() == [AXFixtureSource.target])
    }
}
