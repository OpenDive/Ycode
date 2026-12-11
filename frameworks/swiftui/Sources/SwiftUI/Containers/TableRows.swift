import Foundation
#if OPENVIEWS_RENAMED
import OpenViewsCore
#else
import SwiftUICore
#endif

// Table rows (beta 7, #54; public API names: `TableRowContent`, `TableRow`,
// `TableRowBuilder`, `TableForEachContent`, `TableOutlineGroupContent`,
// `DisclosureTableRow`, `TableHeaderRowContent`, `EmptyTableRowContent`,
// `TupleTableRowContent`, `ForEach` and `Section` as row content,
// `contextMenu(menuItems:)` on rows).
//
// Design (Ycode's): row content is lowered onto the lazy container items
// `List` uses. Each row is an item whose view is a `TableRowLeaf` carrying
// the row's value; the table's row wrapper (Table.swift) draws the leaf's
// cells. A row's selection value is its value's `id`. Outline rows
// (`Table(_:children:)`, `DisclosureTableRow`) are items with a depth and
// an expansion state, as in a list; a section is a header item followed by
// its rows. Only the rows that scroll into view build their cells.

// MARK: - Row content

/// Rows of a table.
@MainActor @preconcurrency
public protocol TableRowContent<TableRowValue> {
    associatedtype TableRowValue: Identifiable
    /// The rows as lazy container content (Ycode's lowering).
    var _tableRows: AnyView { get }
    /// Whether any row can be an outline row (the table then reserves the
    /// disclosure chevron's space in every row).
    var _tableHasOutline: Bool { get }
}

extension TableRowContent {
    public var _tableHasOutline: Bool { false }
}

/// One row as the table's lazy container carries it; the table draws its
/// cells (the leaf itself draws nothing).
struct TableRowLeaf<Value: Identifiable>: View {
    let value: Value
    var menu: AnyView?
    var body: some View { EmptyView() }
}

/// A leaf of any value type (row modifiers rewrite leaves).
@MainActor
protocol AnyTableRowLeaf {
    func withMenu(_ menu: AnyView) -> any View
}

extension TableRowLeaf: AnyTableRowLeaf {
    func withMenu(_ menu: AnyView) -> any View {
        var l = self
        if l.menu == nil { l.menu = menu }
        return l
    }
}

/// A single row for a value.
public struct TableRow<Value: Identifiable>: TableRowContent {
    public typealias TableRowValue = Value
    let value: Value

    public init(_ value: Value) { self.value = value }

    public var _tableRows: AnyView {
        // A one-element `ForEach` gives the row its ID (selection value).
        AnyView(ForEach(CollectionOfOne(value)) { TableRowLeaf(value: $0) })
    }
}

/// The rows of a collection (`Table(_:)`).
public struct TableForEachContent<Data: RandomAccessCollection>: TableRowContent where Data.Element: Identifiable {
    public typealias TableRowValue = Data.Element
    let data: Data

    public var _tableRows: AnyView { AnyView(ForEach(data) { TableRowLeaf(value: $0) }) }
}

/// The rows of a tree (`Table(_:children:)`).
public struct TableOutlineGroupContent<Data: RandomAccessCollection>: TableRowContent where Data.Element: Identifiable {
    public typealias TableRowValue = Data.Element
    let data: Data
    let children: KeyPath<Data.Element, Data?>

    public var _tableRows: AnyView {
        AnyView(OutlineGroup(data, children: children) { TableRowLeaf(value: $0) })
    }

    public var _tableHasOutline: Bool { true }
}

/// No rows.
public struct EmptyTableRowContent<Value: Identifiable>: TableRowContent {
    public typealias TableRowValue = Value
    public init() {}
    public var _tableRows: AnyView { AnyView(EmptyView()) }
}

/// Several row contents in order (what the row builder makes).
public struct TupleTableRowContent<Value: Identifiable>: TableRowContent {
    public typealias TableRowValue = Value
    let parts: [AnyView]
    var hasOutline = false
    public var _tableRows: AnyView { AnyView(TableRowParts(parts: parts)) }
    public var _tableHasOutline: Bool { hasOutline }
}

/// Builds a table's rows.
@MainActor @resultBuilder
public struct TableRowBuilder<Value: Identifiable> {
    public static func buildExpression<C: TableRowContent>(_ content: C) -> TupleTableRowContent<Value>
        where C.TableRowValue == Value {
        TupleTableRowContent(parts: [content._tableRows], hasOutline: content._tableHasOutline)
    }

