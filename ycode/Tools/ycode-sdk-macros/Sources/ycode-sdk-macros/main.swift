// ycode-sdk-macros: the compiler plug-in executable (see Package.swift).
import PreviewsMacros
import SwiftCompilerPlugin
import SwiftDataMacros
import SwiftSyntaxMacros
import SwiftUIMacros

@main
struct YcodeSDKMacros: CompilerPlugin {
    let providingMacros: [Macro.Type] = SwiftUIMacros.all + PreviewsMacros.all + SwiftDataMacros.all
}
