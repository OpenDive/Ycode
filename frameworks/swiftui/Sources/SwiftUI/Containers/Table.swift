import Foundation
import OVPlatform
#if OPENVIEWS_RENAMED
import OpenViewsCore
#else
import SwiftUICore
#endif

// Tables (round R13, completed in beta 7 for #54; public API names: `Table`,
// `TableColumn`, `TableColumnBuilder`, `TableColumnContent`,
// `TupleTableColumnContent`, `TableColumnForEach`, `TableColumnAlignment`,
// `width(_:)`, `width(min:ideal:max:)`, `alignment(_:)`,
// `defaultVisibility(_:)`, `KeyPathComparator` sort orders, the
// `of:`/`children:` initialisers). Rows: TableRows.swift; looks:
// TableStyle.swift; column widths: TableLayout.swift.
//
// As the public documentation describes: a table shows one row per value of
// its rows and one column per `TableColumn`; it does not sort the data
// itself. Clicking a sortable column's header writes the table's
// `sortOrder` binding (that column's comparator first; clicking the first
// column again reverses its order), and the app sorts its data when the
// binding changes. Selection is by the rows' IDs, one or several.
//
// Ycode's behaviour (the reference's look is open, docs/beta7/b7-openviews.md):
// - Header row: `TableMetrics.headerHeight` high, titles at
//   `headerFontSize` in the secondary colour, a chevron at the trailing edge
//   of the first sort column (up: forward, down: reverse), a 1-point
//   separator between titles and a 1-point rule under the row.
//   `tableColumnHeaders(.hidden)` removes it.
// - Columns: TableLayout.swift. A divider that can be dragged shows the
//   column-resize pointer.
// - Rows: at least `rowHeight` high (`tableRowHeight(_:)` changes it); a
//   1-point separator under each row unless the rows alternate
//   (`tableRowSeparators(_:)`); alternating rows continue as empty stripes
//   below the last row; cells padded `cellPadding` on both
//   sides and aligned by their column's alignment. Outline rows (a
//   `children:` table, `DisclosureTableRow`) indent the first column
//   `indent` points per level after a disclosure chevron; tables with
//   outline rows reserve the chevron's space in every row.
// - Selection (as `List`): a click selects the row and focuses the table;
//   with a multiple selection Ctrl (or Super) toggles and Shift extends;
//   Up/Down (Shift extends), Home/End, Right/Left expand and collapse
//   outline rows; Ctrl+A (or Super+A) selects every row; a click on the
//   empty area below the rows clears the selection. A double click runs the
//   `primaryAction` of `contextMenu(forSelectionType:menu:primaryAction:)`
//   with the selection.
// - Context menus: a row's own `contextMenu(menuItems:)`, else the table's
//   `contextMenu(forSelectionType:)` with the selection when the row is in
//   it, else the row alone.

// MARK: - Columns

/// One column of a table as the table uses it.
public struct _TableColumnSpec<RowValue> {
    var id: Int
    let label: AnyView
    let cell: (RowValue) -> AnyView
    /// The comparator a header click puts first (nil: not sortable).
    let comparator: KeyPathComparator<RowValue>?
    var width: TableColumnWidth
    var alignment = TableColumnAlignment.automatic
    var hidden = false
}

/// How a column aligns its cells and title.
public struct TableColumnAlignment: Hashable, Sendable {
    let value: Int

    public static let automatic = TableColumnAlignment(value: 0)
    public static let leading = TableColumnAlignment(value: 1)
    public static let center = TableColumnAlignment(value: 2)
    public static let trailing = TableColumnAlignment(value: 3)
    /// Numbers: trailing in left-to-right text.
    public static let numeric = TableColumnAlignment(value: 3)

    var alignment: Alignment {
        switch value {
        case 2: return .center
        case 3: return .trailing
        default: return .leading
        }
    }
}

/// Columns of a table: `TableColumn`s, or a group of them from a builder.
@MainActor @preconcurrency
public protocol TableColumnContent {
    associatedtype TableRowValue
    var _tableColumns: [_TableColumnSpec<TableRowValue>] { get }
}

