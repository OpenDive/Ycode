import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeIDEShell
import YcodeXcodebuild

/// B7-ARCHIVE on Linux (`specs/ide/distribution.md`): the Organizer's iOS
/// archive (Distribute App, Validate App, comment, Delete Archive…) and the
/// Distribute App sheet's model, with a throwaway identity and an in-memory
/// App Store Connect; Product ▸ Archive's command line.
@MainActor
struct B7ArchiveShellTests {
    func setUp() throws -> (OrganizerShellModel, URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7archive-shell-\(UUID().uuidString)").resolvingSymlinksInPath()
        let day = root.appendingPathComponent("Archives/2026-12-10")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let archive = try DistributionWalkSupport.syntheticArchive(in: day)
        let m = OrganizerShellModel(archivesDirectory: root.appendingPathComponent("Archives"))
        let runner = try DistributionWalkSupport.runner(in: root.appendingPathComponent("signing"), bundlePrefix: "org.ycode.walk")
        m.distributionRunner = { runner }
        m.exportParent = root.appendingPathComponent("exports")
        m.trash = { try OrganizerArchiveActions.freedesktopTrash($0, home: root.appendingPathComponent("home"), environment: [:]) }
        m.reload()
        m.select(archiveAt: archive)
        return (m, root, archive)
    }

    @Test func organizerCommentAndDelete() throws {
        let (m, root, archive) = try setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(m.state.selected?.typeText == "iOS App Archive" && m.canDistribute && m.canValidate)
        #expect(m.setComment("Release candidate") && Organizer.entry(at: archive)?.comment == "Release candidate")
        #expect(m.state.detailRows.contains { $0 == ("Comment", "Release candidate") })
        m.requestDelete()
        #expect(m.pendingDelete?.url.standardizedFileURL.path == archive.standardizedFileURL.path)
        m.cancelDelete()
        #expect(m.pendingDelete == nil && FileManager.default.fileExists(atPath: archive.path))
        m.requestDelete()
        let moved = try #require(m.confirmDelete())
        #expect(moved.path.hasPrefix(root.appendingPathComponent("home").path) && m.state.rows.isEmpty)
    }

    @Test func distributeExportUploadValidate() throws {
        let (m, root, archive) = try setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        // Custom ▸ Release Testing ▸ options ▸ re-sign ▸ review ▸ Export.
        let d = try #require(m.presentDistribution())
        #expect(d.flow.page == .methods && d.flow.hasAPIKey)
        d.update { $0.choose(.custom) }
        d.advance()
        d.update { $0.customMethod = "release-testing" }
        d.advance()
        #expect(d.flow.page == .options)
        d.advance()
        #expect(d.flow.page == .resign && !d.certificates.isEmpty)
        d.advance()
        #expect(d.flow.page == .review)
        guard case .success(let items)? = d.review else { Issue.record("review \(String(describing: d.review))"); return }
        #expect(items.map(\.name) == ["Walk.app", "Widget.appex"])
        d.advance(wait: true)
        guard case .exported(let folder)? = d.flow.outcome else { Issue.record("\(String(describing: d.flow.outcome))"); return }
        #expect(folder.deletingLastPathComponent().standardizedFileURL.path == m.exportParent.standardizedFileURL.path)
        d.advance()
        #expect(m.distribution == nil && m.state.selected?.status == "Exported")
        // App Store Connect ▸ Upload, to the in-memory service.
        let u = try #require(m.presentDistribution())
        u.advance()
        #expect(u.flow.page == .review && u.flow.nextTitle == "Upload")
        u.advance(wait: true)
        #expect(u.flow.outcome == .uploaded(buildUploadID: "WALK-UPLOAD", state: "COMPLETE", build: "1"))
        u.advance()
        #expect(m.statuses[archive.standardizedFileURL.path] == "Uploaded")
        // Validate App.
        let v = try #require(m.presentDistribution(.validate))
        #expect(v.flow.page == .resign)
        v.advance()
        v.advance(wait: true)
        guard case .validated? = v.flow.outcome else { Issue.record("\(String(describing: v.flow.outcome))"); return }
    }

    @Test func archiveCommandUsesTheUserSDKOnLinux() throws {
        let sdk = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7archive-sdk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: sdk) }
        try FileManager.default.createDirectory(at: sdk.appendingPathComponent("Platforms/iPhoneSimulator.platform"), withIntermediateDirectories: true)
        let proj = URL(fileURLWithPath: "/work/App.xcodeproj")
        let mac = ArchiveCommand.invocation(container: proj, scheme: "App", environment: [:], linux: false)
        #expect(mac.arguments == ["-project", "/work/App.xcodeproj", "-scheme", "App", "archive"] && mac.note == nil)
        let sim = ArchiveCommand.invocation(container: proj, scheme: "App", environment: ["YCODE_USER_SDK": sdk.path, "YCODE_LD64": "/x/ld64.lld"], linux: true)
        #expect(sim.arguments.contains("generic/platform=iOS Simulator") && sim.arguments.contains("SDKROOT=iphonesimulator"))
        #expect(sim.arguments.last == "archive" && sim.environment["DEVELOPER_DIR"] == sdk.path && sim.note != nil)
        #expect(sim.arguments.contains { $0.hasPrefix("OTHER_LDFLAGS=-fuse-ld=lld --ld-path=/x/ld64.lld") })
        try FileManager.default.createDirectory(at: sdk.appendingPathComponent("Platforms/iPhoneOS.platform"), withIntermediateDirectories: true)
        let dev = ArchiveCommand.invocation(container: proj, scheme: "App", environment: ["YCODE_USER_SDK": sdk.path], linux: true)
        #expect(dev.arguments.contains("generic/platform=iOS") && dev.arguments.contains("SDKROOT=iphoneos") && dev.note == nil)
    }
}
