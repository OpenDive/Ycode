import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
import YcodeXcodebuild
#if os(Linux)
import OVPlatform
#endif

// B7-ARCHIVE walk (OpenViews only), started from ShellDriver:
//
//   YCODE_IDE_B7ARCHIVE=<p>  with HOME pointing at a scratch folder: when a
//                           workspace with a scheme is open, Product ▸
//                           Archive (ycodebuild's archive action, with the
//                           user's SDK copy named by YCODE_USER_SDK); then a
//                           synthetic device archive is added, the Organizer
//                           opens, and in the Light and Dark appearances:
//                           the iOS archive's details (Type iOS App Archive),
//                           Validate App, the row menu with Delete Archive…
//                           and its confirmation (cancelled), the comment
//                           edited; then Distribute App's pages: the method
//                           list, Custom ▸ method, destination, options
//                           (with the manifest), re-sign (manual), review,
//                           export and its result; App Store Connect ▸
//                           review ▸ Upload (to an in-memory App Store
//                           Connect: nothing is sent) and its result;
//                           Validate App's pages. Photographs
//                           <p>-[dark-]b7archive-*.png and prints
//                           "b7archive: …" lines, then "b7archive: ok" or
//                           "b7archive: FAILED …".

#if os(Linux)
@MainActor
enum B7ArchiveDriver {
    static var say: (String) -> Void { ShellDriver.say }

    static func frame(_ name: String) -> CGRect? { OpenViewsAutomation.identifiedFrames(1)[name] }

    static func click(_ name: String, button: Int = 1) async -> Bool {
        guard let f = frame(name) else {
            say("b7archive: no target \(name)")
            return false
        }
        await OpenViewsAutomation.click(at: CGPoint(x: f.midX, y: f.midY), window: 1, button: button)
        await ShellDriver.pause(0.4)
        return true
    }

    static func shot(_ prefix: String, _ name: String) async {
        await ShellDriver.pause(0.6)
        say("b7archive \(name): " + OpenViewsAutomation.screenshot(1, to: "\(prefix)-\(name).png"))
    }

    static func run(_ app: ShellAppModel, prefix: String) async {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            say("b7archive: \(what) \(ok ? "yes" : "NO")")
            if !ok { failures.append(what) }
        }
        let model = app.organizer
        let fm = FileManager.default
        // 1. Product ▸ Archive with the open workspace (a real build).
        if app.workspace?.scheme != nil {
            let started = Date()
            let ok = app.archiveProduct(wait: true)
            say("b7archive: Product ▸ Archive took \(Int(Date().timeIntervalSince(started))) s")
            say("b7archive: archive output tail: \((model.lastArchiveOutput ?? "").split(separator: "\n").suffix(6).joined(separator: " | "))")
            check(ok && model.lastArchiveOutput?.contains("** ARCHIVE SUCCEEDED **") == true, "Product ▸ Archive succeeded")
            if let built = Organizer.archives(in: model.archivesDirectory).first {
                say("b7archive: built archive \(built.url.path) platform \(built.platform ?? "-") type \(built.typeText)")
            }
        }
        // 2. A device archive to distribute, signing with a throwaway identity.
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("b7archive-walk-\(getpid())")
        let dated = model.archivesDirectory.appendingPathComponent("2026-12-10")
        do {
            try fm.createDirectory(at: dated, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: dated.appendingPathComponent("Walk.xcarchive").path) {
                try DistributionWalkSupport.syntheticArchive(in: dated, created: Date().addingTimeInterval(60))
            }
            let runner = try DistributionWalkSupport.runner(in: scratch, bundlePrefix: "org.ycode.walk")
            model.distributionRunner = { runner }
        } catch {
            say("b7archive: FAILED could not prepare: \(error)")
            return
        }
        model.exportParent = scratch.appendingPathComponent("exports")
        if ShellDriver.env["YCODE_IDE_ORGANIZER_REVEAL"] == nil { model.revealInFiles = { say("b7archive: reveal \($0.path)") } }
        app.showOrganizer()
        for _ in 0..<25 where OpenViewsAutomation.windowCount < 2 { await ShellDriver.pause(0.2) }
        check(OpenViewsAutomation.windowCount >= 2, "Organizer window open")
        await ShellDriver.pause(0.8)

