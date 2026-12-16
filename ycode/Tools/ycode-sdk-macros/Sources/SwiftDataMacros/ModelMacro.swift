// SwiftData's `@Model` and its property macros. The SDK declares them in a
// plug-in module named SwiftDataMacros; Ycode's expansion is written from
// the public `PersistentModel` and `BackingData` protocols:
//
//     protocol PersistentModel: AnyObject, Observable, Hashable, Identifiable {
//         init(backingData: any BackingData<Self>)
//         var persistentBackingData: any BackingData<Self> { get set }
//         static var schemaMetadata: [Schema.PropertyMetadata] { get }
//     }
//
// `@Model final class Trip { var name: String; @Attribute(.unique) var code = "" }`
// gets, through the macro's roles:
//
// - memberAttribute: `@_PersistedProperty` on each stored `var` that isn't
//   `@Transient` (`@_TransformablePersistedProperty` when its `@Attribute`
//   has `.transformable(by:)`);
// - member: the backing data (`_$backingData`, made by the public
//   `createBackingData()`, and `persistentBackingData`), `schemaMetadata`
//   (one `Schema.PropertyMetadata` per persisted property, with its default
//   value and its `@Attribute`/`@Relationship` options as a
//   `Schema.Attribute`/`Schema.Relationship`), `init(backingData:)`, the
//   observation registrar, and `_SwiftDataNoType`;
// - extension: the `PersistentModel` (and `Observable`) conformance.
//
// A persisted property reads and writes the backing data through the
// public `getValue(forKey:)`/`setValue(forKey:to:)` and tells observers, as
// `@Observable` does. Its peer `_name: _SwiftDataNoType` holds nothing; it
// is what the property's init accessor initializes, so an initializer must
// still set every persisted property, as for stored properties.
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import YcodeMacroSupport

/// One persisted property of a model, as written.
struct PersistedProperty {
    var name: String
    var type: TypeSyntax?
    var initializer: ExprSyntax?
    /// The arguments of its `@Attribute(…)`, if any.
    var attribute: AttributeSyntax?
    /// The arguments of its `@Relationship(…)`, if any.
    var relationship: AttributeSyntax?

    var isTransformable: Bool {
        attribute?.arguments?.trimmedDescription.contains("transformable") ?? false
    }

    /// The stored `var`s of a model that SwiftData persists, or nil for a
    /// member that isn't one. `unmarked` also refuses one that already
    /// carries a persisted-property macro (for the member-attribute role).
    init?(_ member: some DeclSyntaxProtocol, unmarked: Bool = false) {
        guard let variable = member.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.var),
              variable.bindings.count == 1, let binding = variable.bindings.first,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
              binding.accessorBlock == nil,
              !variable.modifiers.contains(where: { [.keyword(.static), .keyword(.class), .keyword(.lazy)].contains($0.name.tokenKind) })
        else { return nil }
        name = pattern.identifier.trimmedDescription
        if name.hasPrefix("_$") { return nil }
        type = binding.typeAnnotation?.type.trimmed
        initializer = binding.initializer?.value.trimmed
        for element in variable.attributes {
            guard let attribute = element.as(AttributeSyntax.self) else { continue }
            switch Self.attributeName(attribute) {
            case "Transient", "ObservationIgnored": return nil
            case "_PersistedProperty", "_TransformablePersistedProperty": if unmarked { return nil }
            case "Attribute": self.attribute = attribute
            case "Relationship": relationship = attribute
            default: break
            }
        }
    }

    /// The attribute's last name component (`Attribute` for `@SwiftData.Attribute`).
    static func attributeName(_ attribute: AttributeSyntax) -> String {
        if let member = attribute.attributeName.as(MemberTypeSyntax.self) { return member.name.text }
        return attribute.attributeName.as(IdentifierTypeSyntax.self)?.name.text ?? attribute.attributeName.trimmedDescription
    }

    var plainName: String { name.hasPrefix("`") ? String(name.dropFirst().dropLast()) : name }

    /// `defaultValue:` for the schema: the initial value, typed when the
    /// property's type is written.
    var defaultValue: String {
        guard let initializer else { return "nil" }
        guard let type else { return initializer.description }
        return "\(initializer) as \(type)"
    }

    /// `metadata:` for the schema.
    var metadata: String {
        if let attribute { return "SwiftData.Schema.Attribute(\(attribute.arguments?.trimmedDescription ?? ""))" }
        if let relationship { return "SwiftData.Schema.Relationship(\(relationship.arguments?.trimmedDescription ?? ""))" }
        return "nil"
    }
}

public struct PersistentModelMacro: MemberMacro, MemberAttributeMacro, ExtensionMacro {
    static func modelClass(_ declaration: some DeclGroupSyntax, in context: some MacroExpansionContext, node: AttributeSyntax) -> ClassDeclSyntax? {
        guard let model = declaration.as(ClassDeclSyntax.self) else {
            context.diagnose(Diagnostic(node: node, message: MacroMessage("'@Model' can only be applied to a class", id: "model-not-class")))
            return nil
        }
        return model
    }