/// Several columns.
public struct TupleTableColumnContent<RowValue>: TableColumnContent {
    public typealias TableRowValue = RowValue
    let columns: [_TableColumnSpec<RowValue>]
    public var _tableColumns: [_TableColumnSpec<RowValue>] { columns }
}

/// Builds a table's columns.
@MainActor @resultBuilder
public struct TableColumnBuilder<RowValue> {
    public static func buildExpression<C: TableColumnContent>(_ column: C) -> TupleTableColumnContent<RowValue>
        where C.TableRowValue == RowValue {
        TupleTableColumnContent(columns: column._tableColumns)
    }

    public static func buildBlock(_ parts: TupleTableColumnContent<RowValue>...) -> TupleTableColumnContent<RowValue> {
        TupleTableColumnContent(columns: parts.flatMap(\.columns))
    }

    public static func buildOptional(_ part: TupleTableColumnContent<RowValue>?) -> TupleTableColumnContent<RowValue> {
        part ?? TupleTableColumnContent(columns: [])
    }

    public static func buildEither(first: TupleTableColumnContent<RowValue>) -> TupleTableColumnContent<RowValue> { first }
    public static func buildEither(second: TupleTableColumnContent<RowValue>) -> TupleTableColumnContent<RowValue> { second }
    public static func buildLimitedAvailability(_ part: TupleTableColumnContent<RowValue>) -> TupleTableColumnContent<RowValue> { part }

    public static func buildArray(_ parts: [TupleTableColumnContent<RowValue>]) -> TupleTableColumnContent<RowValue> {
        TupleTableColumnContent(columns: parts.flatMap(\.columns))
    }
}

/// Columns for each element of a collection (columns that come from data).
public struct TableColumnForEach<Data: RandomAccessCollection, ID: Hashable, RowValue, Content: TableColumnContent>: TableColumnContent
    where Content.TableRowValue == RowValue {
    public typealias TableRowValue = RowValue
    let data: Data
    let content: (Data.Element) -> Content

    public var _tableColumns: [_TableColumnSpec<RowValue>] { data.flatMap { content($0)._tableColumns } }
}

extension TableColumnForEach where Data.Element: Identifiable, ID == Data.Element.ID {
    public init(_ data: Data, @TableColumnBuilder<RowValue> content: @escaping (Data.Element) -> Content) {
        self.data = data
        self.content = content
    }
}

extension TableColumnForEach {
    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @TableColumnBuilder<RowValue> content: @escaping (Data.Element) -> Content) {
        self.data = data
        self.content = content
    }
}

/// One column: a title and a cell per row; sortable when it has a
/// comparator (`Sort` is `KeyPathComparator<RowValue>`, else `Never`).
public struct TableColumn<RowValue, Sort, Content: View, Label: View>: TableColumnContent {
    public typealias TableRowValue = RowValue
    let label: Label
    let content: (RowValue) -> Content
    let comparator: KeyPathComparator<RowValue>?
    var width = TableColumnWidth.flexible
    var columnAlignment = TableColumnAlignment.automatic
    var hidden = false

    public var _tableColumns: [_TableColumnSpec<RowValue>] {
        guard !hidden else { return [] }
        let content = content
        return [_TableColumnSpec(id: 0, label: AnyView(label), cell: { AnyView(content($0)) }, comparator: comparator,
                                 width: width, alignment: columnAlignment)]
    }

    /// A fixed width (nil: flexible). A fixed column is not resizable.
    public func width(_ width: CGFloat?) -> TableColumn {
        var c = self
        c.width = width.map { TableColumnWidth(fixed: $0) } ?? .flexible
        return c
    }

    /// A resizable column's limits and starting width.
    public func width(min: CGFloat? = nil, ideal: CGFloat? = nil, max: CGFloat? = nil) -> TableColumn {
        var c = self
        c.width = TableColumnWidth(fixed: nil, min: min, ideal: ideal, max: max)
        return c
    }

    /// How the column aligns its cells and title.
    public func alignment(_ alignment: TableColumnAlignment) -> TableColumn {
        var c = self
        c.columnAlignment = alignment
        return c
    }

