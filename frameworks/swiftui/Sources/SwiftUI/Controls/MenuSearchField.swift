import Foundation
import OVPlatform
#if OPENVIEWS_RENAMED
import OpenViewsCore
#else
import SwiftUICore
#endif

// A search field as a menu's first row (beta 7; a beta 6 leftover asked by
// B6-TABS for ⌃6's document items: OpenViews API, not SwiftUI's).
//
//     Menu { … } label: { … }
//         .menuSearchField(text: $query, prompt: Text("Filter"))
//
// When the menu opens, its first row is a search field (a magnifier, the
// text, a clear button once there is text) that has the keyboard. Typing
// writes `text` (so the app can narrow its own items, as the macOS IDE's
// filter menu does) and also hides the menu's rows whose titles do not
// contain the text (case- and diacritic-insensitive), so a menu of fixed
// items filters without any app code. Return chooses the first row still
// shown; Down moves the keyboard to the rows; Escape closes the menu. The
// field starts with the binding's text. Submenus get no field.
//
// Look (Ycode's, HIG): a 22-point rounded field (radius 6) in the control
// fill, inset 6 points from the menu's sides, in a 30-point row above the
// items; a hairline under it.

struct MenuSearchFieldSpec {
    let text: Binding<String>
    let prompt: Text?
}

private enum MenuSearchFieldKey: EnvironmentKey { static let defaultValue: MenuSearchFieldSpec? = nil }
private enum MenuFilterQueryKey: EnvironmentKey { static let defaultValue = "" }
private enum MenuFirstRowKey: EnvironmentKey { static let defaultValue: MenuFirstRow? = nil }

extension EnvironmentValues {
    var _menuSearchField: MenuSearchFieldSpec? {
        get { self[MenuSearchFieldKey.self] }
        set { self[MenuSearchFieldKey.self] = newValue }
    }

    /// The text a menu's rows are filtered by ("" shows every row).
    var _menuFilterQuery: String {
        get { self[MenuFilterQueryKey.self] }
        set { self[MenuFilterQueryKey.self] = newValue }
    }

    var _menuFirstRow: MenuFirstRow? {
        get { self[MenuFirstRowKey.self] }
        set { self[MenuFirstRowKey.self] = newValue }
    }
}

extension View {
    /// OpenViews (not SwiftUI API): gives the `Menu` this modifier is on (or
    /// the one inside it) a search field as its first row (header comment).
    public func menuSearchField(text: Binding<String>, prompt: Text? = nil) -> some View {
        environment(\._menuSearchField, MenuSearchFieldSpec(text: text, prompt: prompt))
    }
}

enum MenuSearchMetrics {
    static let rowHeight: CGFloat = 30
    static let fieldHeight: CGFloat = 22
    static let fieldRadius: CGFloat = 6
    static let sideInset: CGFloat = 6
}

/// Whether a row titled `title` stays in a menu filtered by `query`.
func menuRowMatches(_ title: String, query: String) -> Bool {
    let q = query.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return true }
    return title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
}

/// The text a row's label shows (its `Text`s, found by reflection).
@MainActor
func menuRowTitle(_ value: Any, depth: Int = 0) -> String {
    if let t = value as? Text { return t.plainString }
    guard depth < 12 else { return "" }
    var parts: [String] = []
    for child in Mirror(reflecting: value).children {
        let s = menuRowTitle(child.value, depth: depth + 1)
        if !s.isEmpty { parts.append(s) }
    }
    return parts.joined(separator: " ")
}

/// The rows of a filtered menu in order, with whether each is shown, so
/// Return can choose the first one shown.
@MainActor
final class MenuFirstRow {
    private var rows: [(id: ObjectIdentifier, shown: Bool, action: @MainActor () -> Void)] = []

    /// Records a row (by an object that lives as long as the row): its
    /// place is kept from the first time it is seen.
    func note(_ owner: AnyObject, shown: Bool, action: @escaping @MainActor () -> Void) {
        let id = ObjectIdentifier(owner)
        if let i = rows.firstIndex(where: { $0.id == id }) {
            rows[i].shown = shown
            rows[i].action = action
        } else {
            rows.append((id, shown, action))
        }
    }

    var first: (@MainActor () -> Void)? { rows.first { $0.shown }?.action }
}

/// A menu's content under its search field.
struct MenuSearchHost: View {
    let spec: MenuSearchFieldSpec
    let content: AnyView
    @State private var query: String?
    @State private var firstRow = MenuFirstRow()
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\._dismissPopup) private var dismiss

    var body: some View {
        let palette = ControlPalette(scheme)
        let text = query ?? spec.text.wrappedValue
        let binding = Binding<String>(get: { text }, set: { new in
            query = new
            spec.text.wrappedValue = new
        })
        let firstRow = firstRow
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .resizable()
                    .frame(width: 11, height: 11)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("", text: binding, prompt: spec.prompt)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .focused($focused)
                    .onSubmit { [dismiss] in
                        guard let action = firstRow.first else { return }
                        dismiss?()
                        action()
                    }
                    .accessibilityIdentifier("menu search field")
                if !text.isEmpty {
                    Image(systemName: "xmark.circle.fill")
                        .resizable()
                        .frame(width: 12, height: 12)
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                        .onTapGesture { binding.wrappedValue = "" }
                        .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 6)
            .frame(height: MenuSearchMetrics.fieldHeight)
            .background(RoundedRectangle(cornerRadius: MenuSearchMetrics.fieldRadius).fill(palette.subtleFill))
            .padding(.horizontal, MenuSearchMetrics.sideInset)
            .frame(maxWidth: .infinity, minHeight: MenuSearchMetrics.rowHeight)
            Rectangle().fill(palette.separator).frame(height: 1).padding(.bottom, 4)
            content
                .environment(\._menuFilterQuery, text)
                .environment(\._menuFirstRow, firstRow)
                .environment(\._menuSearchField, nil)
        }
        .onAppear { focused = true }
    }
}
