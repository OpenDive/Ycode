import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeUI
import YcodeXcodebuild

private let worktreeYcode = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// B7-ARCHIVE on macOS (`specs/ide/distribution.md`): the Organizer for an
/// iOS archive (Type, Validate App, comment, Delete Archive) and every page
/// of the Distribute App and Validate App sheet, run with a throwaway
/// identity and an in-memory App Store Connect (nothing is sent). Windows
/// stay off the displays (the offscreen guard); pictures go to
/// `.build-ide/b7-shots/mac-b7-archive-*.png`.
@MainActor
@Suite(.serialized) struct B7ArchiveUITests {
    func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    func shot(_ v: NSView, _ name: String) {
        let dir = worktreeYcode.appendingPathComponent(".build-ide/b7-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("mac-b7-archive-\(name).png"))
    }

    /// The Organizer in an offscreen window with the synthetic iOS archive.
    func organizer(dark: Bool) throws -> (OrganizerController, NSWindow, URL, URL) {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-archive-\(UUID().uuidString)").resolvingSymlinksInPath()
        let archives = root.appendingPathComponent("Archives/2026-12-10")
        try FileManager.default.createDirectory(at: archives, withIntermediateDirectories: true)
        let archive = try DistributionWalkSupport.syntheticArchive(in: archives)
        let org = OrganizerController(archivesDirectory: root.appendingPathComponent("Archives"))
        let runner = try DistributionWalkSupport.runner(in: root.appendingPathComponent("signing"), bundlePrefix: "org.ycode.walk")
        org.distributionRunner = { runner }
        let w = NSWindow(contentViewController: org)
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.setContentSize(NSSize(width: 900, height: 552))
        w.orderFront(nil)
        org.select(archiveAt: archive)
        pump()
        return (org, w, root, archive)
    }

    /// The run goes on in a task that reports on the main actor: the test
    /// suspends (a nested run loop cannot run main-actor jobs) until it ends.
    func finishRun(_ s: DistributeAppSheetController) async {
        for _ in 0..<600 where s.flow.page == .progress { try? await Task.sleep(for: .milliseconds(50)) }
        pump()
    }

    func sheetWindow(_ s: DistributeAppSheetController, dark: Bool) -> NSWindow {
        let w = NSWindow(contentViewController: s)
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.setContentSize(DistributeAppSheetController.size)
        w.orderFront(nil)
        pump()
        return w
    }

    @Test(arguments: [false, true]) func organizerForAnIOSArchive(dark: Bool) throws {
        let (org, w, root, archive) = try organizer(dark: dark)
        defer { w.close(); try? FileManager.default.removeItem(at: root) }
        let d = dark ? "dark" : "light"
        #expect(org.detailRows.contains { $0 == ("Type", "iOS App Archive") })
        #expect(org.distributeButton.isEnabled && org.validateButton.isEnabled && !org.validateButton.isHidden)
        // The comment is written into the archive's Info.plist.
        #expect(org.setComment("Release candidate"))
        #expect(Organizer.entry(at: archive)?.comment == "Release candidate" && org.commentField.stringValue == "Release candidate")
        shot(w.contentView!, "organizer-\(d)")
        // Delete Archive…: without a window on screen nothing happens until
        // it is confirmed; then the archive goes to the Trash.
        #expect(org.deleteArchive() == nil)
        if dark {
            let home = root.appendingPathComponent("home")
            org.trash = { try OrganizerArchiveActions.freedesktopTrash($0, home: home, environment: [:]) }
            let moved = try #require(org.deleteArchive(confirmed: true))
            #expect(!FileManager.default.fileExists(atPath: archive.path) && org.rows.isEmpty && moved.path.hasPrefix(home.path))
        }
    }

    @Test(arguments: [false, true]) func distributeAppCustomExport(dark: Bool) async throws {
        let (org, w, root, _) = try organizer(dark: dark)
        defer { w.close(); try? FileManager.default.removeItem(at: root) }
        let d = dark ? "dark" : "light"
        let s = try #require(org.presentDistribution())
        s.exportParent = root.appendingPathComponent("exports")
        let sw = sheetWindow(s, dark: dark)
        defer { sw.close() }
        #expect(s.header.stringValue == "Select a method for distribution")
        #expect(s.methodRows.map(\.row.title) == ["App Store Connect", "TestFlight Internal Only", "Release Testing", "Enterprise", "Debugging", "Custom"])
        #expect(s.nextButton.title == "Distribute" && s.backButton.isHidden)
        shot(sw.contentView!, "methods-\(d)")
        s.choose(.custom)
        #expect(s.nextButton.title == "Next")
        s.advance()
        #expect(s.flow.page == .customMethod)
        shot(sw.contentView!, "custom-method-\(d)")
        s.advance()
        #expect(s.flow.page == .destination)
        shot(sw.contentView!, "destination-\(d)")
        s.backClicked()
        s.update { $0.customMethod = "release-testing" }
        s.advance()
        #expect(s.flow.page == .options && s.header.stringValue == "Distribution options")
        s.update {
            $0.includeManifest = true
            $0.manifestAppURL = "http://insecure.test/Walk.ipa"
        }
        #expect(!s.nextButton.isEnabled)
        s.update {
            $0.manifestAppURL = "https://example.test/Walk.ipa"
            $0.manifestDisplayImageURL = "https://example.test/57.png"
            $0.manifestFullSizeImageURL = "https://example.test/512.png"
        }
        #expect(s.nextButton.isEnabled)
        shot(sw.contentView!, "options-\(d)")
        s.advance()
        #expect(s.flow.page == .resign)
        s.update { $0.automaticSigning = false }
        #expect(!s.nextButton.isEnabled)
        let cert = try #require(s.runner.signing.environment().identities.first { $0.identity.kind == "Apple Distribution" })
        s.update { $0.manualCertificate = cert.identity.hash }
        shot(sw.contentView!, "resign-\(d)")
        s.advance()
        #expect(s.flow.page == .review && s.nextButton.title == "Export")
        guard case .success(let items)? = s.review else { Issue.record("review: \(String(describing: s.review))"); return }
        #expect(items.map(\.name) == ["Walk.app", "Widget.appex"] && items[0].profile == "Walk Ad Hoc")
        shot(sw.contentView!, "review-\(d)")
        s.advance()
        await finishRun(s)
        #expect(s.flow.page == .result && s.header.stringValue == "Export complete")
        guard case .exported(let folder)? = s.flow.outcome else { Issue.record("outcome \(String(describing: s.flow.outcome))"); return }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(files == ["DistributionSummary.plist", "ExportOptions.plist", "Packaging.log", "Walk.ipa", "manifest.plist"])
        #expect(folder.lastPathComponent.hasPrefix("Walk 20"))
        shot(sw.contentView!, "export-result-\(d)")
        s.advance()
        #expect(org.selected?.status == "Exported" && org.distributionSheet == nil)
    }

    @Test(arguments: [false, true]) func distributeAppUploadAndValidate(dark: Bool) async throws {
        let (org, w, root, _) = try organizer(dark: dark)
        defer { w.close(); try? FileManager.default.removeItem(at: root) }
        let d = dark ? "dark" : "light"
        let s = try #require(org.presentDistribution())
        let sw = sheetWindow(s, dark: dark)
        s.choose(.appStoreConnect)
        s.advance()
        #expect(s.flow.page == .review && s.nextButton.title == "Upload")
        shot(sw.contentView!, "asc-review-\(d)")
        s.advance()
        await finishRun(s)
        #expect(s.flow.page == .result)
        guard case .uploaded(let id, let state, let build)? = s.flow.outcome else { Issue.record("outcome \(String(describing: s.flow.outcome))"); return }
        #expect(id == "WALK-UPLOAD" && state == "COMPLETE" && build == "1")
        let asc = try #require(s.runner.transport as? InMemoryAppStoreConnect)
        #expect(asc.requests.map { $0.url?.host ?? "" }.allSatisfy { $0 == "api.appstoreconnect.apple.com" || $0 == "upload.walk.invalid" })
        shot(sw.contentView!, "asc-result-\(d)")
        s.advance()
        sw.close()
        #expect(org.selected?.status == "Uploaded")
        // Validate App: re-sign, review, Validate.
        let v = try #require(org.presentDistribution(.validate))
        let vw = sheetWindow(v, dark: dark)
        defer { vw.close() }
        #expect(v.flow.page == .resign && v.backButton.isHidden)
        shot(vw.contentView!, "validate-resign-\(d)")
        v.advance()
        #expect(v.nextButton.title == "Validate")
        shot(vw.contentView!, "validate-review-\(d)")
        v.advance()
        await finishRun(v)
        guard case .validated? = v.flow.outcome else { Issue.record("outcome \(String(describing: v.flow.outcome))"); return }
        shot(vw.contentView!, "validate-result-\(d)")
        v.advance()
        #expect(org.selected?.status == "Validated")
    }
}
