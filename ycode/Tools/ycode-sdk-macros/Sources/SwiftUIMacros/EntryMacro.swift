// `@Entry` (SwiftUICore): "creates an environment values, transaction,
// container values, or focused values entry". The SDK declares
//
//     @attached(accessor) @attached(peer, names: prefixed(__Key_)) macro Entry()
//
// Ycode's expansion of
//
//     extension EnvironmentValues { @Entry var accent: Color = .blue }
//
// is a private key type and accessors through the public key subscript:
//
//     var accent: Color = .blue {
//         get { self[__Key_accent.self] }
//         set { self[__Key_accent.self] = newValue }
//     }
//     private struct __Key_accent: SwiftUICore.EnvironmentKey {
//         #_EntryDefaultValue(.blue as Color, macroName: "Entry")
//     }
//
// `#_EntryDefaultValue` is the SDK's own public macro pair (one for Sendable
// values, one for the rest), so the type checker picks the right one and
// `defaultValue` is created once, as a `static let`. Focused values have no
// default: their key only names the value type, and the entry is optional.
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import YcodeMacroSupport

public struct EntryMacro: AccessorMacro, PeerMacro {
    enum Container {
        case environment, transaction, container, focused

        init?(_ name: String?) {
            switch name {
            case "EnvironmentValues": self = .environment
            case "Transaction": self = .transaction
            case "ContainerValues": self = .container
            case "FocusedValues": self = .focused
            default: return nil
            }
        }

        var keyProtocol: String {
            switch self {
            case .environment: "SwiftUICore.EnvironmentKey"
            case .transaction: "SwiftUICore.TransactionKey"
            case .container: "SwiftUICore.ContainerValueKey"
            case .focused: "SwiftUI.FocusedValueKey"
            }
        }
    }

    static func plan(_ declaration: some DeclSyntaxProtocol, in context: some MacroExpansionContext) throws -> (AttachedProperty, Container) {
        let property = try AttachedProperty(declaration, macro: "Entry")
        guard let container = Container(context.extendedTypeName) else {
            throw MacroMessage("'@Entry' can only be used in an extension of EnvironmentValues, Transaction, ContainerValues or FocusedValues",
                               id: "entry-container")
        }
        if property.isLet { throw MacroMessage("'@Entry' requires a 'var' property", id: "entry-let") }
        return (property, container)
    }

    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        guard let (property, _) = try? plan(declaration, in: context) else { return [] }
        let key = "__Key_" + property.plainName
        return ["get { self[\(raw: key).self] }", "set { self[\(raw: key).self] = newValue }"]
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let property: AttachedProperty, container: Container
        do {
            (property, container) = try plan(declaration, in: context)
        } catch let message as MacroMessage {
            context.diagnose(Diagnostic(node: node, message: message))
            return []
        }
        let key = "__Key_" + property.plainName
        if container == .focused {
            guard let type = property.type, let wrapped = TypeGuess.wrapped(type) else {
                context.diagnose(Diagnostic(node: declaration, message: MacroMessage(
                    "A focused value entry must have an optional type ('@Entry var \(property.name): Type?')", id: "entry-focused-type")))
                return []
            }
            return ["private struct \(raw: key): \(raw: container.keyProtocol) { typealias Value = \(wrapped) }"]
        }
        let value: ExprSyntax
        switch (property.initializer, property.type) {
        case (let initializer?, let type?): value = "\(initializer) as \(type)"
        case (let initializer?, nil): value = initializer
        case (nil, let type?) where TypeGuess.isOptional(type): value = "nil as \(type)"
        default:
            context.diagnose(Diagnostic(node: declaration, message: MacroMessage(
                "'@Entry' needs a default value ('@Entry var \(property.name): Type = …')", id: "entry-default")))
            return []
        }
        return [
            """
            private struct \(raw: key): \(raw: container.keyProtocol) {
                #_EntryDefaultValue(\(value), macroName: "Entry")
            }
            """,
        ]
    }
}

/// `#_EntryDefaultValue(value, macroName:)` where the value is Sendable: a
/// plain `static let defaultValue`.
public struct SendableEntryDefaultMacro: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let value = node.arguments.first?.expression.trimmed else { return [] }
        return ["static let defaultValue = \(value)"]
    }
}

/// `#_EntryDefaultValue(value, macroName:)` for a value that isn't Sendable:
/// the default is still created once, and the entry's users keep it to the
/// main actor as SwiftUI does.
public struct UnsafeEntryDefaultMacro: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let value = node.arguments.first?.expression.trimmed else { return [] }
        return ["nonisolated(unsafe) static let defaultValue = \(value)"]
    }
}

/// `__EntryDefaultValue`, an accessor helper of the SDK's own expansion.
/// Ycode's `@Entry` doesn't use it; on its own it adds nothing.
public struct EntryDefaultValueMacro: AccessorMacro {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        []
    }
}

/// `#_SwiftUIEntryTypeCheck(T.self, macroName:, propertyName:)`: the type
/// checker has already checked the argument against the declaration's
/// overloads, so the expansion has nothing left to check.
public struct EntryTypeCheckMacro: ExpressionMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> ExprSyntax {
        "()"
    }
}

/// The class-type overloads of `#_SwiftUIEntryTypeCheck`.
public struct EntryTypeCheckClassMacro: ExpressionMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> ExprSyntax {
        "()"
    }
}
