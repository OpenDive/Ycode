// Shared pieces for Ycode's SDK macro plug-ins: reading the property a macro
// is attached to, guessing a type from an initial value, and diagnostics.
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// A diagnostic from one of Ycode's SDK macros.
public struct MacroMessage: DiagnosticMessage, Error {
    public let message: String
    public let diagnosticID: MessageID
    public let severity: DiagnosticSeverity

    public init(_ message: String, id: String, severity: DiagnosticSeverity = .error) {
        self.message = message
        diagnosticID = MessageID(domain: "YcodeSDKMacros", id: id)
        self.severity = severity
    }
}

/// The one variable a property macro is attached to.
public struct AttachedProperty {
    public var declaration: VariableDeclSyntax
    public var name: String
    public var type: TypeSyntax?
    public var initializer: ExprSyntax?
    public var isLet: Bool
    /// The access level written on the property (`private`, `public`, …),
    /// without a setter-only level such as `private(set)`.
    public var accessLevel: String?
    public var isStatic: Bool

    /// The property, or a diagnostic when the declaration is not one
    /// variable with a plain name.
    public init(_ declaration: some DeclSyntaxProtocol, macro: String) throws {
        guard let variable = declaration.as(VariableDeclSyntax.self) else {
            throw MacroMessage("'@\(macro)' can only be applied to a property", id: "not-a-property")
        }
        guard variable.bindings.count == 1, let binding = variable.bindings.first,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else {
            throw MacroMessage("'@\(macro)' can only be applied to a single property", id: "several-bindings")
        }
        self.declaration = variable
        name = pattern.identifier.trimmedDescription
        type = binding.typeAnnotation?.type.trimmed
        initializer = binding.initializer?.value.trimmed
        isLet = variable.bindingSpecifier.tokenKind == .keyword(.let)
        let levels: Set<String> = ["private", "fileprivate", "internal", "package", "public", "open"]
        accessLevel = variable.modifiers.first { levels.contains($0.name.text) && $0.detail == nil }?.name.text
        isStatic = variable.modifiers.contains { $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class) }
    }

    /// `name` without backticks, for building derived names (`_name`, `$name`).
    public var plainName: String {
        name.hasPrefix("`") && name.hasSuffix("`") && name.count > 2 ? String(name.dropFirst().dropLast()) : name
    }

    /// The access level followed by a space, or nothing.
    public var accessPrefix: String { accessLevel.map { "\($0) " } ?? "" }
}

public enum TypeGuess {
    /// The type of an initial value when its syntax alone says it: literals,
    /// `value as T`, calls of a type's initializer (`Model()`, `Foo.init(…)`,
    /// `[Item]()`, `Set<Int>()`), and array or dictionary literals whose
    /// elements agree. Nil when the type needs the type checker.
    public static func type(of expression: ExprSyntax) -> TypeSyntax? {
        if expression.is(IntegerLiteralExprSyntax.self) { return "Int" }
        if expression.is(FloatLiteralExprSyntax.self) { return "Double" }
        if expression.is(StringLiteralExprSyntax.self) { return "String" }
        if expression.is(BooleanLiteralExprSyntax.self) { return "Bool" }
        if let prefix = expression.as(PrefixOperatorExprSyntax.self), ["-", "+"].contains(prefix.operator.text),
           prefix.expression.is(IntegerLiteralExprSyntax.self) || prefix.expression.is(FloatLiteralExprSyntax.self) {
            return type(of: prefix.expression)
        }
        if let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first, only.label == nil {
            return type(of: only.expression)
        }
        if let sequence = expression.as(SequenceExprSyntax.self) {
            // `value as T` before operator folding: [value, as, T].
            let items = Array(sequence.elements)
            if items.count == 3, let cast = items[1].as(UnresolvedAsExprSyntax.self), cast.questionOrExclamationMark == nil,
               let type = items[2].as(TypeExprSyntax.self) {
                return type.type.trimmed
            }
            return nil
        }
        if let cast = expression.as(AsExprSyntax.self), cast.questionOrExclamationMark == nil {
            return cast.type.trimmed
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return constructedType(call.calledExpression)
        }
        if let array = expression.as(ArrayExprSyntax.self), !array.elements.isEmpty {
            let types = array.elements.map { type(of: $0.expression)?.trimmedDescription }
            guard case .some(.some(let first)) = types.first, types.allSatisfy({ $0 == first }) else { return nil }
            return "[\(raw: first)]"
        }
        if let dictionary = expression.as(DictionaryExprSyntax.self),
           case .elements(let elements) = dictionary.content, !elements.isEmpty {
            let keys = elements.map { type(of: $0.key)?.trimmedDescription }
            let values = elements.map { type(of: $0.value)?.trimmedDescription }
            guard case .some(.some(let key)) = keys.first, case .some(.some(let value)) = values.first,
                  keys.allSatisfy({ $0 == key }), values.allSatisfy({ $0 == value }) else { return nil }
            return "[\(raw: key): \(raw: value)]"
        }
        return nil
    }

