// swift-tools-version: 6.0
// ycode-sdk-macros: Ycode's own compiler plug-in for the macros of Apple's
// SDK whose plug-ins come with Xcode for macOS only, so that iOS apps build
// on Linux with the user's own SDK copy (docs/E2E-LINUX.md,
// docs/beta7/b7-macros.md). One executable answers the compiler's executable
// plug-in protocol for several modules:
//
//     -load-plugin-executable <path>/ycode-sdk-macros#SwiftUIMacros,PreviewsMacros,SwiftDataMacros
//
// The compiler names a macro by its module and type ("SwiftUIMacros.StateMacro",
// from the SDK's public `#externalMacro` declarations), and swift-syntax's
// plug-in finds the type by that qualified name, so each module here is a
// target of that name. The expansions are written from the macros' public
// declarations (roles and names) and Apple's public documentation of the
// features; they use only the SDK's public API.
//
// Observation, Swift (TaskLocal, DebugDescription) and Testing macros are
// open source and ship with the Swift toolchain for Linux: they are not here.
// Foundation's (#Predicate, #Expression) ship with it too but name the Linux
// module FoundationEssentials in their expansions: ycode-foundation-macros
// relays them and renames it.
import PackageDescription

let package = Package(
    name: "ycode-sdk-macros",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "ycode-sdk-macros", targets: ["ycode-sdk-macros"]),
        .executable(name: "ycode-foundation-macros", targets: ["ycode-foundation-macros"]),
    ],
    dependencies: [
        // The version the Ycode package pins (its Package.resolved), so a
        // machine that has built Ycode resolves it from its cache.
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0"),
    ],
    targets: [
        .target(name: "YcodeMacroSupport", dependencies: [
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
        ]),
        .target(name: "SwiftUIMacros", dependencies: ["YcodeMacroSupport"]),
        .target(name: "PreviewsMacros", dependencies: ["YcodeMacroSupport"]),
        .target(name: "SwiftDataMacros", dependencies: ["YcodeMacroSupport"]),
        .executableTarget(name: "ycode-sdk-macros", dependencies: [
            "SwiftUIMacros", "PreviewsMacros", "SwiftDataMacros",
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
        ]),
        // Foundation's #Predicate and #Expression: a relay to the toolchain's
        // own FoundationMacros (Foundation only, no swift-syntax).
        .target(name: "YcodePluginProxy"),
        .executableTarget(name: "ycode-foundation-macros", dependencies: ["YcodePluginProxy"]),
        .testTarget(name: "SDKMacrosTests", dependencies: [
            "SwiftUIMacros", "PreviewsMacros", "SwiftDataMacros", "YcodePluginProxy",
            .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
        ]),
    ]
)
