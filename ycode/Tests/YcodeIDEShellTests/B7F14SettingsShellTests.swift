import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeIDEShell
import YcodePlist
import YcodeProject

/// B7-F14-SETTINGS (beta 7 fix round) on the Linux shell, one to one with
/// `B7F14SettingsUITests`: the target list keeps the tab, the jump bar
/// names the selection, Levels shows the platform defaults and tints the
/// winner, Build Rules show file type names and an editable Process, the
/// capability library has its own text and badges, and a project's Name.
@MainActor
@Suite(.serialized) struct B7F14SettingsShellTests {
    /// A macOS app with a unit-test target in a temporary folder.
    func sample() throws -> (ProjectEditorShellModel, URL, URL) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("b7f14-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // `ycode new`'s path: an app with unit-test and UI-test targets.
        #expect(NewProjectCLI.run(["--template", "App", "--platform", "macOS", "--name", "Parity", "--org", "org.ycode.tests",
                                   "--option", "testingSystem=Swift Testing", dir.path], out: { _ in }) == 0)
        let proj = try #require(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .first { $0.pathExtension == "xcodeproj" })
        let e = ProjectEditorShellModel(path: proj.path, proj: try PBXProj(contentsOf: proj.appendingPathComponent("project.pbxproj")))
        return (e, proj, dir)
    }

    // MARK: Item 3

    @Test func anotherTargetKeepsTheTab() throws {
        let (e, _, dir) = try sample()
        defer { try? FileManager.default.removeItem(at: dir) }
        let targets = e.sidebarRows.compactMap(\.target)
        try #require(targets.count >= 2)
        e.select(target: targets[0], tab: .general)
        e.select(target: targets[1])
        #expect(e.tab == .general)
        e.select(target: nil)
        #expect(e.tab == .info)
        e.select(target: targets[0])
        #expect(e.tab == .general)
        e.select(tab: .buildRules)
        e.select(target: targets[1])
        #expect(e.tab == .buildRules)
        #expect(ProjectEditorChrome.tabAfterSelecting(isTarget: true, wasTarget: false, current: "Info", lastTargetTab: nil, lastProjectTab: nil,
                                                      available: ["General", "Info"]) == "General")
        // Build Settings means the same on both: it stays.
        e.select(target: nil, tab: .buildSettings)
        e.select(target: targets[0])
        #expect(e.tab == .buildSettings)
    }

    // MARK: Item 8

    @Test func jumpBarNamesTheSelection() throws {
        let (e, proj, dir) = try sample()
        defer { try? FileManager.default.removeItem(at: dir) }
        let name = proj.deletingPathExtension().lastPathComponent
        let target = try #require(e.sidebarRows.compactMap(\.target).first)
        e.select(target: target)
        #expect(e.jumpBarItems == [name, target])
        e.select(target: nil)
        #expect(e.jumpBarItems == [name, name])
        // The path before it is only the project's own item.
        #expect(WorkspaceShellModel.jumpPathSkip(proj.path, count: 2) == 1 && WorkspaceShellModel.jumpPathSkip("/a/b.swift", count: 3) == 0)
        #expect(FileInspectorIdentity.name(for: proj) == name)
        #expect(FileInspectorIdentity.fileName(forTypedName: "Other", of: proj) == "Other.xcodeproj")
        #expect(FileInspectorIdentity.fileName(forTypedName: "Other.xcodeproj", of: proj) == "Other.xcodeproj")
    }

    // MARK: Item 2

    @Test func levelsShowDefaultsAndTheWinner() throws {
        let (e, _, dir) = try sample()
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = try #require(e.sidebarRows.compactMap(\.target).first)
        e.select(target: target, tab: .buildSettings)
        e.setFilter(.all)
        e.setSettingsView(.levels)
        let table = e.settingsTable
        #expect(table.columns.last?.id == "defaults" && table.columns.last?.title == "macOS Default")
        let sections = table.lines.compactMap { if case .section(let s) = $0 { s } else { nil } }
        #expect(sections.contains("Architectures") && sections.contains("Deployment"))
        // Some setting wins in the defaults column.
        // Basic lists settings no level assigns: their platform default wins.
        e.setFilter(.basic)
        let basic = e.settingsTable
        let settings = basic.lines.filter { if case .setting = $0 { true } else { false } }
        #expect(settings.contains { e.settingsCellIsProviding($0, column: "defaults", in: basic) })
        #expect(BuildSettingsTable.winningCellIsTinted && !BuildSettingsTable.winningCellOutlined)
    }

    // MARK: Item 5

    @Test func buildRulesShowFileTypeNames() throws {
        let (e, _, dir) = try sample()
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = try #require(e.sidebarRows.compactMap(\.target).first)
        e.select(target: target, tab: .buildRules)
        let system = e.ruleEntries.filter(\.isSystem)
        #expect(system.count == 42)
        #expect(system.allSatisfy { !e.ruleProcessTitle($0).contains("sourcecode.") && !e.ruleProcessTitle($0).hasPrefix("Process:") })
        #expect(system.contains { e.ruleProcessTitle($0) == "Swift source files" })
        // Every system rule's file type has a name.
        #expect(SystemBuildRules.all.allSatisfy { BuildRuleFileTypes.names[$0.fileType] != nil })
        let id = try #require(e.addBuildRule())
        let rule = try #require(e.ruleEntries.first { $0.id == id })
        #expect(rule.isEditable && e.ruleProcessTitle(rule) == BuildRuleFileTypes.patternTitle)
        e.setRuleProcess(id, title: "Swift source files")
        #expect(e.model.buildRuleFileType(id) == "sourcecode.swift")
        #expect(e.ruleEntries.first { $0.id == id }?.processTitle == "Swift source files")
        #expect(BuildRuleCard.labels == ["Name", "Process", "Using"] && BuildRuleCard.addRowTitle == "Add Build Rule")
    }

    // MARK: Item 6

    @Test func capabilityLibraryHasOwnTextAndBadges() {
        let everything = CapabilityCatalog.library(platforms: ["macOS"]) + CapabilityCatalog.library(platforms: ["iOS"])
        var texts: [String: String] = [:]
        for d in everything { texts[d.name] = CapabilityCatalog.detailText(d) }
        #expect(texts.values.allSatisfy { !$0.isEmpty })
        #expect(Set(texts.values).count == texts.count)
        // Every listed-only capability's glyph is one OpenViews draws (no
        // shared fallback glyph for them).
        for d in CapabilityCatalog.listedOnly {
            #expect(ProjectEditorMetrics.capabilitySymbol(d) == CapabilityCatalog.badge(d).symbol, "\(d.name)")
        }
        #expect(Set(everything.map { CapabilityCatalog.badge($0).color }).count >= 5)
    }
}
