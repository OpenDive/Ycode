import SwiftUI

/// A SwiftUI app whose state uses the SDK's `@State` macro: on Linux it
/// builds only with Ycode's plug-in for the SDK macros (`ycrun test` passes
/// it; docs/beta7/b7-simfix.md §6).
@main
struct SwiftUICounterApp: App {
    init() {
        // Standard output as the run sees it (the agent tools' log check).
        print("SwiftUICounter started, YCODE_SAMPLE_TAG=\(ProcessInfo.processInfo.environment["YCODE_SAMPLE_TAG"] ?? "-")")
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
