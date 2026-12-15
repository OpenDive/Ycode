import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeIDEShell
import YcodePlist
import YcodeProject

/// B7-F15-CAPLIB on the Linux shell, one to one with `B7F15CapLibUITests`:
/// the library's filter ("No Matches", Return adds), the first row
/// selected on open, the rounded selection fill's colours, the detail's own
/// description, and adding any row, the first included. The panel inside
/// the workspace window is the `YCODE_IDE_B7F15CAPLIB` walk's.
@MainActor
@Suite(.serialized) struct B7F15CapLibShellTests {
    @Test func theFirstRowIsSelectedAndAddsWithReturn() throws {
        let s = try ProjectEditorSample()
        defer { s.remove() }
        let e = s.editor
        e.select(tab: .signing)
        e.capabilityLibraryFilter = ""
        let library = e.showCapabilityLibrary()
        let first = try #require(library.items.first)
        #expect(library.platforms == ["macOS"] && first.name == "Account Creation Requires Phone Number")
        #expect(library.selected == first && library.canAdd)
        // Return in the filter adds the selection (`ProjectEditorCapabilityLibrary.onSubmit`).
        #expect(library.add())
        #expect(e.capabilityLibrary == nil, "adding closes the library")
        #expect(e.capabilities.map(\.name).contains(first.name))
        let target = try #require(e.selectedTarget)
        let ents = e.model.entitlements(target: target, configuration: e.signingConfiguration).map(\.key)
        #expect(ents.contains("com.apple.developer.authentication-services.account-creation-requires-phone-number"))
        // A double-click adds the row it is on (a privacy capability).
        let again = e.showCapabilityLibrary()
        let camera = try #require(again.items.first { $0.name == "Camera" })
        again.selected = camera
        #expect(again.add(camera))
        #expect(e.capabilities.map(\.name).contains("Camera"))
        #expect(try s.roundTrips())
        // The added first row shows as added and can't be added again.
        let third = e.showCapabilityLibrary()
        #expect(third.isPresent(first) && !third.add(first))
        e.closeCapabilityLibrary()
    }

    @Test func theFilterShowsNoMatchesWhenNothingMatches() throws {
        let s = try ProjectEditorSample()
        defer { s.remove() }
        let e = s.editor
        e.select(tab: .signing)
        e.capabilityLibraryFilter = ""
        let library = e.showCapabilityLibrary()
        library.setFilter("zzzz")
        #expect(library.items.isEmpty && library.selected == nil && !library.canAdd)
        #expect(CapabilityCatalog.noMatchesText == "No Matches")
        library.setFilter("Hard")
        #expect(library.items.map(\.name) == ["Hardened Runtime"] && library.selected?.name == "Hardened Runtime")
        // The filter is kept for the next opening.
        e.closeCapabilityLibrary()
        #expect(e.showCapabilityLibrary().filter == "Hard")
        e.capabilityLibrary?.setFilter("")
        e.closeCapabilityLibrary()
    }

    @Test func selectionFillDetailAndGlyphsMatchTheMacIDE() {
        // The rounded fill, not the accent: #2E4661 in dark (§5), 10 pt in.
        #expect(CapabilityCatalog.selectionFill(dark: true) == 0x2E4661 && CapabilityCatalog.selectionInset == 10)
        #expect(CapabilityCatalog.selectionFill(dark: false) != CapabilityCatalog.selectionFill(dark: true))
        // Every row's own description; the badges aren't mostly blue.
        for platform in ["macOS", "iOS"] {
            let items = CapabilityCatalog.library(platforms: [platform])
            #expect(items.allSatisfy { !CapabilityCatalog.detailText($0).isEmpty })
            let blue = items.filter { [0x0A84FF, 0x007AFF, 0x5856D6, 0x64D2FF].contains(CapabilityCatalog.badge($0).color) }
            #expect(blue.count * 3 < items.count, "\(platform): \(blue.count) blue of \(items.count)")
            // Every row but those whose payload no public page gives can be added.
            #expect(items.filter { !$0.canAdd }.allSatisfy { CapabilityCatalog.payloadUnknown.contains($0.name) })
        }
    }
}
