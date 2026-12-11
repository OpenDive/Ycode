// `@Query` (the SwiftData–SwiftUI overlay) and `@ModelActor`.
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import YcodeMacroSupport

/// `@Query(…) var items: [Item]`: the overlay's public `Query<Element, Result>`
/// dynamic property, made with the macro's own arguments (its initializers
/// take the same ones), as the peer `_items`, and `items` reads its value.
public struct QueryMacro: AccessorMacro, PeerMacro {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        guard let property = try? AttachedProperty(declaration, macro: "Query"), property.type != nil else { return [] }
        return ["get { _\(raw: property.plainName).wrappedValue }"]
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let property: AttachedProperty
        do { property = try AttachedProperty(declaration, macro: "Query") } catch let message as MacroMessage {
            context.diagnose(Diagnostic(node: node, message: message))
            return []
        }
        guard let type = property.type, let element = element(of: type) else {
            context.diagnose(Diagnostic(node: declaration, message: MacroMessage(
                "'@Query' needs the result's type: '@Query var \(property.name): [Model]'", id: "query-type")))
            return []
        }
        var arguments = ""
        if case .argumentList(let list) = node.arguments { arguments = list.trimmedDescription }
        return ["private var _\(raw: property.plainName): _SwiftData_SwiftUI.Query<\(element), \(type)> = _SwiftData_SwiftUI.Query(\(raw: arguments))"]
    }

    /// The model type of a query's result: `[Item]`, `Array<Item>`, or the
    /// first argument of `SectionedResults<Item, Key>`.
    static func element(of type: TypeSyntax) -> TypeSyntax? {
        if let array = type.as(ArrayTypeSyntax.self) { return array.element.trimmed }
        let generic = type.as(IdentifierTypeSyntax.self).map { ($0.name.text, $0.genericArgumentClause) }
            ?? type.as(MemberTypeSyntax.self).map { ($0.name.text, $0.genericArgumentClause) }
        guard let (name, clause) = generic, ["Array", "SectionedResults"].contains(name), let first = clause?.arguments.first else { return nil }
        return TypeSyntax(stringLiteral: first.argument.trimmedDescription)
    }
}

/// `@ModelActor actor Importer {}`: a model executor on a context of its own
/// and `init(modelContainer:)`, as SwiftData's documentation describes.
public struct PersistentModelActorMacro: MemberMacro, ExtensionMacro {
    public static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                                 conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard declaration.is(ActorDeclSyntax.self) else {
            context.diagnose(Diagnostic(node: node, message: MacroMessage("'@ModelActor' can only be applied to an actor", id: "model-actor")))
            return []
        }
        return [
            "nonisolated let modelExecutor: any SwiftData.ModelExecutor",
            "nonisolated let modelContainer: SwiftData.ModelContainer",
            """
            init(modelContainer: SwiftData.ModelContainer) {
                let modelContext = SwiftData.ModelContext(modelContainer)
                self.modelExecutor = SwiftData.DefaultSerialModelExecutor(modelContext: modelContext)
                self.modelContainer = modelContainer
            }
            """,
        ]
    }

    public static func expansion(of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
                                 providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax],
                                 in context: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        guard declaration.is(ActorDeclSyntax.self), !protocols.isEmpty else { return [] }
        return [try ExtensionDeclSyntax("extension \(type.trimmed): SwiftData.ModelActor {}")]
    }
}

/// `#Unique<Model>([\.a, \.b])` and `#Index<Model>(…)`: the public schema has
/// `Schema.Unique` and `Schema.Index`, but how a model hands them to its
/// schema isn't in the public declarations, so Ycode doesn't apply them yet
/// and says so (docs/beta7/b7-macros.md, "Questions").
public struct UniqueConstraintsMacro: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        context.diagnose(Diagnostic(node: node, message: MacroMessage(
            "Ycode doesn't apply '#Unique' in builds on Linux yet: the store won't enforce it", id: "unique", severity: .warning)))
        return []
    }
}

public struct IndexMacro: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        context.diagnose(Diagnostic(node: node, message: MacroMessage(
            "Ycode doesn't apply '#Index' in builds on Linux yet: the store won't create the index", id: "index", severity: .warning)))
        return []
    }
}
