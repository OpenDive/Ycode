import Foundation

// MARK: The Issue navigator's filter options (reference-ui-2.md §1.8; P-046, L-117)

/// The filter-options pull-down of the Issue navigator, shared by both
/// IDEs: the macOS IDE builds an `NSMenu` from `menuEntries`, the Linux IDE
/// an OpenViews `Menu`. An item's tag is its section × 10 + its index in
/// `menuSections`.
extension IssueNavigatorModel {
    public enum MenuEntry: Equatable, Sendable {
        /// A section's title, not chosen ("Additional Filtering").
        case header(String)
        case item(title: String, tag: Int, checked: Bool)
        case separator
    }

    /// The menu as drawn: sections apart, the Deprecation item checked
    /// while it filters, the tokens' items checked while they apply.
    public var menuEntries: [MenuEntry] {
        var out: [MenuEntry] = []
        for (n, (section, items)) in Self.menuSections.enumerated() {
            if n > 0 { out.append(.separator) }
            if !section.isEmpty { out.append(.header(section)) }
            for (k, t) in items.enumerated() {
                out.append(.item(title: t, tag: n * 10 + k, checked: isChecked(tag: n * 10 + k)))
            }
        }
        return out
    }

    func isChecked(tag: Int) -> Bool {
        switch tag {
        case 0: deprecationOnly
        case 10: tokens.contains(.kind("Build"))
        case 11: tokens.contains(.notDeprecation)
        default: false
        }
    }

    /// Whether an item can be chosen: Clear Recents only while there are
    /// recent tokens (`workflows-observed.md` §9: disabled with none).
    public func isEnabled(tag: Int) -> Bool { tag == 20 ? !recentTokens.isEmpty : true }

    /// Applies an item by tag; false for a tag that is not an item.
    @discardableResult
    public mutating func choose(tag: Int) -> Bool {
        switch tag {
        case 0: deprecationOnly.toggle()
        case 10: addToken(.kind("Build"))
        case 11: addToken(.notDeprecation)
        case 20: clearRecents(); tokens = []
        default: return false
        }
        return true
    }

    /// The filter field's placeholder: the tokens that apply ("Kind =
    /// Build ≠ Deprecation"), else "Filter".
    public var filterPlaceholder: String { tokens.isEmpty ? "Filter" : tokens.map(\.title).joined(separator: " ") }
}

/// The Issue navigator's row icons on both IDEs (P-046): the project row
/// the Ycode mark, a target row `targetSymbol`, a file row its file icon
/// (`NavigatorRowIcon.ofFile`).
public enum IssueNavigatorRowIcons {
    public static let targetSymbol = "app.dashed"
    public static func project() -> NavigatorRowIcon { .ycodeMark }
    public static func file(_ path: String) -> NavigatorRowIcon { .ofFile((path as NSString).lastPathComponent) }
}
