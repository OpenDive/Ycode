import Foundation
import Testing
@testable import YcodeIDECore
import YcodeXcodebuild

/// B7-ARCHIVE: the Distribute App flow both IDEs draw (`specs/ide/distribution.md`
/// §4), its runner against a throwaway identity and an in-memory App Store
/// Connect, and the Organizer's comment and Trash actions.
@Suite struct DistributionFlowTests {
    func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-distflow-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func flow(in dir: URL, mode: DistributionFlow.Mode = .distribute) throws -> DistributionFlow {
        let archive = try DistributionWalkSupport.syntheticArchive(in: dir)
        return DistributionFlow(archive: try #require(ArchiveContents.read(archive)), mode: mode)
    }

    @Test func methodListAndPages() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        var f = try flow(in: dir)
        #expect(f.rows.map(\.title) == ["App Store Connect", "TestFlight Internal Only", "Release Testing", "Debugging", "Custom"])
        f.enterpriseTeam = true
        #expect(f.rows.count == 6 && f.customMethods.map(\.method) == ["app-store-connect", "release-testing", "enterprise", "debugging"])
        #expect(f.page == .methods && f.nextTitle == "Distribute" && f.uploads)
        // Uploading needs a key.
        #expect(f.blocker != nil && f.next() == .methods)
        f.hasAPIKey = true
        #expect(f.next() == .review && f.nextTitle == "Upload" && f.canGoBack)
        f.back()
        f.choose(.debugging)
        #expect(!f.uploads && f.method == "debugging" && f.next() == .review && f.nextTitle == "Export")
        f.back()
        // Custom: method, destination (App Store Connect only), options, re-sign.
        f.choose(.custom)
        #expect(f.nextTitle == "Next" && f.next() == .customMethod && f.next() == .destination)
        f.destination = "export"
        #expect(!f.uploads && f.next() == .options && f.title == "App Store Connect distribution options")
        f.back(); f.back()
        f.customMethod = "release-testing"
        #expect(f.next() == .options && f.title == "Distribution options" && f.destination == "export")
        f.includeManifest = true
        f.manifestAppURL = "http://example.test/a.ipa"
        #expect(f.blocker == "The manifest's URLs must start with https://.")
        f.manifestAppURL = "https://example.test/a.ipa"; f.manifestDisplayImageURL = "https://example.test/57.png"; f.manifestFullSizeImageURL = "https://example.test/512.png"
        #expect(f.next() == .resign)
        f.automaticSigning = false
        #expect(f.blocker != nil)
        f.manualCertificate = "ABC"
        #expect(f.next() == .review)
        let o = f.exportOptions
        #expect(o["method"] as? String == "release-testing" && o["destination"] as? String == "export" && o["signingStyle"] as? String == "manual")
        #expect(o["signingCertificate"] as? String == "ABC" && (o["manifest"] as? [String: String])?["appURL"] == "https://example.test/a.ipa")
        #expect(o["uploadSymbols"] == nil && o["thinning"] as? String == "<none>")
        // Validate App starts on re-sign.
        let v = try flow(in: dir.appendingPathComponent("v"), mode: .validate)
        #expect(v.page == .resign && v.method == "validation" && !v.canGoBack)
        #expect(DistributionFlow.exportFolderName("Walk", date: Date(timeIntervalSince1970: 0)).hasPrefix("Walk 19"))
    }

    @Test func runnerExportsUploadsAndValidates() async throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let runner = try DistributionWalkSupport.runner(in: dir.appendingPathComponent("signing"), bundlePrefix: "org.ycode.walk")
        var f = try flow(in: dir)
        #expect(f.exportOptions["teamID"] == nil)
        runner.prepare(&f)   // The archive is unsigned: the identities' one team.
        #expect(f.team == DistributionWalkSupport.team && f.hasAPIKey && f.enterpriseTeam)
        f.choose(.releaseTesting)
        guard case .success(let items) = runner.review(f) else { Issue.record("review \(runner.review(f))"); return }
        #expect(items.map(\.name) == ["Walk.app", "Widget.appex"] && items.map(\.profile) == ["Walk Ad Hoc", "Walk Ad Hoc"])
        #expect(items[0].certificate.hasPrefix("Apple Distribution"))
        let out = await runner.run(f, parent: dir.appendingPathComponent("exports")) { _, _ in }
        guard case .exported(let folder) = out else { Issue.record("\(out)"); return }
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Walk.ipa").path))

        f.choose(.appStoreConnect)
        f.hasAPIKey = true
        let up = await runner.run(f, parent: dir) { _, _ in }
        #expect(up == .uploaded(buildUploadID: "WALK-UPLOAD", state: "COMPLETE", build: "1"))
        let asc = try #require(runner.transport as? InMemoryAppStoreConnect)
        #expect(asc.requests.contains { $0.httpMethod == "PUT" && $0.url?.host == "upload.walk.invalid" })

        var v = try flow(in: dir.appendingPathComponent("v"), mode: .validate)
        runner.prepare(&v)
        let sent = asc.requests.count
        guard case .validated = await runner.run(v, parent: dir, progress: { _, _ in }) else { Issue.record("validate"); return }
        #expect(asc.requests.count == sent)   // Validation is local only (§8).
        // Without a key nothing is sent and the run says why.
        var noKey = runner
        noKey.key = nil
        #expect(await noKey.run(f, parent: dir) { _, _ in } == .failed([DistributionValues.Message.uploadNeedsKey]))
    }

    @Test func commentAndTrash() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try DistributionWalkSupport.syntheticArchive(in: dir.appendingPathComponent("Archives"))
        try OrganizerArchiveActions.setComment("Ship it", archive: archive)
        #expect(Organizer.entry(at: archive)?.comment == "Ship it")
        let entry = try #require(Organizer.entry(at: archive))
        #expect(entry.typeText == "iOS App Archive" && entry.isDeviceApp)
        let home = dir.appendingPathComponent("home")
        let moved = try OrganizerArchiveActions.freedesktopTrash(archive, home: home, environment: [:], now: Date(timeIntervalSince1970: 0))
        #expect(moved.path == home.appendingPathComponent(".local/share/Trash/files/Walk.xcarchive").path)
        let info = try String(contentsOf: home.appendingPathComponent(".local/share/Trash/info/Walk.xcarchive.trashinfo"), encoding: .utf8)
        #expect(info.hasPrefix("[Trash Info]\nPath=") && info.contains("DeletionDate="))
        // A second archive of the same name gets a numbered name.
        let again = try DistributionWalkSupport.syntheticArchive(in: dir.appendingPathComponent("Archives"))
        #expect(try OrganizerArchiveActions.freedesktopTrash(again, home: home, environment: [:]).lastPathComponent == "Walk.2.xcarchive")
    }
}