        let prefs = Preferences.shared
        let appearance = prefs.appearance
        for dark in [false, true] {
            prefs.appearance = dark ? .dark : .light
            let p = dark ? "dark-b7archive" : "b7archive"
            model.reload()
            model.select(archiveAt: dated.appendingPathComponent("Walk.xcarchive"))
            await ShellDriver.pause(0.5)
            check(model.state.selected?.typeText == "iOS App Archive", "\(p) Type iOS App Archive")
            check(model.canDistribute && model.canValidate, "\(p) Distribute App and Validate App enabled")
            let texts = Set(OpenViewsAutomation.texts(1).map(\.text))
            check(texts.contains(OrganizerState.validateTitle) && texts.contains("iOS App Archive"), "\(p) details drawn")
            await shot(prefix, "\(p)-organizer")
            // The row menu and Delete's confirmation (cancelled).
            if let row = model.state.selectedRow {
                _ = await click("organizer row \(row)")
                _ = await click("organizer row \(row)", button: 3)
                await ShellDriver.pause(0.6)
                let menu = OpenViewsAutomation.texts(1).filter(\.inPopup).map(\.text)
                // Some SDL builds open no popup windows: then the menu is not
                // judged (the model's Delete is checked just below).
                if menu.isEmpty { say("b7archive: \(p) row menu: no popup opened (the SDL build draws no popups)") } else {
                    check(menu.contains(OrganizerState.deleteTitle), "\(p) row menu has \(OrganizerState.deleteTitle)")
                }
                await shot(prefix, "\(p)-row-menu")
                OpenViewsAutomation.press(.escape, window: 1)
                await ShellDriver.pause(0.3)
                model.requestDelete(row: row)
                check(model.pendingDelete != nil, "\(p) Delete Archive… asks first")
                await shot(prefix, "\(p)-delete-confirm")
                model.cancelDelete()
                await ShellDriver.pause(0.3)
            }
            // The comment, edited.
            check(model.setComment(dark ? "Night build" : "Release candidate"), "\(p) comment saved")
            check(Organizer.entry(at: dated.appendingPathComponent("Walk.xcarchive"))?.comment == (dark ? "Night build" : "Release candidate"), "\(p) comment in Info.plist")
            await shot(prefix, "\(p)-comment")

            // Distribute App: the method list.
            check(await click("organizer distribute"), "\(p) Distribute App clicked")
            await ShellDriver.pause(0.4)
            guard let d = model.distribution else {
                check(false, "\(p) sheet open")
                continue
            }
            check(OpenViewsAutomation.texts(1).contains { $0.text == "Select a method for distribution" }, "\(p) method page drawn")
            await shot(prefix, "\(p)-methods")
            // Custom: method, options, re-sign, review, export.
            _ = await click("distribute method Custom")
            check(d.flow.preset == .custom, "\(p) Custom chosen")
            _ = await click("distribute next")
            check(d.flow.page == .customMethod, "\(p) Custom ▸ method page")
            _ = await click("distribute choice app-store-connect")
            _ = await click("distribute next")
            check(d.flow.page == .destination, "\(p) destination page")
            await shot(prefix, "\(p)-destination")
            _ = await click("distribute back")
            _ = await click("distribute choice release-testing")
            await shot(prefix, "\(p)-custom-method")
            _ = await click("distribute next")
            check(d.flow.page == .options, "\(p) options page")
            d.update {
                $0.includeManifest = true
                $0.manifestAppURL = "https://example.test/Walk.ipa"
                $0.manifestDisplayImageURL = "https://example.test/57.png"
                $0.manifestFullSizeImageURL = "https://example.test/512.png"
            }
            await shot(prefix, "\(p)-options")
            _ = await click("distribute next")
            check(d.flow.page == .resign, "\(p) re-sign page")
            let certificate = d.certificates.first?.hash
            d.update { $0.automaticSigning = false; $0.manualCertificate = certificate }
            await shot(prefix, "\(p)-resign")
            _ = await click("distribute next")
            check(d.flow.page == .review, "\(p) review page")
            if case .failure(let e)? = d.review { say("b7archive: review error \(e)") }
            await shot(prefix, "\(p)-review")
            d.advance(wait: true)
            await ShellDriver.pause(0.4)
            if case .exported(let url)? = d.flow.outcome {
                let files = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
                say("b7archive: exported \(url.lastPathComponent): \(files)")
                check(files.contains("Walk.ipa") && files.contains("manifest.plist") && files.contains("DistributionSummary.plist"), "\(p) export folder")
            } else {
                check(false, "\(p) export succeeded (\(String(describing: d.flow.outcome)))")
            }
            await shot(prefix, "\(p)-export-result")
            _ = await click("distribute next")
            check(model.distribution == nil && model.state.selected?.status == "Exported", "\(p) status Exported")

            // App Store Connect: review, then Upload to the in-memory service.
            await ShellDriver.pause(0.8)
            _ = await click("organizer distribute")
            for _ in 0..<20 where frame("distribute method App Store Connect") == nil { await ShellDriver.pause(0.2) }
            if let d = model.distribution {
                _ = await click("distribute method App Store Connect")
                _ = await click("distribute next")
                check(d.flow.page == .review, "\(p) App Store Connect review")
                await shot(prefix, "\(p)-asc-review")
                d.advance(wait: true)
                await ShellDriver.pause(0.4)
                if case .uploaded(let id, let state, _)? = d.flow.outcome { check(id == "WALK-UPLOAD" && state == "COMPLETE", "\(p) uploaded (in memory)") } else {
                    check(false, "\(p) upload (\(String(describing: d.flow.outcome)))")
                }
                await shot(prefix, "\(p)-asc-result")
                _ = await click("distribute next")
            }
            // Validate App.
            await ShellDriver.pause(0.8)
            check(await click("organizer validate"), "\(p) Validate App clicked")
            for _ in 0..<20 where frame("distribute next") == nil { await ShellDriver.pause(0.2) }
            if let d = model.distribution {
                check(d.flow.page == .resign, "\(p) Validate starts at re-sign")
                await shot(prefix, "\(p)-validate-resign")
                _ = await click("distribute next")
                await shot(prefix, "\(p)-validate-review")
                d.advance(wait: true)
                await ShellDriver.pause(0.4)
                if case .validated? = d.flow.outcome { check(true, "\(p) validated") } else { check(false, "\(p) validated (\(String(describing: d.flow.outcome)))") }
                await shot(prefix, "\(p)-validate-result")
                _ = await click("distribute next")
            }
        }
        prefs.appearance = appearance
        try? fm.removeItem(at: scratch)
        say(failures.isEmpty ? "b7archive: ok" : "b7archive: FAILED \(failures)")
    }
}
#endif
