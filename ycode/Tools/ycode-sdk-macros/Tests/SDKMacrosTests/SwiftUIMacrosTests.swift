import PreviewsMacros
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import SwiftUIMacros
import Testing

/// swift-syntax's expansion check, reporting through Swift Testing.
func expand(_ source: String, _ expanded: String, diagnostics: [DiagnosticSpec] = [], macros: [String: Macro.Type],
            conformances: [String] = [], sourceLocation: Testing.SourceLocation = #_sourceLocation) {
    let specs = macros.mapValues { MacroSpec(type: $0, conformances: conformances.map { TypeSyntax(stringLiteral: $0) }) }
    assertMacroExpansion(source, expandedSource: expanded, diagnostics: diagnostics,
                         macroSpecs: specs, indentationWidth: .spaces(4)) { failure in
        Issue.record(Comment(rawValue: failure.message), sourceLocation: sourceLocation)
    }
}

let state: [String: Macro.Type] = ["State": StateMacro.self]

@Suite struct StateMacroTests {
    @Test func typedWithInitialValue() {
        expand("""
        struct V {
            @State private var count: Int = 0
        }
        """, """
        struct V {
            private var count: Int {
                @storageRestrictions(initializes: _count)
                init(initialValue) {
                    _count = SwiftUICore.State(wrappedValue: initialValue)
                }
                get {
                    _count.wrappedValue
                }
                nonmutating set {
                    _count.wrappedValue = newValue
                }
            }

            private var _count: SwiftUICore.State<Int>

            private var $count: SwiftUICore.Binding<Int> {
                _count.projectedValue
            }
        }
        """, macros: state)
    }

    @Test func typeGuessedFromTheInitialValue() {
        expand("""
        struct V {
            @State var model = Model()
        }
        """, """
        struct V {
            var model {
                @storageRestrictions(initializes: _model)
                init(initialValue) {
                    _model = SwiftUICore.State(wrappedValue: initialValue)
                }
                get {
                    _model.wrappedValue
                }
                nonmutating set {
                    _model.wrappedValue = newValue
                }
            }

            private var _model: SwiftUICore.State<Model>

            var $model: SwiftUICore.Binding<Model> {
                _model.projectedValue
            }
        }
        """, macros: state)
    }

