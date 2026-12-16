// `@State` as a macro (SwiftUICore, 27.x SDKs): the SDK declares
//
//     @attached(accessor, names: named(init), named(get), named(set))
//     @attached(peer, names: prefixed(`_`), prefixed(__), prefixed(`$`))
//     macro State() / State(initialValue:) / State(wrappedValue:)
//
// next to the `State<Value>` property wrapper, and the compiler picks the
// macro for `@State`. Ycode's expansion gives the property the documented
// property-wrapper semantics through the public `State<Value>`:
//
//     @State private var count: Int = 0
//
// becomes
//
//     private var count: Int = 0 {
//         @storageRestrictions(initializes: _count)
//         init(initialValue) { _count = SwiftUICore.State(wrappedValue: initialValue) }
//         get { _count.wrappedValue }
//         nonmutating set { _count.wrappedValue = newValue }
//     }
//     private var _count: SwiftUICore.State<Int>
//     private var $count: SwiftUICore.Binding<Int> { _count.projectedValue }
//
// so `count` reads and writes the view's state, `_count` is the `State`
// (an initializer can assign `_count = State(initialValue: …)`), and `$count`
// is the binding. A memberwise initializer takes `count`, as with the
// property wrapper. The type comes from the annotation, else from the initial
// value when its syntax says it (`0`, `""`, `Model()`, `[Item]()`); otherwise
// the storage is inferred from the value (`State._makeStorage({ … })`) and
// `$count` can't be declared (a warning says to add the type).
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import YcodeMacroSupport

public struct StateMacro: AccessorMacro, PeerMacro {
    /// The pieces of one `@State` property.
    struct Plan {
        var property: AttachedProperty
        /// The value type: written, or guessed from the initial value.
        var type: TypeSyntax?
        /// `@State(initialValue: v)` or `@State(wrappedValue: v)`.
        var attributeValue: ExprSyntax?

        init(node: AttributeSyntax, declaration: some DeclSyntaxProtocol) throws {
            property = try AttachedProperty(declaration, macro: "State")
            if property.isLet {
                throw MacroMessage("'@State' requires a 'var' property", id: "state-let")
            }
            if property.isStatic {
                throw MacroMessage("'@State' can't be applied to a static property", id: "state-static")
            }
            if case .argumentList(let arguments) = node.arguments, let first = arguments.first {
                attributeValue = first.expression.trimmed
            }
            type = property.type ?? (property.initializer ?? attributeValue).flatMap(TypeGuess.type(of:))
            if type == nil, property.initializer == nil, attributeValue == nil {
                throw MacroMessage("'@State' needs a type annotation or an initial value", id: "state-untyped")
            }
        }

        var storage: String { "_" + property.plainName }

        /// The value the storage starts with when the property itself has no
        /// initial value: the attribute's value, or nil for an optional.
        var defaultStorageValue: ExprSyntax? {
            if property.initializer != nil { return nil }
            if let attributeValue { return attributeValue }
            if let type, TypeGuess.isOptional(type) { return "nil" }
            return nil
        }
    }

    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        guard let plan = try? Plan(node: node, declaration: declaration) else { return [] }
        let storage = plan.storage
        let make: ExprSyntax = plan.type == nil
            ? "SwiftUICore.State._makeStorage(initialValue: initialValue)"
            : "SwiftUICore.State(wrappedValue: initialValue)"
        let set: AccessorDeclSyntax = context.isInReferenceType
            ? "set { \(raw: storage).wrappedValue = newValue }"
            : "nonmutating set { \(raw: storage).wrappedValue = newValue }"
        return [
            """
            @storageRestrictions(initializes: \(raw: storage))
            init(initialValue) {
                \(raw: storage) = \(make)
            }
            """,
            "get { \(raw: storage).wrappedValue }",
            set,
        ]
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let plan: Plan
        do {
            plan = try Plan(node: node, declaration: declaration)
        } catch let message as MacroMessage {
            context.diagnose(Diagnostic(node: node, message: message))
            return []
        }
        let name = plan.property.plainName
        guard let type = plan.type else {
            // No type to write: the storage's type comes from the value, read
            // lazily, and replaced by the init accessor's value.
            let value = plan.property.initializer ?? plan.attributeValue ?? "nil"
            context.diagnose(Diagnostic(node: declaration, message: MacroMessage(
                "'@State' can't tell the type of '\(name)' from its initial value, so '$\(name)' is unavailable; "
                    + "write the type ('@State var \(name): Type = …')", id: "state-no-projection", severity: .warning)))
            return ["private var \(raw: plan.storage) = SwiftUICore.State._makeStorage({ \(value) })"]
        }
        var storage: DeclSyntax = "private var \(raw: plan.storage): SwiftUICore.State<\(type)>"
        if let value = plan.defaultStorageValue {
            storage = "private var \(raw: plan.storage): SwiftUICore.State<\(type)> = SwiftUICore.State(wrappedValue: \(value))"
        }
        return [
            storage,
            "\(raw: plan.property.accessPrefix)var $\(raw: name): SwiftUICore.Binding<\(type)> { \(raw: plan.storage).projectedValue }",
        ]
    }
}
