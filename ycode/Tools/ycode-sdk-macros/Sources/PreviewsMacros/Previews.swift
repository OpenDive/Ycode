// `#Preview` and `@Previewable` (SwiftUI, UIKit, WidgetKit): the SDK declares
// them as macros of a module named PreviewsMacros, whose plug-in comes with
// Xcode for macOS only. A preview is never part of an app's run, and Ycode's
// previews find `#Preview` blocks in the source themselves
// (YcodePreviews/PreviewDiscovery.swift), so in a build every preview
// expands to nothing, as Ycode's first stand-in did (docs/beta7/b7-e2e.md).
import SwiftSyntax
import SwiftSyntaxMacros

/// `#Preview { … }` of a SwiftUI view.
public struct SwiftUIView: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        []
    }
}

/// `#Preview` of a group of SwiftUI previews.
public struct SwiftUIViewGroup_1: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        []
    }
}

/// `#Preview { … }` of a UIKit view or view controller.
public struct KitViewMacro: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        []
    }
}

/// `#Preview` of a group of UIKit previews.
public struct PreviewCommonGroup: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        []
    }
}

/// `#Preview` of a widget (WidgetKit).
public struct Common: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        []
    }
}

/// `@Previewable`: marks a dynamic property declared in a `#Preview` body.
public struct Previewable: PeerMacro {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        []
    }
}