    /// `.hidden` leaves the column out (there is no column customisation
    /// to show it again).
    public func defaultVisibility(_ visibility: Visibility) -> TableColumn {
        var c = self
        c.hidden = visibility == .hidden
        return c
    }

    /// Accepted for source compatibility; columns are not customisable.
    public func customizationID(_ id: String) -> TableColumn { self }
}

extension TableColumn where Sort == Never, Label == Text {
    /// A column that is not sortable.
    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: @escaping (RowValue) -> Content) {
        label = Text(titleKey)
        self.content = content
        comparator = nil
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, @ViewBuilder content: @escaping (RowValue) -> Content) {
        label = Text(title)
        self.content = content
        comparator = nil
    }

    public init(_ text: Text, @ViewBuilder content: @escaping (RowValue) -> Content) {
        label = text
        self.content = content
        comparator = nil
    }
}

extension TableColumn where Sort == KeyPathComparator<RowValue>, Label == Text {
    /// A column sorted by a comparable property, with its own cells.
    public init<V: Comparable>(_ titleKey: LocalizedStringKey, value: any KeyPath<RowValue, V> & Sendable,
                               @ViewBuilder content: @escaping (RowValue) -> Content) {
        label = Text(titleKey)
        self.content = content
        comparator = KeyPathComparator(value)
    }

    @_disfavoredOverload
    public init<S: StringProtocol, V: Comparable>(_ title: S, value: any KeyPath<RowValue, V> & Sendable,
                                                  @ViewBuilder content: @escaping (RowValue) -> Content) {
        label = Text(title)
        self.content = content
        comparator = KeyPathComparator(value)
    }

    /// A column sorted with `comparator`.
    public init(_ titleKey: LocalizedStringKey, sortUsing comparator: KeyPathComparator<RowValue>,
                @ViewBuilder content: @escaping (RowValue) -> Content) {
        label = Text(titleKey)
        self.content = content
        self.comparator = comparator
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, sortUsing comparator: KeyPathComparator<RowValue>,
                                   @ViewBuilder content: @escaping (RowValue) -> Content) {
        label = Text(title)
        self.content = content
        self.comparator = comparator
    }
}

extension TableColumn where Sort == KeyPathComparator<RowValue>, Content == Text, Label == Text {
    /// A column showing and sorted by a string property.
    public init(_ titleKey: LocalizedStringKey, value: any KeyPath<RowValue, String> & Sendable) {
        label = Text(titleKey)
        let kp = TableKeyPathBox(value)
        content = { Text(verbatim: $0[keyPath: kp.value]) }
        comparator = KeyPathComparator(value)
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, value: any KeyPath<RowValue, String> & Sendable) {
        label = Text(title)
        let kp = TableKeyPathBox(value)
        content = { Text(verbatim: $0[keyPath: kp.value]) }
        comparator = KeyPathComparator(value)
    }
}

// MARK: - Table

/// Ycode's table metrics (one place; see the header comment).
enum TableMetrics {
    static let headerHeight: CGFloat = 28
    static let headerFontSize: CGFloat = 11
    static let headerDividerHeight: CGFloat = 16
    static let rowHeight: CGFloat = 24
    static let cellPadding: CGFloat = 8
    /// Header titles' inset from the column's edges (B7-SCHEMES: less than
    /// the cells', so 57-point columns keep their titles).
    static let headerPadding: CGFloat = 4
    static let defaultMinimum: CGFloat = 40
    static let handleWidth: CGFloat = 8
    static let indent: CGFloat = 16
    static let chevronWidth: CGFloat = 12
    static let sortChevron = CGSize(width: 8, height: 5)
    static let insetSelectionMargin: CGFloat = 4
    static let insetSelectionRadius: CGFloat = 5
    static let sectionHeaderHeight: CGFloat = 24
}

