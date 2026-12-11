import Foundation
#if OPENVIEWS_RENAMED
import OpenViewsCore
#else
import SwiftUICore
#endif

// Table looks (beta 7, #54; public API names: `TableStyle`,
// `AutomaticTableStyle`, `InsetTableStyle`, `BorderedTableStyle`,
// `tableStyle(_:)`, `alternatingRowBackgrounds(_:)`,
// `AlternatingRowBackgroundBehavior`, `tableColumnHeaders(_:)`).
//
// Ycode's looks:
// - automatic: unboxed (no border), rows the table's full width, no
//   alternating row backgrounds — the look of the reference's project editor
//   tables (parity inventory P-102, P-104: "unboxed tables").
// - inset: the same without a border; the selection is a rounded band
//   inset 4 points from the sides; rows alternate unless told otherwise.
// - bordered: a 1-point separator-coloured border round the table and
//   square selection bands; rows alternate unless told otherwise.
// `alternatingRowBackgrounds(_:)` overrides the style's choice.

/// How a table looks.
@MainActor @preconcurrency
public protocol TableStyle {
    var _ovTableLook: TableLook { get }
}

/// Ycode's table look.
public struct TableLook: Equatable, Sendable {
    var bordered = false
    var insetSelection = false
    var alternates = false
}

public struct AutomaticTableStyle: TableStyle {
    public init() {}
    public var _ovTableLook: TableLook { TableLook() }
}

public struct InsetTableStyle: TableStyle {
    let alternates: Bool
    public init() { alternates = true }
    init(alternates: Bool) { self.alternates = alternates }
    public var _ovTableLook: TableLook { TableLook(bordered: false, insetSelection: true, alternates: alternates) }
}

public struct BorderedTableStyle: TableStyle {
    let alternates: Bool
    public init() { alternates = true }
    init(alternates: Bool) { self.alternates = alternates }
    public var _ovTableLook: TableLook { TableLook(bordered: true, insetSelection: false, alternates: alternates) }
}

extension TableStyle where Self == AutomaticTableStyle {
    public static var automatic: AutomaticTableStyle { AutomaticTableStyle() }
}

extension TableStyle where Self == InsetTableStyle {
    public static var inset: InsetTableStyle { InsetTableStyle() }
    public static func inset(alternatesRowBackgrounds: Bool) -> InsetTableStyle { InsetTableStyle(alternates: alternatesRowBackgrounds) }
}

extension TableStyle where Self == BorderedTableStyle {
    public static var bordered: BorderedTableStyle { BorderedTableStyle() }
    public static func bordered(alternatesRowBackgrounds: Bool) -> BorderedTableStyle {
        BorderedTableStyle(alternates: alternatesRowBackgrounds)
    }
}

/// Whether rows alternate their backgrounds.
public struct AlternatingRowBackgroundBehavior: Hashable, Sendable {
    let value: Bool?
    public static let automatic = AlternatingRowBackgroundBehavior(value: nil)
    public static let enabled = AlternatingRowBackgroundBehavior(value: true)
    public static let disabled = AlternatingRowBackgroundBehavior(value: false)
}

private enum TableLookKey: EnvironmentKey { static let defaultValue = TableLook() }
private enum TableAlternationKey: EnvironmentKey { static let defaultValue = AlternatingRowBackgroundBehavior.automatic }
private enum TableHeadersKey: EnvironmentKey { static let defaultValue = Visibility.automatic }
private enum TableRowHeightKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
private enum TableRowSeparatorsKey: EnvironmentKey { static let defaultValue = Visibility.automatic }

extension EnvironmentValues {
    var _tableLook: TableLook {
        get { self[TableLookKey.self] }
        set { self[TableLookKey.self] = newValue }
    }

    var _tableAlternation: AlternatingRowBackgroundBehavior {
        get { self[TableAlternationKey.self] }
        set { self[TableAlternationKey.self] = newValue }
    }

    var _tableColumnHeaders: Visibility {
        get { self[TableHeadersKey.self] }
        set { self[TableHeadersKey.self] = newValue }
    }

    var _tableRowHeight: CGFloat? {
        get { self[TableRowHeightKey.self] }
        set { self[TableRowHeightKey.self] = newValue }
    }

    var _tableRowSeparators: Visibility {
        get { self[TableRowSeparatorsKey.self] }
        set { self[TableRowSeparatorsKey.self] = newValue }
    }
}

extension View {
    /// The look of the tables inside.
    public func tableStyle<S: TableStyle>(_ style: S) -> some View { environment(\._tableLook, style._ovTableLook) }

    /// Whether table (and list) rows alternate their backgrounds.
    public func alternatingRowBackgrounds(_ behavior: AlternatingRowBackgroundBehavior = .enabled) -> some View {
        environment(\._tableAlternation, behavior)
    }

    /// Shows or hides the header row of the tables inside.
    public func tableColumnHeaders(_ visibility: Visibility) -> some View { environment(\._tableColumnHeaders, visibility) }

    /// OpenViews (not SwiftUI API): the row height of the tables inside
    /// (a minimum: a row whose cells are taller grows). The reference's
    /// tables use 19 to 41 points (`specs/ide/workflows-observed.md`);
    /// the default is `TableMetrics.rowHeight`.
    public func tableRowHeight(_ height: CGFloat) -> some View { environment(\._tableRowHeight, max(1, height)) }

    /// OpenViews (not SwiftUI API): the 1-point separator lines under the
    /// rows of the tables inside. `.automatic` draws them when the rows do
    /// not alternate.
    public func tableRowSeparators(_ visibility: Visibility) -> some View { environment(\._tableRowSeparators, visibility) }
}