    public static func buildBlock(_ parts: TupleTableRowContent<Value>...) -> TupleTableRowContent<Value> {
        TupleTableRowContent(parts: parts.flatMap(\.parts), hasOutline: parts.contains(where: \.hasOutline))
    }

    public static func buildOptional(_ part: TupleTableRowContent<Value>?) -> TupleTableRowContent<Value> {
        part ?? TupleTableRowContent(parts: [])
    }

    public static func buildEither(first: TupleTableRowContent<Value>) -> TupleTableRowContent<Value> { first }
    public static func buildEither(second: TupleTableRowContent<Value>) -> TupleTableRowContent<Value> { second }
    public static func buildLimitedAvailability(_ part: TupleTableRowContent<Value>) -> TupleTableRowContent<Value> { part }

    public static func buildArray(_ parts: [TupleTableRowContent<Value>]) -> TupleTableRowContent<Value> {
        TupleTableRowContent(parts: parts.flatMap(\.parts), hasOutline: parts.contains(where: \.hasOutline))
    }
}

// MARK: - ForEach rows

extension ForEach: TableRowContent where Content: TableRowContent {
    public typealias TableRowValue = Content.TableRowValue

    public var _tableRows: AnyView {
        let content = content
        return AnyView(ForEach<Data, ID, AnyView>(_data: data, idOf: idOf) { content($0)._tableRows })
    }

    public var _tableHasOutline: Bool { data.first.map { content($0)._tableHasOutline } ?? false }
}

extension ForEach where Content: TableRowContent {
    /// Rows for each element of a collection of identifiable values.
    public init<V>(_ data: Data, @TableRowBuilder<V> content: @escaping (Data.Element) -> Content)
        where ID == Data.Element.ID, Data.Element: Identifiable, V == Content.TableRowValue {
        self.init(_data: data, idOf: { $0.id }, content: content)
    }

    /// Rows for each element, identified by `id`.
    public init<V>(_ data: Data, id: KeyPath<Data.Element, ID>, @TableRowBuilder<V> content: @escaping (Data.Element) -> Content)
        where V == Content.TableRowValue {
        let kp = TableKeyPathBox(id)
        self.init(_data: data, idOf: { $0[keyPath: kp.value] }, content: content)
    }
}

struct TableKeyPathBox<Root, Value>: @unchecked Sendable {
    let value: KeyPath<Root, Value>
    init(_ v: KeyPath<Root, Value>) { value = v }
}

// MARK: - Disclosure rows

/// A row that shows or hides the rows below it.
public struct DisclosureTableRow<Label: TableRowContent, Content: TableRowContent>: TableRowContent
    where Label.TableRowValue == Content.TableRowValue {
    public typealias TableRowValue = Label.TableRowValue
    let label: Label
    let content: () -> Content
    let isExpanded: Binding<Bool>?

    public init<Value>(_ value: Value, isExpanded: Binding<Bool>? = nil, @TableRowBuilder<Value> content: @escaping () -> Content)
        where Value == Content.TableRowValue, Label == TableRow<Value> {
        label = TableRow(value)
        self.content = content
        self.isExpanded = isExpanded
    }

    public var _tableRows: AnyView {
        AnyView(TableDisclosureRows(label: label._tableRows, content: { content()._tableRows }, isExpanded: isExpanded))
    }

    public var _tableHasOutline: Bool { true }
}

// MARK: - Sections

/// A section's header row in a table.
public struct TableHeaderRowContent<Value: Identifiable, Content: View>: TableRowContent {
    public typealias TableRowValue = Value
    let content: Content
    public var _tableRows: AnyView { AnyView(content) }
}

extension Section: TableRowContent where Parent: TableRowContent, Content: TableRowContent, Footer: TableRowContent,
    Parent.TableRowValue == Content.TableRowValue, Footer.TableRowValue == Content.TableRowValue {
    public typealias TableRowValue = Content.TableRowValue

    public var _tableRows: AnyView {
        AnyView(TableSectionRows(header: header is EmptyTableRowContent<TableRowValue> ? nil : header._tableRows,
                                 rows: content._tableRows, isExpanded: tableSectionExpansion))
    }

    public var _tableHasOutline: Bool { content._tableHasOutline }
}