/// Rows of data in columns.
public struct Table<Value: Identifiable, Rows: TableRowContent, Columns: TableColumnContent>: View
    where Rows.TableRowValue == Value, Columns.TableRowValue == Value {
    let rows: Rows
    let columns: [_TableColumnSpec<Value>]
    let selection: ListSelection?
    let sortOrder: Binding<[KeyPathComparator<Value>]>?
    /// Widths the user set by dragging (nil: from the column specs).
    @State private var userWidths: TableUserWidths?
    @State private var dragBase: [CGFloat]?
    @State private var controller = ListController()
    @State private var focused = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\._tableLook) private var look
    @Environment(\._tableAlternation) private var alternation
    @Environment(\._tableColumnHeaders) private var headers
    @Environment(\._tableRowHeight) private var rowHeightSetting
    @Environment(\._tableRowSeparators) private var separatorSetting
    @Environment(\._scrollContentBackgroundVisible) private var showsBackground
    @Environment(\._listContextMenu) private var listMenu

    init(rows: Rows, selection: ListSelection?, sortOrder: Binding<[KeyPathComparator<Value>]>?, columns: Columns) {
        self.rows = rows
        var cols = columns._tableColumns
        for i in cols.indices { cols[i].id = i }
        self.columns = cols
        self.selection = selection
        self.sortOrder = sortOrder
    }

    /// The widths for a total width (TableLayout.swift).
    static func layout(_ columns: [_TableColumnSpec<Value>], total: CGFloat, user: TableUserWidths?) -> [CGFloat] {
        TableColumnLayout.widths(columns.map(\.width), total: total, user: user)
    }

    private func sort(by column: _TableColumnSpec<Value>) {
        guard let sortOrder, var c = column.comparator else { return }
        var order = sortOrder.wrappedValue
        if let first = order.first, first.keyPath == c.keyPath {
            order[0].order = first.order == .forward ? .reverse : .forward
        } else {
            order.removeAll { $0.keyPath == c.keyPath }
            c.order = .forward
            order.insert(c, at: 0)
        }
        sortOrder.wrappedValue = order
    }

    public var body: some View {
        let palette = ControlPalette(scheme)
        let look = look
        return GeometryReader { proxy in
            let total = proxy.size.width
            let w = Self.layout(columns, total: total, user: userWidths)
            VStack(spacing: 0) {
                if headers != .hidden {
                    header(w, total: total)
                    Rectangle().fill(palette.separator).frame(height: 1)
                }
                rowsView(w, total: total,
                         height: max(0, proxy.size.height - (headers != .hidden ? TableMetrics.headerHeight + 1 : 0)))
            }
            .frame(width: total, height: proxy.size.height, alignment: .topLeading)
        }
        .background(showsBackground ? palette.plainBackground : Color.clear)
        .overlay {
            if look.bordered {
                Rectangle().strokeBorder(palette.separator, lineWidth: 1).allowsHitTesting(false)
            }
        }
        .clipped()
    }

    // MARK: Header

    private func header(_ w: [CGFloat], total: CGFloat) -> some View {
        let palette = ControlPalette(scheme)
        let first = sortOrder?.wrappedValue.first
        let specs = columns.map(\.width)
        return HStack(spacing: 0) {
            ForEach(columns, id: \.id) { col in
                let i = col.id
                let sorted = first != nil && col.comparator?.keyPath == first?.keyPath
                let a = col.alignment.alignment
                // No spacing between the parts: a narrow column (Manage
                // Schemes' 57-point "Shared") keeps its whole title.
                HStack(spacing: 0) {
                    if a == .trailing || a == .center { Spacer(minLength: 0) }
                    col.label.font(.system(size: TableMetrics.headerFontSize)).lineLimit(1)
                        .foregroundStyle(.secondary)
                    if a != .trailing { Spacer(minLength: 0) }
                    if sorted {
                        Image(systemName: first?.order == .reverse ? "chevron.down" : "chevron.up")
                            .resizable()
                            .frame(width: TableMetrics.sortChevron.width, height: TableMetrics.sortChevron.height)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, TableMetrics.headerPadding)
                .frame(width: max(0, i < w.count ? w[i] : 0), height: TableMetrics.headerHeight, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { sort(by: col) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(sorted ? [.isHeader, .isSelected] : .isHeader)
                .accessibilityIdentifier("table header \(i)")
            }
            Spacer(minLength: 0)
        }
        .frame(width: total, height: TableMetrics.headerHeight, alignment: .leading)
        .overlay(alignment: .topLeading) {
            // The dividers sit above every title, so a handle takes the
            // pointer on both sides of its line.
            ZStack(alignment: .topLeading) {
                ForEach(Array(columns.indices.dropLast()), id: \.self) { i in
                    let x = w.prefix(i + 1).reduce(0, +)
                    divider(after: i, widths: w, total: total, palette: palette,
                            resizable: TableColumnLayout.hasHandle(after: i, specs))
                        .offset(x: x - TableMetrics.handleWidth / 2)
                }
            }
        }
    }

    @ViewBuilder
    private func divider(after i: Int, widths w: [CGFloat], total: CGFloat, palette: ControlPalette, resizable: Bool) -> some View {
        let line = Rectangle().fill(palette.separator).frame(width: 1, height: TableMetrics.headerDividerHeight)
            .frame(width: TableMetrics.handleWidth, height: TableMetrics.headerHeight)
        if resizable {
            line
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in resize(i, by: v.translation.width, from: w, total: total) }
                    .onEnded { _ in dragBase = nil })
                .pointerStyle(.columnResize)
                .accessibilityIdentifier("table divider \(i)")
        } else {
            line.allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func resize(_ i: Int, by dx: CGFloat, from current: [CGFloat], total: CGFloat) {
        let base = dragBase ?? current
        if dragBase == nil { dragBase = current }
        let w = TableColumnLayout.resize(i, by: dx, from: base, columns.map(\.width))
        userWidths = TableUserWidths(widths: w, total: total)
    }

    // MARK: Rows

    private func rowsView(_ w: [CGFloat], total: CGFloat, height: CGFloat) -> some View {
        let controller = controller
        let selection = selection
        controller.selection = selection
        let current = selection?.current() ?? []
        let focused = focused
        let look = look
        let alternates = alternation.value ?? look.alternates
        let rowHeight = rowHeightSetting ?? TableMetrics.rowHeight
        let separators = separatorSetting == .visible || (separatorSetting == .automatic && !alternates)
        let reservesDisclosure = rows._tableHasOutline
        let columns = columns
        let listMenu = listMenu
        let container = LazyContainer(
            content: rows._tableRows, axis: .vertical, spacing: 0, arrangement: .stack(.topLeading),
            wrap: { item, index in
                let view = item.make()
                if item.role != .row {
                    return TableSectionHeaderView(item: item, content: AnyView(_fromValue: view) ?? AnyView(EmptyView()))
                }
                guard let leaf = view as? TableRowLeaf<Value> else { return view }
                let id = AnyHashable(leaf.value.id)
                controller.tags[item.key] = id
                let value = selection?.accepts(id)
                return TableRowView(item: item, value: leaf.value, menu: leaf.menu, columns: columns, widths: w,
                                    selectionValue: value, isSelected: value.map { current.contains($0) } ?? false,
                                    tableFocused: focused, alternate: alternates && index % 2 == 1, look: look,
                                    rowHeight: rowHeight, separator: separators,
                                    reservesDisclosure: reservesDisclosure, controller: controller, listMenu: listMenu)
            },
            attach: { controller.state = $0 })
        return ScrollView(.vertical) {
            container
                .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
                // Alternating rows continue below the last row, to the
                // bottom of the table (the reference's test report).
                .background(alignment: .top) {
                    if alternates {
                        TableStripeFiller(state: { controller.state }, rowHeight: rowHeight, rounded: look.insetSelection)
                    }
                }
                // The empty area under the rows: a click clears the selection.
                .contentShape(Rectangle())
                .onTapGesture {
                    if let node = controller.focusRef.node, let services = node.environment._windowServices {
                        services.focus.focus(node)
                    }
                    selection?.set([])
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .controlFocus($focused, ref: controller.focusRef) { k in
            Self.handleKey(k, controller: controller)
        }
        .accessibilityControl(.list, children: .contain)
    }

    /// Keyboard handling: Ctrl/Super+A selects every row; the rest is the
    /// list's (List.swift).
    static func handleKey(_ k: KeyEvent, controller: ListController) -> Bool {
        if k.isDown, k.key == .character("a"), k.modifiers.contains(.control) || k.modifiers.contains(.command),
           let selection = controller.selection, let state = controller.state {
            guard selection.allowsMultiple else { return true }
            selection.set(Set((0..<state.items.count).compactMap { controller.value(ofItem: $0) }))
            return true
        }
        return controller.handleKey(k)
    }
}

// MARK: - Row views

/// One row: its cells laid out in the columns' widths.
struct TableRowView<Value: Identifiable>: View {
    let item: LazyItem
    let value: Value
    let menu: AnyView?
    let columns: [_TableColumnSpec<Value>]
    let widths: [CGFloat]
    let selectionValue: AnyHashable?
    let isSelected: Bool
    let tableFocused: Bool
    let alternate: Bool
    let look: TableLook
    var rowHeight = TableMetrics.rowHeight
    var separator = false
    let reservesDisclosure: Bool
    let controller: ListController
    let listMenu: ListContextMenu?
    @Environment(\.colorScheme) private var scheme
    @Environment(\._windowServices) private var services

    var body: some View {
        let palette = ControlPalette(scheme)
        HStack(spacing: 0) {
            ForEach(columns, id: \.id) { col in
                cell(col)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
        .background { background(palette) }
        .contentShape(Rectangle())
        .gesture(TapGesture().onEnded {
            if let selectionValue { controller.click(selectionValue, modifiers: services?.pointerModifiers ?? []) }
        })
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard let listMenu, let primary = listMenu.primary, let selectionValue else { return }
            let current = controller.selection?.current() ?? []
            primary(current.contains(selectionValue) ? Array(current) : [selectionValue])
        })
        .accessibilityAttributes { a in
            a.role = .row
            a.children = .combine
            if isSelected { a.addTraits = .isSelected }
            if let selectionValue { a.actions["default"] = { controller.click(selectionValue, modifiers: []) } }
            if let o = item.outline, o.hasChildren {
                a.isExpanded = o.isExpanded
                a.actions["expand or collapse"] = o.toggle
            }
        }
        .modifier(ContextMenuModifier(items: { [menu, listMenu, selectionValue, controller] in
            if let menu { return menu }
            guard let listMenu, let selectionValue else { return nil }
            let current = controller.selection?.current() ?? []
            return listMenu.make(current.contains(selectionValue) ? Array(current) : [selectionValue])
        }))
    }

    @ViewBuilder
    private func cell(_ col: _TableColumnSpec<Value>) -> some View {
        let width = max(0, col.id < widths.count ? widths[col.id] : 0)
        let a = col.alignment.alignment
        if col.id == 0 && (reservesDisclosure || item.outline != nil || item.depth > 0) {
            HStack(spacing: 4) {
                disclosure
                col.cell(value).lineLimit(1).frame(maxWidth: .infinity, alignment: a)
            }
            .padding(.leading, TableMetrics.cellPadding + CGFloat(item.depth) * TableMetrics.indent)
            .padding(.trailing, TableMetrics.cellPadding)
            .frame(width: width, alignment: .leading)
            .clipped()
        } else {
            col.cell(value)
                .lineLimit(1)
                .padding(.horizontal, TableMetrics.cellPadding)
                .frame(width: width, alignment: a)
                .clipped()
        }
    }

    @ViewBuilder
    private var disclosure: some View {
        if let o = item.outline, o.hasChildren {
            TableDisclosureChevron(isExpanded: o.isExpanded, toggle: o.toggle)
        } else {
            Color.clear.frame(width: TableMetrics.chevronWidth, height: 16)
        }
    }

    @ViewBuilder
    private func background(_ palette: ControlPalette) -> some View {
        ZStack(alignment: .bottom) {
            if alternate {
                if look.insetSelection {
                    RoundedRectangle(cornerRadius: TableMetrics.insetSelectionRadius).fill(palette.fill.opacity(0.35))
                        .padding(.horizontal, TableMetrics.insetSelectionMargin)
                } else {
                    Rectangle().fill(palette.fill.opacity(0.35))
                }
            }
            if separator { Rectangle().fill(palette.separator).frame(height: 1) }
            if isSelected {
                let fill = tableFocused ? AnyShapeStyle(.tint.opacity(palette.rowSelectionOpacity)) : AnyShapeStyle(palette.fill)
                if look.insetSelection {
                    RoundedRectangle(cornerRadius: TableMetrics.insetSelectionRadius).fill(fill)
                        .padding(.horizontal, TableMetrics.insetSelectionMargin)
                } else {
                    Rectangle().fill(fill)
                }
            }
        }
    }
}

/// The alternating stripes below a table's last row, to the bottom of the
/// table. Drawn from the rows' state when it draws (the rows' count and
/// where they end are known after layout).
struct TableStripeFiller: View {
    let state: () -> LazyContainerState?
    let rowHeight: CGFloat
    let rounded: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let color = ControlPalette(scheme).fill.opacity(0.35)
        let state = state
        let rowHeight = rowHeight
        let rounded = rounded
        Canvas { ctx, size in
            guard let s = state(), let end = s.starts.last, rowHeight > 0 else { return }
            var index = s.items.count
            var y = end
            while y < size.height {
                if index % 2 == 1 {
                    let r = CGRect(x: 0, y: y, width: size.width, height: rowHeight)
                    if rounded {
                        let inset = r.insetBy(dx: TableMetrics.insetSelectionMargin, dy: 0)
                        ctx.fill(Path(roundedRect: inset, cornerRadius: TableMetrics.insetSelectionRadius), with: .color(color))
                    } else {
                        ctx.fill(Path(r), with: .color(color))
                    }
                }
                index += 1
                y += rowHeight
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The disclosure chevron of an outline row (rotates when expanded).
struct TableDisclosureChevron: View {
    let isExpanded: Bool
    let toggle: @MainActor () -> Void

    var body: some View {
        Image(systemName: "chevron.right")
            .resizable()
            .frame(width: 9, height: 9)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .foregroundStyle(.secondary)
            .frame(width: TableMetrics.chevronWidth, height: 16)
            .contentShape(Rectangle())
            .gesture(TapGesture().onEnded { toggle() })
            .accessibilityHidden(true)
    }
}

/// A section's header row: the whole width, secondary semibold text; a
/// chevron when the section can collapse.
struct TableSectionHeaderView: View {
    let item: LazyItem
    let content: AnyView

    var body: some View {
        HStack(spacing: 4) {
            if let o = item.outline {
                TableDisclosureChevron(isExpanded: o.isExpanded, toggle: o.toggle)
            }
            content
                .font(.system(size: TableMetrics.headerFontSize, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, TableMetrics.cellPadding)
        .frame(maxWidth: .infinity, minHeight: TableMetrics.sectionHeaderHeight, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { item.outline?.toggle() }
        .accessibilityAttributes { a in
            a.children = .combine
            a.addTraits = .isHeader
            if let o = item.outline {
                a.isExpanded = o.isExpanded
                a.actions["expand or collapse"] = o.toggle
            }
        }
    }
}

// MARK: - Initialisers

extension Table {
    public init<Data: RandomAccessCollection>(_ data: Data, @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableForEachContent<Data> {
        self.init(rows: TableForEachContent(data: data), selection: nil, sortOrder: nil, columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Value.ID?>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableForEachContent<Data> {
        self.init(rows: TableForEachContent(data: data), selection: .single(selection), sortOrder: nil, columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Set<Value.ID>>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableForEachContent<Data> {
        self.init(rows: TableForEachContent(data: data), selection: .multiple(selection), sortOrder: nil, columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, sortOrder: Binding<[KeyPathComparator<Value>]>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableForEachContent<Data> {
        self.init(rows: TableForEachContent(data: data), selection: nil, sortOrder: sortOrder, columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Value.ID?>,
                                              sortOrder: Binding<[KeyPathComparator<Value>]>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableForEachContent<Data> {
        self.init(rows: TableForEachContent(data: data), selection: .single(selection), sortOrder: sortOrder, columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Set<Value.ID>>,
                                              sortOrder: Binding<[KeyPathComparator<Value>]>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableForEachContent<Data> {
        self.init(rows: TableForEachContent(data: data), selection: .multiple(selection), sortOrder: sortOrder, columns: columns())
    }
}

/// Trees: rows with children (`children` nil: a leaf; an empty array: a
/// row that can expand to nothing).
extension Table {
    public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableOutlineGroupContent<Data> {
        self.init(rows: TableOutlineGroupContent(data: data, children: children), selection: nil, sortOrder: nil, columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>, selection: Binding<Value.ID?>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableOutlineGroupContent<Data> {
        self.init(rows: TableOutlineGroupContent(data: data, children: children), selection: .single(selection), sortOrder: nil,
                  columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>, selection: Binding<Set<Value.ID>>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableOutlineGroupContent<Data> {
        self.init(rows: TableOutlineGroupContent(data: data, children: children), selection: .multiple(selection), sortOrder: nil,
                  columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>,
                                              sortOrder: Binding<[KeyPathComparator<Value>]>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableOutlineGroupContent<Data> {
        self.init(rows: TableOutlineGroupContent(data: data, children: children), selection: nil, sortOrder: sortOrder,
                  columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>, selection: Binding<Value.ID?>,
                                              sortOrder: Binding<[KeyPathComparator<Value>]>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableOutlineGroupContent<Data> {
        self.init(rows: TableOutlineGroupContent(data: data, children: children), selection: .single(selection),
                  sortOrder: sortOrder, columns: columns())
    }

    public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>, selection: Binding<Set<Value.ID>>,
                                              sortOrder: Binding<[KeyPathComparator<Value>]>,
                                              @TableColumnBuilder<Value> columns: () -> Columns)
        where Data.Element == Value, Rows == TableOutlineGroupContent<Data> {
        self.init(rows: TableOutlineGroupContent(data: data, children: children), selection: .multiple(selection),
                  sortOrder: sortOrder, columns: columns())
    }
}

/// Rows written out (`TableRow`, `ForEach`, `Section`, `DisclosureTableRow`).
extension Table {
    public init(of valueType: Value.Type, @TableColumnBuilder<Value> columns: () -> Columns,
                @TableRowBuilder<Value> rows: () -> Rows) {
        self.init(rows: rows(), selection: nil, sortOrder: nil, columns: columns())
    }

    public init(of valueType: Value.Type, selection: Binding<Value.ID?>, @TableColumnBuilder<Value> columns: () -> Columns,
                @TableRowBuilder<Value> rows: () -> Rows) {
        self.init(rows: rows(), selection: .single(selection), sortOrder: nil, columns: columns())
    }

    public init(of valueType: Value.Type, selection: Binding<Set<Value.ID>>, @TableColumnBuilder<Value> columns: () -> Columns,
                @TableRowBuilder<Value> rows: () -> Rows) {
        self.init(rows: rows(), selection: .multiple(selection), sortOrder: nil, columns: columns())
    }

    public init(of valueType: Value.Type = Value.self, sortOrder: Binding<[KeyPathComparator<Value>]>,
                @TableColumnBuilder<Value> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) {
        self.init(rows: rows(), selection: nil, sortOrder: sortOrder, columns: columns())
    }

    public init(of valueType: Value.Type = Value.self, selection: Binding<Value.ID?>,
                sortOrder: Binding<[KeyPathComparator<Value>]>, @TableColumnBuilder<Value> columns: () -> Columns,
                @TableRowBuilder<Value> rows: () -> Rows) {
        self.init(rows: rows(), selection: .single(selection), sortOrder: sortOrder, columns: columns())
    }

    public init(of valueType: Value.Type = Value.self, selection: Binding<Set<Value.ID>>,
                sortOrder: Binding<[KeyPathComparator<Value>]>, @TableColumnBuilder<Value> columns: () -> Columns,
                @TableRowBuilder<Value> rows: () -> Rows) {
        self.init(rows: rows(), selection: .multiple(selection), sortOrder: sortOrder, columns: columns())
    }
}
