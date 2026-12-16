import Foundation
import Testing
@testable import ycode_simd

/// tvOS on Ycode's simulator (docs/beta7/b7-tvos.md §2.1, §3): the two Apple
/// TV records, runtime detection by `ProductName`, the tvOS simulator's
/// Mach-O platform, and a live check of a
/// booted TV's remote (gated: `YCODE_TVOS_LIVE`).
struct TVDeviceTypeTests {
    @Test func appleTVRecords() throws {
        let hd = try #require(DeviceType.named("apple-tv-4k-3rd-gen-1080p"))
        let uhd = try #require(DeviceType.named("apple-tv-4k-3rd-gen"))
        #expect(hd == .appleTV4K1080p && uhd == .appleTV4K)
        for t in [hd, uhd] {
            #expect(t.platform == .tvOS && t.family == .tv)
            #expect(t.modelIdentifier == "AppleTV14,1" && t.productClass == "J255")
            #expect(t.screen.pointWidth == 1920 && t.screen.pointHeight == 1080)
            #expect(t.features.contains("dev.ycode.hid.tv-remote"))
        }
        #expect(hd.screen.width == 1920 && hd.screen.height == 1080 && hd.screen.scale == 1)
        #expect(uhd.screen.width == 3840 && uhd.screen.height == 2160 && uhd.screen.scale == 2)
        #expect(DeviceType.default(for: .tvOS) == .appleTV4K1080p)
        #expect(DeviceType.default(for: .iOS) == .iPhoneDuo)
        // The other platforms' records are unchanged by the TVs.
        #expect(!DeviceType.all.contains { $0.family == .tv && $0.platform != .tvOS })
    }

    @Test func tvCapabilities() throws {
        let caps = try #require(DeviceCapabilities.plist(for: .appleTV4K1080p)["capabilities"] as? [String: Any])
        #expect(caps["idiom"] as? String == "tv")
        #expect(caps["modelIdentifier"] as? String == "AppleTV14,1")
        #expect(caps["device-name"] as? String == "Apple TV Simulator")
    }

    @Test func tvOSRuntimeDetection() {
        #expect(RuntimePlatform(productName: "Apple TVOS") == .tvOS)
        #expect(RuntimePlatform(productName: "tvOS") == .tvOS)
        #expect(RuntimePlatform(productName: "iPhone OS") == .iOS)
        #expect(RuntimePlatform.tvOS.machOPlatform == 8)
    }

    /// Live: a booted Apple TV answers its remote. `YCODE_TVOS_LIVE` is the
    /// device folder, `YCODE_TVOS_SIMD` the ycode-simd that runs it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["YCODE_TVOS_LIVE"] != nil))
    func liveRemote() throws {
        let env = ProcessInfo.processInfo.environment
        let device = try #require(env["YCODE_TVOS_LIVE"]), simd = try #require(env["YCODE_TVOS_SIMD"])
        func control(_ words: [String]) throws -> String {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: simd)
            p.arguments = ["--device", device, "--control"] + words
            p.standardOutput = out
            p.standardError = out
            try p.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        let list = try control(["remote", "list"])
        for name in ["select", "up", "down", "left", "right", "menu", "tv", "playPause", "volumeUp", "volumeDown"] {
            #expect(list.contains(name + "="), "remote list: \(list)")
        }
        let tv = try control(["remote", "tv"]), swipe = try control(["remote", "swipe", "right", "1"])
        #expect(tv.contains("ok remote tv"), "remote tv: \(tv)")
        #expect(swipe.contains("ok remote swipe right"), "remote swipe: \(swipe)")
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-tvos-live-\(getpid()).png").path
        defer { try? FileManager.default.removeItem(atPath: shot) }
        let answer = try control(["screenshot", "active", shot])
        #expect(answer.contains("1920x1080") || answer.contains("3840x2160"), "screenshot: \(answer)")
        #expect(FileManager.default.fileExists(atPath: shot))
    }
}