extension Section where Parent: TableRowContent, Content: TableRowContent, Footer: TableRowContent {
    /// The binding of a section made with `isExpanded:` (carried by its
    /// footer; Ycode's).
    var tableSectionExpansion: Binding<Bool>? {
        (footer as? any TableExpansionCarrying)?.expansion
    }
}

/// The footer of an expandable table section: no rows, and the expansion.
public struct _TableSectionFooter<Value: Identifiable>: TableRowContent, TableExpansionCarrying {
    public typealias TableRowValue = Value
    let expansion: Binding<Bool>?
    public var _tableRows: AnyView { AnyView(EmptyView()) }
}

protocol TableExpansionCarrying {
    var expansion: Binding<Bool>? { get }
}

extension Section {
    init(_header: Parent, content: Content, footer: Footer) {
        header = _header
        self.content = content
        self.footer = footer
    }

    /// A table section with a title.
    public init<V>(_ titleKey: LocalizedStringKey, @TableRowBuilder<V> content: () -> Content)
        where Parent == TableHeaderRowContent<V, Text>, Content: TableRowContent, Footer == _TableSectionFooter<V>, Content.TableRowValue == V {
        self.init(_header: TableHeaderRowContent(content: Text(titleKey)), content: content(), footer: _TableSectionFooter(expansion: nil))
    }

    @_disfavoredOverload
    public init<V, S: StringProtocol>(_ title: S, @TableRowBuilder<V> content: () -> Content)
        where Parent == TableHeaderRowContent<V, Text>, Content: TableRowContent, Footer == _TableSectionFooter<V>, Content.TableRowValue == V {
        self.init(_header: TableHeaderRowContent(content: Text(title)), content: content(), footer: _TableSectionFooter(expansion: nil))
    }

    /// A table section with a title that the user can collapse.
    public init<V>(_ titleKey: LocalizedStringKey, isExpanded: Binding<Bool>,
                   @TableRowBuilder<V> content: () -> Content)
        where Parent == TableHeaderRowContent<V, Text>, Content: TableRowContent, Footer == _TableSectionFooter<V>, Content.TableRowValue == V {
        self.init(_header: TableHeaderRowContent(content: Text(titleKey)), content: content(),
                  footer: _TableSectionFooter(expansion: isExpanded))
    }

    @_disfavoredOverload
    public init<V, S: StringProtocol>(_ title: S, isExpanded: Binding<Bool>,
                                      @TableRowBuilder<V> content: () -> Content)
        where Parent == TableHeaderRowContent<V, Text>, Content: TableRowContent, Footer == _TableSectionFooter<V>, Content.TableRowValue == V {
        self.init(_header: TableHeaderRowContent(content: Text(title)), content: content(),
                  footer: _TableSectionFooter(expansion: isExpanded))
    }

    /// A table section with a header view.
    public init<V, H: View>(@TableRowBuilder<V> content: () -> Content, @ViewBuilder header: () -> H)
        where Parent == TableHeaderRowContent<V, H>, Content: TableRowContent, Footer == _TableSectionFooter<V>, Content.TableRowValue == V {
        self.init(_header: TableHeaderRowContent(content: header()), content: content(), footer: _TableSectionFooter(expansion: nil))
    }

    /// A table section without a header.
    public init<V>(@TableRowBuilder<V> content: () -> Content)
        where Parent == EmptyTableRowContent<V>, Content: TableRowContent, Footer == _TableSectionFooter<V>, Content.TableRowValue == V {
        self.init(_header: EmptyTableRowContent(), content: content(), footer: _TableSectionFooter(expansion: nil))
    }
}

// MARK: - Row modifiers

extension TableRowContent {
    /// Items shown in a menu on a secondary click on these rows (a table's
    /// `contextMenu(forSelectionType:)` is used for rows without one).
    public func contextMenu<M: View>(@ViewBuilder menuItems: () -> M) -> some TableRowContent<TableRowValue> {
        TableRowsWithMenu<Self>(base: self, menu: AnyView(menuItems()))
    }
}

struct TableRowsWithMenu<Base: TableRowContent>: TableRowContent {
    typealias TableRowValue = Base.TableRowValue
    let base: Base
    let menu: AnyView

    var _tableRows: AnyView {
        let menu = menu
        return AnyView(TableRowItemsMap(base: base._tableRows) { view in
            (view as? any AnyTableRowLeaf)?.withMenu(menu) ?? view
        })
    }

    var _tableHasOutline: Bool { base._tableHasOutline }
}