    @Test(arguments: [
        ("0", "Int"), ("-1.5", "Double"), (#""a""#, "String"), ("true", "Bool"), ("[1, 2]", "[Int]"),
        ("[Item]()", "[Item]"), ("Set<Int>()", "Set<Int>"), ("Foo.Bar()", "Foo.Bar"), ("Model.init(x: 1)", "Model"),
        ("0 as Double", "Double"), (#"["a": 1]"#, "[String: Int]"), ("[String: Int]()", "[String: Int]"),
    ])
    func typeGuesses(value: String, type: String) {
        expand("@State var x = \(value)", """
        var x {
            @storageRestrictions(initializes: _x)
            init(initialValue) {
                _x = SwiftUICore.State(wrappedValue: initialValue)
            }
            get {
                _x.wrappedValue
            }
            nonmutating set {
                _x.wrappedValue = newValue
            }
        }

        private var _x: SwiftUICore.State<\(type)>

        var $x: SwiftUICore.Binding<\(type)> {
            _x.projectedValue
        }
        """, macros: state)
    }

    @Test func optionalWithoutInitialValueStartsAtNil() {
        expand("@State var selection: Item?", """
        var selection: Item? {
            @storageRestrictions(initializes: _selection)
            init(initialValue) {
                _selection = SwiftUICore.State(wrappedValue: initialValue)
            }
            get {
                _selection.wrappedValue
            }
            nonmutating set {
                _selection.wrappedValue = newValue
            }
        }

        private var _selection: SwiftUICore.State<Item?> = SwiftUICore.State(wrappedValue: nil)

        var $selection: SwiftUICore.Binding<Item?> {
            _selection.projectedValue
        }
        """, macros: state)
    }

    @Test func attributeInitialValue() {
        expand("@State(initialValue: 3) var n: Int", """
        var n: Int {
            @storageRestrictions(initializes: _n)
            init(initialValue) {
                _n = SwiftUICore.State(wrappedValue: initialValue)
            }
            get {
                _n.wrappedValue
            }
            nonmutating set {
                _n.wrappedValue = newValue
            }
        }

        private var _n: SwiftUICore.State<Int> = SwiftUICore.State(wrappedValue: 3)

        var $n: SwiftUICore.Binding<Int> {
            _n.projectedValue
        }
        """, macros: state)
    }

    @Test func unknownTypeInfersTheStorageAndWarns() {
        expand("@State var items = Item.samples", """
        var items {
            @storageRestrictions(initializes: _items)
            init(initialValue) {
                _items = SwiftUICore.State._makeStorage(initialValue: initialValue)
            }
            get {
                _items.wrappedValue
            }
            nonmutating set {
                _items.wrappedValue = newValue
            }
        }

        private var _items = SwiftUICore.State._makeStorage({
                Item.samples
            })
        """, diagnostics: [DiagnosticSpec(
            message: "'@State' can't tell the type of 'items' from its initial value, so '$items' is unavailable; "
                + "write the type ('@State var items: Type = …')", line: 1, column: 1, severity: .warning)],
        macros: state)
    }

    @Test func inAClassTheSetterIsPlain() {
        expand("""
        final class C {
            @State var n: Int = 1
        }
        """, """
        final class C {
            var n: Int {
                @storageRestrictions(initializes: _n)
                init(initialValue) {
                    _n = SwiftUICore.State(wrappedValue: initialValue)
                }
                get {
                    _n.wrappedValue
                }
                set {
                    _n.wrappedValue = newValue
                }
            }

            private var _n: SwiftUICore.State<Int>

            var $n: SwiftUICore.Binding<Int> {
                _n.projectedValue
            }
        }
        """, macros: state)
    }

    @Test func letIsAnError() {
        expand("@State let n: Int = 1", "let n: Int = 1",
               diagnostics: [DiagnosticSpec(message: "'@State' requires a 'var' property", line: 1, column: 1)], macros: state)
    }
}

let entry: [String: Macro.Type] = ["Entry": EntryMacro.self]

@Suite struct EntryMacroTests {
    @Test func environmentEntry() {
        expand("""
        extension EnvironmentValues {
            @Entry var accent: Color = .blue
        }
        """, """
        extension EnvironmentValues {
            var accent: Color {
                get {
                    self[__Key_accent.self]
                }
                set {
                    self[__Key_accent.self] = newValue
                }
            }

            private struct __Key_accent: SwiftUICore.EnvironmentKey {
                #_EntryDefaultValue(.blue as Color, macroName: "Entry")
            }
        }
        """, macros: entry)
    }

    @Test func optionalTransactionEntryDefaultsToNil() {
        expand("""
        extension Transaction {
            @Entry var tag: String?
        }
        """, """
        extension Transaction {
            var tag: String? {
                get {
                    self[__Key_tag.self]
                }
                set {
                    self[__Key_tag.self] = newValue
                }
            }

            private struct __Key_tag: SwiftUICore.TransactionKey {
                #_EntryDefaultValue(nil as String?, macroName: "Entry")
            }
        }
        """, macros: entry)
    }

    @Test func focusedValueEntry() {
        expand("""
        extension FocusedValues {
            @Entry var document: Document?
        }
        """, """
        extension FocusedValues {
            var document: Document? {
                get {
                    self[__Key_document.self]
                }
                set {
                    self[__Key_document.self] = newValue
                }
            }

            private struct __Key_document: SwiftUI.FocusedValueKey {
                typealias Value = Document
            }
        }
        """, macros: entry)
    }

    @Test func outsideAnEntryContainerIsAnError() {
        expand("""
        struct S {
            @Entry var x: Int = 1
        }
        """, """
        struct S {
            var x: Int = 1
        }
        """, diagnostics: [DiagnosticSpec(
            message: "'@Entry' can only be used in an extension of EnvironmentValues, Transaction, ContainerValues or FocusedValues",
            line: 2, column: 5)], macros: entry)
    }

    @Test func defaultValues() {
        let macros: [String: Macro.Type] = ["_EntryDefaultValue": SendableEntryDefaultMacro.self]
        expand(#"#_EntryDefaultValue(1 as Int, macroName: "Entry")"#, "static let defaultValue = 1 as Int", macros: macros)
        let unsafe: [String: Macro.Type] = ["_EntryDefaultValue": UnsafeEntryDefaultMacro.self]
        expand(#"#_EntryDefaultValue(Model() as Model, macroName: "Entry")"#,
               "nonisolated(unsafe) static let defaultValue = Model() as Model", macros: unsafe)
    }
}

@Suite struct PreviewsMacrosTests {
    @Test func previewsExpandToNothing() {
        expand("""
        struct V {}
        #Preview {
            V()
        }
        """, """
        struct V {}
        """, macros: ["Preview": SwiftUIView.self])
    }
}
