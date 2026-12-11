# B7-MACROS: the SDK's macros in iOS builds on Linux (1.0.0-beta.7)

Goal (wave 2, part of the first priority: real iOS apps built and run end to
end on Linux): the SDK 27.x declares many of its macros with compiler
plug-ins that come with Xcode for macOS only, so an app that uses `@State`
failed on Linux with `external macro implementation type
'SwiftUIMacros.StateMacro' could not be found for macro 'State()'`. Ycode
now has its own plug-ins for them, written on the open-source swift-syntax
from the macros' public declarations and their documented behaviour, and
every Linux build path loads them.

User guide: [docs/E2E-LINUX.md](../E2E-LINUX.md) ("SwiftUI, SwiftData and
other SDK macros").

## Status

LIVE PROOF OK: 2026-12-11 01:57–02:03 EST on the Thor. A SwiftUI app using
`@State`, `@Binding`, `@Environment` (an `@Observable` model and an `@Entry`
value), a `NavigationStack` list with `NavigationLink` and
`navigationDestination`, `#Preview` with `@Previewable`, and SwiftData
(`@Model` with `@Transient`, `.modelContainer(for:inMemory:)`, two `@Query`s,
one with `#Predicate`, `modelContext.insert`) built with the user's SDK
through `scripts/ycode-ios-build-linux` (0 errors, 0 warnings), signed ad hoc
(`ycode codesign sign`), installed and launched on an iOS 27.2 device in a
device slot, and tapped through with the UI agent (`agent act`, what
`ycrun ui` sends). Every expected screen was reached; the first pass
passed 17 of 21 steps, and the 4 misses were taps on small controls that the
letterbox offset sent beside them (see "Found on the way"); repeated as point
taps shifted by the margin they passed (6 of 8 steps; the switch tap, first sent past the window's width, passed 2 of 2 at a point inside it).

## Inventory

Every `#externalMacro(module:type:)` in the public `.swiftinterface` files
of the user's SDK copy (iPhoneSimulator 27.1) and its toolchain's
`usr/lib/swift`, read as API documentation on the Thor (the files stay
there). Roles and names are the ones the declarations give.

| Plug-in module | Macros (implementation types) | Who implements it on Linux |
|---|---|---|
| SwiftUIMacros (SwiftUICore) | `@State` (StateMacro: accessor init/get/set, peers `_x`, `__x`, `$x`), `@Entry` (EntryMacro: accessor, peer `__Key_x`), `#_EntryDefaultValue` (Sendable/Unsafe variants), `#_SwiftUIEntryTypeCheck`, `#__EntryDefaultValue`, `_StatePropertyWrapperStorage`, `_StateInitialStoredValue`, `_StateProjectedValue`, `#_SwiftUIState`, `_PropertyWrapperProjectedValue`, `@Animatable` family (`AnimatableIgnored`, `_AnimatableData`, `_AnimatablePairData`, `_SwiftUIAnimatable*`) | **Ycode** (`ycode-sdk-macros`): State, Entry and the Entry helpers. The State helpers and the Animatable family: not yet (see What's left) |
| PreviewsMacros (SwiftUI, UIKit, WidgetKit) | `#Preview` (SwiftUIView, SwiftUIViewGroup_1, KitViewMacro, PreviewCommonGroup, Common), `@Previewable` | **Ycode**: expand to nothing (previews are not part of a build) |
| SwiftDataMacros (SwiftData, _SwiftData_SwiftUI) | `@Model` (PersistentModelMacro: member, memberAttribute, extension), `@Attribute`, `@Relationship`, `@Transient`, `_PersistedProperty`, `_TransformablePersistedProperty`, `@ModelActor`, `#Unique`, `#Index`, `@Query` | **Ycode**: all; `#Unique` and `#Index` with a warning (see Questions) |
| FoundationMacros (Foundation) | `#Predicate`, `#Expression`, `#bundle` | The toolchain's open-source `libFoundationMacros.so`, through **Ycode's relay** `ycode-foundation-macros` (its Linux expansions name `FoundationEssentials`; the relay renames it to `Foundation`) |
| ObservationMacros | `@Observable`, `@ObservationIgnored`, `@ObservationTracked` | The toolchain (works unchanged) |
| SwiftMacros | `@TaskLocal`, `@DebugDescription`, `_SwiftifyImport…`, `Resolvable` | The toolchain |
| TestingMacros | `@Test`, `@Suite`, `#expect`, … | The toolchain (see Questions: version) |
| AppIntentsMacros | `AppEntity`, `AppEnum`, `AppIntent`, `Assistant*`, `ComputedProperty`, `DeferredProperty`, `UnionValue`, `_ModelDelegationIntent` | Not yet |
| TipKitMacros | `Parameter`, `Rule` | Not yet |
| FoundationModelsMacros | `Generable`, `Guide`, `SessionPropertyEntry` | Not yet |
| StateReportingMacros | `ReportableMetadata*` | Not yet |
| PlaygroundMacros | `#Playground` | Not yet |

Property wrappers (`@Binding`, `@Environment`, `@FocusState`, `@Bindable`,
`@AppStorage`, `@StateObject`, …) are not macros and need nothing.

## Design

`ycode/Tools/ycode-sdk-macros` (its own package so the main package does not
build it; swift-syntax 604.0.0, the same pin as `ycode/Package.resolved`):

| Target | What it is |
|---|---|
| `YcodeMacroSupport` | The attached property (name, type, initializer, access), type guessing from an initial value (literals, `x as T`, calls of a type, `[T]()`, `.init`, homogeneous array and dictionary literals), diagnostics |
| `SwiftUIMacros`, `PreviewsMacros`, `SwiftDataMacros` | One Swift module per plug-in module: the compiler asks for `<Module>.<Type>`, and swift-syntax's `CompilerPlugin` finds a macro by its type's full name, so the module names must be the SDK's |
| `ycode-sdk-macros` | The executable plug-in serving all three |
| `YcodePluginProxy`, `ycode-foundation-macros` | The relay for `FoundationMacros` (Foundation only, no swift-syntax): starts the toolchain's `swift-plugin-server`, loads `libFoundationMacros.so` into it (`loadPluginLibrary`), forwards each request and renames `FoundationEssentials` to `Foundation` in the expansions |

Expansions (all names they use are public SDK declarations):

- `@State var x: T = v` becomes an init accessor
  (`@storageRestrictions(initializes: _x)`) that stores
  `SwiftUICore.State(wrappedValue:)`, `get`/`nonmutating set` through
  `_x.wrappedValue`, a `private var _x: SwiftUICore.State<T>` and
  `var $x: SwiftUICore.Binding<T> { _x.projectedValue }`. In a class the
  setter is a plain `set`. `State(initialValue:)` and
  `State(wrappedValue:)` attribute forms work, and an optional without a
  value starts at `nil`. When the type can't be told from the initial value
  the storage is `SwiftUICore.State._makeStorage({ v })` (public, iOS 17+),
  and `$x` is left out with a warning that says to write the type.
- `@Entry var x: T = v` in an extension of `EnvironmentValues`,
  `Transaction`, `ContainerValues` or `FocusedValues` becomes
  `self[__Key_x.self]` accessors and a `private struct __Key_x` conforming
  to `EnvironmentKey`, `TransactionKey`, `ContainerValueKey` or
  `FocusedValueKey` (`typealias Value`, which must be optional), with
  `static let defaultValue` (`nonisolated(unsafe)` when not Sendable,
  through `#_EntryDefaultValue` as the declarations route it).
- `@Model` adds `_$backingData` (`createBackingData()`),
  `persistentBackingData`, `static var schemaMetadata` (one
  `Schema.PropertyMetadata(name:keypath:defaultValue:metadata:)` per stored
  property, `metadata` from `@Attribute`/`@Relationship` as
  `Schema.Attribute`/`Schema.Relationship`), `init(backingData:)`, an
  `ObservationRegistrar`, the `PersistentModel` and `Observable`
  conformances, and marks each stored property `_PersistedProperty`
  (`_TransformablePersistedProperty` for `.transformable`), whose accessors
  go through `getValue(forKey:)`/`setValue(forKey:to:)` and the registrar.
  `@Transient` and `@ObservationIgnored` properties are left alone.
- `@Query(args) var x: [E]` becomes `get { _x.wrappedValue }` and
  `private var _x: Query<E, [E]> = Query(args)` (`SectionedResults` too).
- `@ModelActor` adds `modelExecutor`, `modelContainer`,
  `init(modelContainer:)` (`DefaultSerialModelExecutor(modelContext:)`)
  and the `ModelActor` conformance.

Wiring (one set of flags everywhere):

```
-load-plugin-executable <bin>/ycode-sdk-macros#SwiftUIMacros,PreviewsMacros,SwiftDataMacros
-load-plugin-executable <bin>/ycode-foundation-macros#FoundationMacros
-Xfrontend -enable-cross-import-overlays
```

| Path | How |
|---|---|
| `scripts/ycode-ios-build-linux` (and so the Linux IDE's Build and Run, `ShellRunIOS*`) | `scripts/ycode-sdk-macros` prints the flags: `YCODE_SDK_MACROS`, else `bin/ycode-sdk-macros` of a release or the Flatpak, else it builds the package once into `${XDG_CACHE_HOME:-~/.cache}/ycode/sdk-macros` (again when its sources change); the script adds `-enable-cross-import-overlays` |
| Previews (`YcodePreviews/PreviewIOSToolchain.swift`) | `macroPlugin` (same search), `macroPluginArguments` (adds the relay when it is next to the plug-in), and the overlay flag in `arguments(…)` |
| `ycrun test` (B7-SIMTEST, another branch) | Add the three flags above to its iOS compile (`OTHER_SWIFT_FLAGS`, or run `scripts/ycode-sdk-macros`) |
| Packaging | `packaging/flatpak/build-ycode.sh` builds and installs `bin/ycode-sdk-macros`, `bin/ycode-foundation-macros` and `scripts/ycode-sdk-macros` (the Flatpak and the release tarball); `prepare-swift-deps.py` and `generate-swift-dependencies.py` include its `Package.resolved` (the same swift-syntax as ycode's, so `swift-dependencies.json` is unchanged) |

Why the overlay flag: SwiftData and SwiftUI together (`@Query`,
`\.modelContext`, `.modelContainer(for:)`) live in the cross-import
overlay `_SwiftData_SwiftUI`, which the compiler loads by default only on
macOS. Without it `@Query` is "unknown attribute".

## Decisions

- One plug-in executable for the three Ycode modules, a separate relay for
  Foundation's (it needs no swift-syntax, and it uses the toolchain's own
  implementation of `#Predicate` rather than a second one).
- `Tools/ycode-preview-macros` (the empty `#Preview` stand-in) is gone; its
  job is in `PreviewsMacros`. `YCODE_PREVIEW_MACROS` became
  `YCODE_SDK_MACROS`.
- `@State` without a written type and without a guessable initial value
  builds, with `$x` missing and a warning that says how to get it, instead of
  failing.

## Questions (non-public SDK details; nothing was guessed)

1. `#Unique<M>([\.a], [\.b, \.c])` and `#Index<M>(…)` are declaration
   macros inside an `@Model` class; the public SDK has `Schema.Unique` and
   `Schema.Index` (both `SchemaProperty`), but how `@Model`'s expansion hands
   them to the schema (which member, which name) is not in the public
   interface. Ycode expands them to nothing with a warning: what public
   member, if any, should carry them?
2. `@State`'s declared peer `__x` (and the `_StatePropertyWrapperStorage`,
   `_StateInitialStoredValue`, `_StateProjectedValue`, `#_SwiftUIState`
   helper macros): their expected expansion is not documented. Ycode's
   `@State` does not need them; nothing in the public interface refers to a
   `__x` member.
3. The SDK's `Testing.framework` and the toolchain's `TestingMacros` come
   from different swift-testing versions; whether the toolchain's expansions
   type-check against the SDK's `Testing` is for B7-SIMTEST to check.

## How to run

```sh
# Unit tests (macOS or Linux)
cd ycode/Tools/ycode-sdk-macros && swift build --build-tests && swift test --skip-build
# Flags a build would use
ycode/scripts/ycode-sdk-macros
# An iOS app
YCODE_USER_SDK=… YCODE_LD64=… YCODE_SWB=… YCODE=… \
  ycode/scripts/ycode-ios-build-linux App.xcodeproj App build/dd
```

## Measurements

All on the Thor (arm64, 14 cores; shared, so load is given).

| What | Time | Load (1 min) |
|---|---|---|
| Plug-in package, first release build (`swift build -c release -j 4`, swift-syntax included) | 436.6 s compile (12 min 50 s with the build-slot wait) | 60–116 |
| Plug-in package, incremental release build | 5–7 s | ~60 |
| Plug-in package tests, debug build + run (23 tests) | 2 min 27 s | ~52 |
| Sample app, first build with the plug-ins (`ycode-ios-build-linux`) | 8.5 s | ~58 |
| Sample app, rebuild after adding a `#Predicate` `@Query` | 4.7 s | ~68 |
| Type-check of a file with `#Predicate`, `#Expression` and `FetchDescriptor` through the relay | 11.2 s (mostly SDK module loading) | ~70 |
| Device: boot slot to `ylaunch: launched` (cold boot, install, launch) | about 10.5 min | 50–84 |
| UI agent: tap with settle | 0.9 s (2.0 s for a navigation push) | 40–60 |

Screens checked after each tap (accessibility labels): `Count: 0` → tap
Increment → `Count: 1` → tap Add 10 (the child's `@Binding`) → `Count: 11`;
Add note ×2 → `Notes: 1, with a 2: 0` → `Notes: 2, with a 2: 1` (`@Query`
and `@Query(filter: #Predicate…)` update after `insert`); tap Dune → detail
`412 pages`, `Rating: 3`; stepper + → `Rating: 4` (its own `@State`); back →
`Books, opened 1` (the `@Observable` model changed by the detail),
`Count: 11` and `Notes: 2, with a 2: 1` kept; Show details on → `Details
are visible`. The `Count` text is orange, the `@Entry` default.
Screenshots (not in the repository): `01-launch`, `02-state-binding`,
`03-swiftdata`, `04-navigation-detail`, `05-back-state-kept` in the run's
scratch folder.

Found on the way (not macro issues; for B7-SIMAGENT):

- The app ran letterboxed (a 375×667 pt window on the device's wider
  screen) although its Info.plist has `UILaunchScreen`. The agent reports
  element frames in the window's coordinates but touches go to the screen's,
  so a tap at an element's centre lands about 45.5 pt to the left: full-width
  rows still work, a stepper's + hit −, a switch's row centre missed it, and
  the back button missed. Point taps shifted by the margin worked; the
  driver refuses points beyond the window's width.
- `agent launch` on the control socket alone does not turn on application
  accessibility (SwiftUI then lists 14 empty cells); `ycrun ui launch` sends
  the two settings commands first. An app relaunched by the agent has no
  `NSUnbufferedIO`, so its `print` output stays in the buffer.

## Tests

- `Tools/ycode-sdk-macros/Tests/SDKMacrosTests` (23 tests, 7 suites):
  expansions of `@State` (typed, guessed types, optional, attribute
  forms, unknown type, class setter, `let` error), `@Entry` (each
  container, optional, focused values, errors, default values), the
  `#Preview` family, `@Model` (a whole model, struct error), `@Query`,
  `@ModelActor`, and the relay (renaming, other answers, wire framing, the
  toolchain search). Mac and Linux: all pass.
- `YcodePreviewsTests` `IOSToolchainTests.theSDKMacroPluginIsPassedWhenFound`:
  the plug-in, the relay and the overlay flag in a preview compile.
- `SimulatorUXSetupTests.iOSBuildScriptUsesTheReleasesTools` caught a
  release folder with only the build script: the script now builds without
  the plug-in there and says so.
- Live: the sample app above (its sources are in the run's scratch folder).

## What's left

- `@Animatable` and its helper macros; App Intents, TipKit, Foundation
  Models, StateReporting and `#Playground` plug-ins.
- `#Unique` and `#Index` into the schema (question 1).
- `ycrun test` to pass the flags (B7-SIMTEST).
- The sample app is in the run's scratch folder, not the repository; a
  macro corpus app for the live tests is a candidate.