    public static func expansion(of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
                                 providingAttributesFor member: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AttributeSyntax] {
        guard declaration.is(ClassDeclSyntax.self), let property = PersistedProperty(member, unmarked: true) else { return [] }
        return [property.isTransformable ? "@_TransformablePersistedProperty" : "@_PersistedProperty"]
    }

    public static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                                 conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let model = modelClass(declaration, in: context, node: node) else { return [] }
        let name = model.name.text
        let properties = model.memberBlock.members.compactMap { PersistedProperty($0.decl) }
        let metadata = properties.map { p in
            "SwiftData.Schema.PropertyMetadata(name: \"\(p.plainName)\", keypath: \\\(name).\(p.name), "
                + "defaultValue: \(p.defaultValue), metadata: \(p.metadata))"
        }
        let schema = ArrayExprSyntax(elements: ArrayElementListSyntax(metadata.enumerated().map { index, entry in
            ArrayElementSyntax(leadingTrivia: .newline, expression: ExprSyntax(stringLiteral: entry),
                               trailingComma: index < metadata.count - 1 ? .commaToken() : nil)
        }), rightSquare: .rightSquareToken(leadingTrivia: metadata.isEmpty ? [] : .newline))
        let peers = properties.map { "    _\($0.plainName) = _SwiftDataNoType()\n" }.joined()
        return [
            """
            @SwiftData.Transient
            private var _$backingData: any SwiftData.BackingData<\(raw: name)> = \(raw: name).createBackingData()
            """,
            """
            public var persistentBackingData: any SwiftData.BackingData<\(raw: name)> {
                get { _$backingData }
                set { _$backingData = newValue }
            }
            """,
            """
            public static var schemaMetadata: [SwiftData.Schema.PropertyMetadata] {
                \(schema)
            }
            """,
            """
            public required init(backingData: any SwiftData.BackingData<\(raw: name)>) {
            \(raw: peers)    self.persistentBackingData = backingData
            }
            """,
            """
            @SwiftData.Transient
            private let _$observationRegistrar = Observation.ObservationRegistrar()
            """,
            "struct _SwiftDataNoType {}",
        ]
    }

    public static func expansion(of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
                                 providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax],
                                 in context: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        guard declaration.is(ClassDeclSyntax.self) else { return [] }
        let names = protocols.map(\.trimmedDescription)
        var conformances: [String] = []
        if names.contains(where: { $0.hasSuffix("PersistentModel") }) { conformances.append("SwiftData.PersistentModel") }
        if names.contains(where: { $0.hasSuffix("Observable") }) { conformances.append("Observation.Observable") }
        return try conformances.map { try ExtensionDeclSyntax("extension \(type.trimmed): \(raw: $0) {}") }
    }
}

/// `@_PersistedProperty`: a model's stored property, kept in its backing data.
public struct PersistedPropertyMacro: AccessorMacro, PeerMacro {
    static let getter = "getValue", setter = "setValue"

    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        accessors(declaration, get: getter, set: setter)
    }

    static func accessors(_ declaration: some DeclSyntaxProtocol, get: String, set: String) -> [AccessorDeclSyntax] {
        guard let property = PersistedProperty(declaration) else { return [] }
        let key = "\\.\(property.name)", peer = "_" + property.plainName
        return [
            """
            @storageRestrictions(accesses: _$backingData, initializes: \(raw: peer))
            init(initialValue) {
                _$backingData.\(raw: set)(forKey: \(raw: key), to: initialValue)
                \(raw: peer) = _SwiftDataNoType()
            }
            """,
            """
            get {
                _$observationRegistrar.access(self, keyPath: \(raw: key))
                return self.\(raw: get)(forKey: \(raw: key))
            }
            """,
            """
            set {
                _$observationRegistrar.withMutation(of: self, keyPath: \(raw: key)) {
                    self.\(raw: set)(forKey: \(raw: key), to: newValue)
                }
            }
            """,
        ]
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let property = PersistedProperty(declaration) else { return [] }
        return ["@SwiftData.Transient private var _\(raw: property.plainName): _SwiftDataNoType"]
    }
}

/// `@_TransformablePersistedProperty`: a persisted property whose value a
/// value transformer stores (`@Attribute(.transformable(by:))`).
public struct TransformablePersistedPropertyMacro: AccessorMacro, PeerMacro {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        PersistedPropertyMacro.accessors(declaration, get: "getTransformableValue", set: "setTransformableValue")
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        try PersistedPropertyMacro.expansion(of: node, providingPeersOf: declaration, in: context)
    }
}

/// `@Attribute(…)`: options that `@Model` reads into the schema; nothing of its own.
public struct AttributePropertyMacro: PeerMacro {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        []
    }
}

/// `@Relationship(…)`: options that `@Model` reads into the schema; nothing of its own.
public struct RelationshipPropertyMacro: PeerMacro {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        []
    }
}

/// `@Transient`: the property stays an ordinary stored property.
public struct TransientPropertyMacro: PeerMacro {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        []
    }
}
