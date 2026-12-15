import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeIDEShell
import YcodeProject

/// B7-F14-TESTS, bug 4, in the Linux IDE: a file dragged in the Project
/// navigator from the app's folder onto the unit tests' folder keeps its
/// app membership (and gets no other), in the project as saved. A macOS
/// App with XCTest unit tests from the New Project generator.
@MainActor
@Suite(.serialized) struct B7F14MembershipDragShellTests {
    @Test func dragIntoTheTestsFolderKeepsTheAppMembership() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("ycode-b7f14-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let d = try #require(ProjectTemplates.find("macos.app"))
        let form = d.makeForm([TemplateOptionID.productName: "Drag", TemplateOptionID.organizationIdentifier: "org.ycode.tests",
                               TemplateOptionID.testingSystem: "XCTest"])
        let project = try ProjectGenerator.create(d, form, in: dir)
        let root = project.deletingLastPathComponent()
        try "struct Model {}\n".write(to: root.appendingPathComponent("Drag/Model.swift"), atomically: true, encoding: .utf8)
        let m = try WorkspaceShellModel(url: project, engine: ScriptedEngine(lines: [], issues: []))
        m.navigatorState.trashBin = .folder(dir.appendingPathComponent("trash"))

        func row(_ title: String) -> NavigatorItem? {
            func walk(_ n: NavigatorItem) -> NavigatorItem? {
                if n.name == title { return n }
                for c in n.children ?? [] { if let f = walk(c) { return f } }
                return nil
            }
            return (m.root.children ?? []).lazy.compactMap(walk).first
        }
        let model = try #require(row("Model.swift"))
        let tests = try #require(row("DragTests"))
        #expect(m.moveNavigatorRows([model.id], to: tests.id) != nil, "\(String(describing: m.navigatorState.lastError))")
        let moved = root.appendingPathComponent("DragTests/Model.swift").path
        #expect(FileManager.default.fileExists(atPath: moved))
        let saved = try PBXProj(contentsOf: project)
        #expect(saved.targetMemberships(ofFile: moved, projectDirectory: root).filter(\.isMember).map(\.name) == ["Drag"])
    }
}
