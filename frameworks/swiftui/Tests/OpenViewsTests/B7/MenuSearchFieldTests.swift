import Foundation
import OVPlatform
import Testing
#if OPENVIEWS_RENAMED
@testable import OpenViewsCore
@testable import OpenViews
#else
@testable import SwiftUICore
@testable import SwiftUI
#endif

// Beta 7 (a beta 6 leftover asked by B6-TABS): `Menu` with a search field
// row (`menuSearchField(text:prompt:)`, OpenViews API).

@MainActor
final class MenuSearchProbe {
    var query = ""
    var chosen: [String] = []
}

struct SearchMenuView: View {
    let probe: MenuSearchProbe
    @State private var query = ""

    var body: some View {
        Menu {
            Button("Alpha") { probe.chosen.append("Alpha") }
            Button("Beta") { probe.chosen.append("Beta") }
            Button("Alphabet") { probe.chosen.append("Alphabet") }
            Button("Gamma") { probe.chosen.append("Gamma") }
        } label: {
            Text("Items")
        }
        .menuSearchField(text: Binding(get: { query }, set: { query = $0; probe.query = $0 }), prompt: Text("Filter"))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

@MainActor
@Suite("Beta 7: menu search field")
struct MenuSearchFieldTests {
    func typeInPopup(_ h: CommandsHarness, _ text: String, at t: TimeInterval) {
        guard let p = h.popups.last else { Issue.record("no pop-up"); return }
        var time = t
        for c in text {
            h.backend.post(.key(KeyEvent(window: p.platform.id, key: .character(Character(c.lowercased())), timestamp: time)), at: time)
            h.backend.post(.textInput(TextInputEvent(window: p.platform.id, text: String(c), timestamp: time)), at: time)
            time += 0.05
        }
        h.run(until: time + 0.05)
    }

    @Test func matching() {
        #expect(menuRowMatches("Alphabet", query: "PHA"))
        #expect(menuRowMatches("Résumé", query: "resume"))
        #expect(!menuRowMatches("Beta", query: "al"))
        #expect(menuRowMatches("Beta", query: "  "))
    }

    @Test func typingFiltersTheRowsAndReturnChoosesTheFirst() {
        let probe = MenuSearchProbe()
        let h = CommandsHarness(menuBar: false) { SearchMenuView(probe: probe) }
        h.openMenu("Items", at: 1.0)
        h.run(until: 1.3)
        #expect(h.popups.count == 1)
        #expect(Set(["Alpha", "Beta", "Alphabet", "Gamma"]).isSubset(of: Set(h.openItems)))
        // The field has the keyboard: typing narrows the rows.
        typeInPopup(h, "alph", at: 1.5)
        #expect(probe.query == "alph", "query: \(probe.query)")
        let items = h.openItems
        #expect(items.contains("Alpha") && items.contains("Alphabet"))
        #expect(!items.contains("Beta") && !items.contains("Gamma"))
        // Return chooses the first row still shown and closes the menu.
        guard let p = h.popups.last else { return }
        h.key(.return, window: p.platform.id, at: 2.0)
        h.run(until: 2.2)
        #expect(probe.chosen == ["Alpha"])
        #expect(h.popups.isEmpty)
    }

    @Test func clearingShowsEveryRowAgain() {
        let probe = MenuSearchProbe()
        let h = CommandsHarness(menuBar: false) { SearchMenuView(probe: probe) }
        h.openMenu("Items", at: 1.0)
        h.run(until: 1.3)
        typeInPopup(h, "gam", at: 1.5)
        #expect(h.openItems.contains("Gamma") && !h.openItems.contains("Alpha"))
        guard let p = h.popups.last else { return }
        for i in 0..<3 { h.key(.backspace, window: p.platform.id, at: 2.0 + Double(i) * 0.05) }
        h.run(until: 2.4)
        #expect(probe.query.isEmpty)
        #expect(Set(["Alpha", "Beta", "Alphabet", "Gamma"]).isSubset(of: Set(h.openItems)))
    }
}
