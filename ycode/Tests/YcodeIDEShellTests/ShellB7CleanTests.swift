import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// P-130 (L-157): Product ▸ Clean Build Folder… asks first on the Linux
/// IDE, as the macOS IDE's `confirmCleanBuildFolder`; Clean Build Folder
/// Immediately does not.
@MainActor
@Suite(.serialized) struct ShellB7CleanTests {
    @Test func cleanAsksFirst() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let builds = m.buildCount
        m.perform(.clean)
        #expect(m.menuCoverage.cleanBuildFolder == CleanBuildFolderPrompt.title(scheme: m.scheme ?? m.session.model.displayName))
        #expect(m.menuCoverage.cleanBuildFolder?.hasPrefix("Clean the build folder of \u{201C}") == true)
        #expect(!m.answerCleanBuildFolder(clean: false))
        #expect(m.menuCoverage.cleanBuildFolder == nil)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(m.buildCount == builds)
        m.perform(.clean)
        #expect(m.answerCleanBuildFolder(clean: true))
        for _ in 0..<200 where m.buildCount == builds { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(m.buildCount == builds + 1)
        // ⌥⇧⌘K: no question.
        m.cleanBuildFolderImmediately()
        #expect(m.menuCoverage.cleanBuildFolder == nil)
        for _ in 0..<200 where m.buildCount == builds + 1 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(m.buildCount == builds + 2)
    }
}