// MARK: - Lowering onto lazy items

/// Several parts, enumerated in order.
struct TableRowParts: View, LazyItemEnumerating {
    let parts: [AnyView]
    var body: some View { EmptyView() }

    func _lazyItems(prefix: [AnyHashable], into items: inout LazyItems, context: LazyEnumerationContext) {
        for (i, p) in parts.enumerated() {
            enumerateLazyItems(p, prefix: prefix + [AnyHashable(i)], into: &items, context: context)
        }
    }
}

/// The items of `base` with each item's view rewritten by `map`.
struct TableRowItemsMap: View, LazyItemEnumerating {
    let base: AnyView
    let map: @MainActor (any View) -> any View
    var body: some View { EmptyView() }

    func _lazyItems(prefix: [AnyHashable], into items: inout LazyItems, context: LazyEnumerationContext) {
        var inner = LazyItems()
        enumerateLazyItems(base, prefix: prefix, into: &inner, context: context)
        let map = map
        for segment in inner.segments {
            switch segment {
            case .single(let it): items.append(remake(it, map))
            case .collection(let n, let make): items.append(count: n) { i in remake(make(i), map) }
            }
        }
    }
}

@MainActor
func remake(_ it: LazyItem, _ map: @escaping @MainActor (any View) -> any View) -> LazyItem {
    let make = it.make
    var out = LazyItem(key: it.key, id: it.id, role: it.role, make: { map(make()) })
    out.section = it.section
    out.sectionIndex = it.sectionIndex
    out.isFirstInSection = it.isFirstInSection
    out.isLastInSection = it.isLastInSection
    out.depth = it.depth
    out.outline = it.outline
    return out
}

/// A disclosure row: its label row with an expansion state, then (when
/// expanded) its content one level deeper.
struct TableDisclosureRows: View, LazyItemEnumerating {
    let label: AnyView
    let content: @MainActor () -> AnyView
    let isExpanded: Binding<Bool>?
    var body: some View { EmptyView() }

    func _lazyItems(prefix: [AnyHashable], into items: inout LazyItems, context: LazyEnumerationContext) {
        let key = AnyHashable(prefix)
        var labelItems = LazyItems()
        enumerateLazyItems(label, prefix: prefix + [AnyHashable("label")], into: &labelItems, context: context)
        guard !labelItems.segments.isEmpty else { return }
        let first = labelItems.item(at: 0)
        let binding = isExpanded
        let expanded = binding?.wrappedValue ?? context.isExpanded(key, default: context.initiallyExpanded(first.id))
        var row = remake(first) { $0 }
        row.depth = context.depth
        row.outline = .init(hasChildren: true, isExpanded: expanded, toggle: {
            if let b = binding { b.wrappedValue.toggle() } else { context.toggle(key, current: expanded) }
        }, parentKey: context.parentKey)
        items.append(row)
        guard expanded else { return }
        let saved = (context.depth, context.parentKey)
        context.depth += 1
        context.parentKey = row.key
        enumerateLazyItems(content(), prefix: prefix + [AnyHashable("content")], into: &items, context: context)
        (context.depth, context.parentKey) = saved
    }
}

/// A section: a header item (with an expansion state when bound) and its
/// rows.
struct TableSectionRows: View, LazyItemEnumerating {
    let header: AnyView?
    let rows: AnyView
    let isExpanded: Binding<Bool>?
    var body: some View { EmptyView() }

    func _lazyItems(prefix: [AnyHashable], into items: inout LazyItems, context: LazyEnumerationContext) {
        let key = AnyHashable(prefix)
        let index = context.sectionCount
        context.sectionCount += 1
        context.elementID = nil
        let start = items.count
        let expanded = isExpanded?.wrappedValue ?? true
        if let header {
            var item = LazyItem(key: AnyHashable(prefix + [AnyHashable("header")]), id: nil, role: .header, make: { header })
            if let b = isExpanded {
                item.outline = .init(hasChildren: true, isExpanded: expanded, toggle: { b.wrappedValue.toggle() }, parentKey: nil)
            }
            items.append(item)
        }
        let rowsStart = items.count
        if expanded {
            enumerateLazyItems(rows, prefix: prefix + [AnyHashable("rows")], into: &items, context: context)
        }
        items.markSection(key, index: index, from: start, to: items.count, rows: false)
        items.markSection(key, index: index, from: rowsStart, to: items.count, rows: true)
    }
}