    /// The type a call constructs, when the called expression names a type.
    static func constructedType(_ callee: ExprSyntax) -> TypeSyntax? {
        if let member = callee.as(MemberAccessExprSyntax.self), member.declName.baseName.tokenKind == .keyword(.`init`),
           let base = member.base {
            return typeName(base)
        }
        if let array = callee.as(ArrayExprSyntax.self), array.elements.count == 1, let element = array.elements.first,
           let type = typeName(element.expression) {
            return "[\(type)]"
        }
        if let dictionary = callee.as(DictionaryExprSyntax.self), case .elements(let elements) = dictionary.content,
           elements.count == 1, let element = elements.first,
           let key = typeName(element.key), let value = typeName(element.value) {
            return "[\(key): \(value)]"
        }
        return typeName(callee)
    }

    /// An expression that spells a type: a capitalized name, optionally
    /// qualified (`SwiftUI.Color`) or specialized (`Set<Int>`).
    static func typeName(_ expression: ExprSyntax) -> TypeSyntax? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return isTypeLike(reference.baseName.text) ? TypeSyntax(stringLiteral: reference.trimmedDescription) : nil
        }
        if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base,
           isTypeLike(member.declName.baseName.text),
           base.is(DeclReferenceExprSyntax.self) || base.is(MemberAccessExprSyntax.self) {
            return TypeSyntax(stringLiteral: member.trimmedDescription)
        }
        if let generic = expression.as(GenericSpecializationExprSyntax.self), typeName(generic.expression) != nil {
            return TypeSyntax(stringLiteral: generic.trimmedDescription)
        }
        if let array = expression.as(ArrayExprSyntax.self), array.elements.count == 1, let element = array.elements.first,
           let type = typeName(element.expression) {
            return "[\(type)]"
        }
        return nil
    }

    static func isTypeLike(_ name: String) -> Bool {
        name.first { $0 != "`" }.map { $0.isUppercase } ?? false
    }

    /// Whether a written type is an optional (`T?`, `T!`, `Optional<T>`).
    public static func isOptional(_ type: TypeSyntax) -> Bool {
        if type.is(OptionalTypeSyntax.self) || type.is(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return true }
        if let identifier = type.as(IdentifierTypeSyntax.self) { return identifier.name.text == "Optional" && identifier.genericArgumentClause != nil }
        if let member = type.as(MemberTypeSyntax.self) {
            return member.name.text == "Optional" && member.genericArgumentClause != nil && member.baseType.trimmedDescription == "Swift"
        }
        return false
    }

    /// The wrapped type of an optional type (`T` of `T?`), else nil.
    public static func wrapped(_ type: TypeSyntax) -> TypeSyntax? {
        if let optional = type.as(OptionalTypeSyntax.self) { return optional.wrappedType.trimmed }
        if let optional = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return optional.wrappedType.trimmed }
        let clause = type.as(IdentifierTypeSyntax.self)?.genericArgumentClause ?? type.as(MemberTypeSyntax.self)?.genericArgumentClause
        guard isOptional(type), let argument = clause?.arguments.first else { return nil }
        return TypeSyntax(stringLiteral: argument.argument.trimmedDescription)
    }
}

extension MacroExpansionContext {
    /// Whether the declaration being expanded sits directly in a class or
    /// actor (where `nonmutating` is not allowed).
    public var isInReferenceType: Bool {
        guard let first = lexicalContext.first else { return false }
        return first.is(ClassDeclSyntax.self) || first.is(ActorDeclSyntax.self)
    }

    /// The name of the type an enclosing extension extends (its last
    /// component: `EnvironmentValues` for `extension SwiftUI.EnvironmentValues`).
    public var extendedTypeName: String? {
        for node in lexicalContext {
            if let ext = node.as(ExtensionDeclSyntax.self) {
                let type = ext.extendedType
                if let member = type.as(MemberTypeSyntax.self) { return member.name.text }
                return type.as(IdentifierTypeSyntax.self)?.name.text ?? type.trimmedDescription
            }
            if let decl = node.asProtocol(NamedDeclSyntax.self) { return decl.name.text }
        }
        return nil
    }
}
