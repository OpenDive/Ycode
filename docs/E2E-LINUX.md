# Run an iOS app from the Linux IDE on one arm64 Linux machine

On an arm64 Linux machine with KVM, Ycode's Linux IDE can create an iOS app,
build it, sign it and run it on a Ycode simulator **on the same machine**:
File ▸ New ▸ Project… ▸ iOS ▸ App, then Product ▸ Run (⌘R). The app's
output goes to the debug area's console, Stop (⌘.) ends it, and a second Run
after an edit rebuilds only what changed. When Stop could save the device,
the next Run continues from that save; otherwise it boots the device again
(its data stays).

The IDE and the simulator can also be on two machines. That is the remote
case (`ycrun remote link`, see [YCRUN.md](YCRUN.md)), and it works as before.
This page is about one machine.

## What you need

| What | Why | Where it comes from |
|---|---|---|
| arm64 Linux with KVM (`/dev/kvm` you can open) | The simulator runs the iOS runtime's arm64 code | Your machine; `ycrun remote setup --local --report-only` checks it |
| Ycode for aarch64 Linux | The IDE, `ycode`, `ycode-swb`, `ycode-simd`, `ycode-sim-viewer`, `ycrun` | A Ycode release (`bin/`), or a source build (below) |
| Your own copy of the iOS Simulator SDK | Ycode does not include Apple's SDK | Your own Xcode (see "The SDK copy") |
| An iOS runtime | What the simulator boots | Your own copy of a simulator runtime; `ycode runtime` |
| An upstream `ld64.lld` | Links the app for iOS (swift.org's `lld` refuses Apple platforms) | Your distribution's LLVM (`/usr/lib/llvm-*/bin/ld64.lld`) |
| Swift 6.4 (swiftly) | The compiler | swift.org |
| SDL 3 (`libSDL3.so.0`) for your glibc | The IDE's and the simulator's windows; without it the IDE runs with no window and says so only with `OV_PLATFORM=sdl` | Your distribution's `libsdl3` package, or an SDL 3 build in a folder of its own (see "The window") |

### The window

The IDE and `ycode-sim-viewer` load SDL 3 when they start. A distribution
package needs nothing more. An SDL 3 build kept in a folder of its own (for
example one shared by everyone on the machine, under `$YCODE_DATA/sdl3`)
is named with `OV_SDL3_LIBRARY`, and the libraries it needs that sit next to
it (such as `libiconv.so.2`) are found through `LD_LIBRARY_PATH`:

```sh
export LD_LIBRARY_PATH=$YCODE_DATA/sdl3${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
export OV_SDL3_LIBRARY=$YCODE_DATA/sdl3/libSDL3.so.0
ycode-ide
```

The build must suit the machine's glibc: an SDL built against a newer glibc
does not load (`ldd libSDL3.so.0` shows a `GLIBC_…' not found` line), and the
IDE then runs with no window.

### The SDK copy

Copy these two folders from your own Xcode (`Xcode.app/Contents/Developer`)
into one folder on the Linux machine, keeping their names:

```
<sdk folder>/Platforms/iPhoneSimulator.platform
<sdk folder>/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift
<sdk folder>/Toolchains/XcodeDefault.xctoolchain/usr/lib/clang
```

They are your copy for your own use. Do not publish them.

### The linker

Ycode looks for the linker in this order: Settings ▸ Locations ▸ iOS Apps ▸
Linker, then `YCODE_LD64`, then the newest `/usr/lib/llvm-*/bin/ld64.lld`.
If none is found, the build stops with an issue that says so. Options:

- your distribution's LLD: on Debian and Ubuntu the `lld` package of your
  LLVM version (`apt install lld-18`, for example) installs
  `/usr/lib/llvm-18/bin/ld64.lld`;
- any other upstream LLD (version 17 or later): LLD picks its flavour from
  the name it is started with, so make a link named `ld64.lld` to the
  binary and give Ycode the link. A Rust toolchain's `rust-lld`
  (`~/.rustup/toolchains/<toolchain>/lib/rustlib/<target>/bin/rust-lld`) is
  an upstream LLD and works this way:

  ```sh
  ln -s ~/.rustup/toolchains/stable-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/bin/rust-lld ~/bin/ld64.lld
  ```

The `lld` in the Swift toolchain refuses Apple platforms and does not work.

## Set up the simulator on this machine

```sh
ycrun remote setup --local --data ~/ycode-data \
    --runtime-root ~/ycode-data/runtimes/<iOS runtime>/RuntimeRoot --yes
```

This checks the machine (arm64, KVM, free space), installs the launcher
`<data>/bin/ycode-sim`, and saves the machine as the host named `local` in
`~/.config/ycode/ycrun/hosts.json`. The runtime named with `--runtime-root`
is the default; the setup also lists every other runtime it finds in
`<data>/runtimes` (as folders, not links). From a source build, add
`--sim-tree <your ycode folder>` and `--guest-tools <folder>`.
`ycrun remote test local` checks the result, and `ycrun simctl list devices`
shows the devices the IDE will offer.

## Point Ycode at the SDK

Open Settings ▸ Locations. In **iOS Apps**:

- **iOS Simulator SDK**: the folder that holds your copy (the one with
  `Platforms/` in it).
- **Linker**: leave it empty to use `/usr/lib/llvm-*/bin/ld64.lld`, or enter
  the path of an upstream `ld64.lld`.

**Status** shows "Ready (iOS 27.2 Simulator SDK)" when everything is found.
You can also start the IDE with `YCODE_USER_SDK=<sdk folder>` (and
`YCODE_LD64=<ld64.lld>`). A value in Settings is used before the environment.

## Run

1. File ▸ New ▸ Project… ▸ iOS ▸ App ▸ Next, enter a product name and an
   organization identifier, Next, choose a folder, Create.
2. The run destination is this computer's newest iPhone, in the menu's group
   **Ycode Simulator (This Computer)**. The group lists one iPhone and iPad
   of each type for each iOS runtime that the setup named, newest runtime
   first, and the devices you made with `ycrun simctl create`.
3. Product ▸ Run (⌘R). In order, Ycode:
   1. builds the app with `ycode-swb` and your SDK
      (`scripts/ycode-ios-build-linux`, the app in
      `~/.cache/ycode/remote-run/<scheme>/Products/Debug-iphonesimulator`);
   2. signs it ad hoc for the simulator (the build's own Sign step runs
      `ycode codesign`; Run checks the signature and signs the app if the
      build did not);
   3. copies it to `<data>/apps/<App>.app`;
   4. starts the launcher, which boots the device, installs the app and
      launches it;
   5. opens the simulator's window.

   The build log, the issue navigator and the activity view show each step.
   The console shows the app's own output (`print`, `NSLog`), the run's
   steps and any failure; the simulator's full log is in
   `<data>/runs/<device>/logs`.
4. Product ▸ Stop (⌘.) ends the app and saves the device. The next Run boots
   it from the saved state in seconds.

Build without running: Product ▸ Build (⌘B) with the same destination.
Product ▸ Clean Build Folder removes the scheme's build folder.

## SwiftUI, SwiftData and other SDK macros

Some macros in the SDK (SwiftUI's `@State`, `@Entry` and `#Preview`,
SwiftData's `@Model`, `@Query` and `@ModelActor`) have compiler plug-ins
that come with Xcode for macOS only. On Linux the build loads Ycode's own
plug-in for them, `ycode-sdk-macros` (`Tools/ycode-sdk-macros`), from a
release's `bin/` or built once into `~/.cache/ycode/sdk-macros`. Its
expansions use only the SDK's public declarations.

| Macro | On Linux |
|---|---|
| `@State` | Works. Write the type (`@State var x: T = …`) when the initial value is not a literal or a call of a type: otherwise `$x` is not available (a warning says so) |
| `@Entry` (EnvironmentValues, Transaction, ContainerValues, FocusedValues) | Works |
| `#Preview`, `@Previewable` | Expand to nothing: the app builds and runs, previews are not part of a run |
| `@Model`, `@Attribute`, `@Relationship`, `@Transient`, `@Query`, `@ModelActor` | Work |
| `#Unique`, `#Index` | Accepted with a warning; not applied to the store yet |
| `#Predicate`, `#Expression` | Work, through the toolchain's own FoundationMacros (`ycode-foundation-macros` renames its Linux module in the expansions) |
| `@Observable`, `@TaskLocal`, `@DebugDescription` | The Swift toolchain's own plug-ins |
| `@Animatable`, App Intents, TipKit, Foundation Models, `#Playground` | Not yet: the build stops with "external macro implementation type … could not be found" |

`@Binding`, `@Environment`, `@FocusState`, `@Bindable` and the other
property wrappers need no plug-in.

The build also passes `-Xfrontend -enable-cross-import-overlays`: SwiftData
and SwiftUI together (`@Query`, `\.modelContext`) come from a cross-import
overlay, which the compiler loads by default only on macOS.

## When something is missing

The build stops with one issue in the issue navigator that says what is
missing and how to fix it:

| Issue | Fix |
|---|---|
| "Ycode does not include Apple's iOS SDK…" | Set Settings ▸ Locations ▸ iOS Simulator SDK (or `YCODE_USER_SDK`) to your copy |
| "… has no Platforms/iPhoneSimulator.platform" | Copy the platform folder into it |
| "… has no Toolchains/XcodeDefault.xctoolchain/usr/lib/swift …" | Copy the toolchain's `usr/lib/swift` and `usr/lib/clang` |
| "No ld64.lld …" | Install your distribution's `lld`, or set Settings ▸ Locations ▸ Linker |
| "Ycode's iOS build script is missing" | Reinstall Ycode (`scripts/ycode-ios-build-linux`) |

If the destination menu has no **Ycode Simulator (This Computer)** group,
run `ycrun remote setup --local` again. It lists what is still missing.
`YCODE_IDE_LOCAL_SIMULATORS=0` hides the group.

## Sign with an Apple Account

To sign with your own Apple Account's teams (Settings ▸ Accounts ▸ **+** ▸
Apple Account) instead of an App Store Connect API key, Linux needs an
anisette server that you run. See
[APPLE-ACCOUNT-LINUX.md](APPLE-ACCOUNT-LINUX.md): run the server in Docker on
`127.0.0.1`, check it with
`ycode appleid anisette-check --server http://127.0.0.1:6969`, then sign in.

## From a source build

```sh
. ~/.local/share/swiftly/env.sh
cd ycode
swift build -c release --product ycode-ide
swift build -c release --product ycode
swift build -c release --product ycode-simd
swift build -c release --product ycode-sim-viewer
swift build -c release --product ycrun
YCODE=$PWD/.build/release/ycode SimShim/build.sh     # and the other simulator parts, see SIMULATOR-LINUX.md
```

`ycode-swb` is built from `Tools/ycode-swb` (it needs the swift-build
package), or taken from a release's `bin/`. Set `YCODE_SWB` to it.

## Environment

| Variable | Meaning |
|---|---|
| `YCODE_USER_SDK` | The SDK folder, when Settings has none |
| `YCODE_LD64` | The linker, when Settings has none |
| `YCODE_SWB`, `YCODE` | `ycode-swb` and `ycode` (default: next to the IDE) |
| `YCODE_IOS_BUILD` | Another build script instead of `scripts/ycode-ios-build-linux` |
| `YCODE_SDK_MACROS` | Ycode's plug-in for the SDK macros (default: `bin/ycode-sdk-macros`, else built once from `Tools/ycode-sdk-macros`); `ycode-foundation-macros` next to it is loaded too |
| `YCODE_SWIFT_PLUGIN_SERVER`, `YCODE_FOUNDATION_MACROS_LIBRARY` | The toolchain's `swift-plugin-server` and `libFoundationMacros.so` for `ycode-foundation-macros` (default: next to the compiler that runs it) |
| `YCODE_IDE_LOCAL_SIMULATORS=0` | No local destinations |
| `YCODE_IDE_RUN_VIEWER=0` | Run without opening the simulator's window |
| `OV_SDL3_LIBRARY` | The SDL 3 library the IDE and the viewer load (default: the system's `libSDL3.so.0`) |
| `LD_LIBRARY_PATH` | The folder of that SDL build's own libraries, when they are not installed |
| `YCRUN_CONFIG_DIR` | ycrun's host list folder (default `~/.config/ycode/ycrun`) |
