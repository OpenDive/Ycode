import Foundation
import YcodeProfiler

/// Gauge's window as both IDEs draw it (`specs/ide/profiler.md` §6; the
/// macOS `GaugeWindowController`, the Linux `GaugeWindowView`, L-158): its
/// sizes, the timeline's tracks, the call tree's columns and the texts.
/// Gauge is Ycode's own (Xcode has no such window), so the values are
/// Ycode's, kept in one table so both windows stay one to one.
public enum GaugeLayout {
    /// The window's size when it opens, and its minimum.
    public static let windowWidth = 1240.0
    public static let windowHeight = 820.0
    public static let minWidth = 820.0
    public static let minHeight = 560.0
    /// The toolbar band (Linux; the macOS window's unified toolbar).
    public static let toolbarHeight = 52.0
    /// The timeline's track headers and rows.
    public static let headerWidth = 132.0
    public static let rulerHeight = 22.0
    public static let cpuHeight = 64.0
    public static let rowHeight = 18.0
    public static let gpuExtra = 4.0
    public static let maxSignpostRows = 6
    /// The timeline pane's height at most (the split's first position).
    public static let timelineMaxHeight = 260.0
    /// The plot's right inset.
    public static let plotTrailing = 8.0
    /// The inspector's width.
    public static let inspectorWidth = 300.0
    /// The bar over the call tree, flame graph and source.
    public static let barHeight = 32.0
    public static let searchWidth = 200.0
    public static let threadMenuMaxWidth = 260.0
    /// The call tree's rows and columns (id, title, width).
    public static let outlineRowHeight = 20.0
    public static let columns: [(id: String, title: String, width: Double)] = [
        ("weight", "Weight", 120), ("self", "Self Weight", 90), ("symbol", "Symbol Name", 600),
    ]
    /// Per level of the call tree.
    public static let indentPerLevel = 14.0
    /// The heaviest path opened when a tree arrives, at most this deep.
    public static let openDepth = 12
    /// The flame graph's box height.
    public static let flameRow = 18.0
    /// The ruler: a tick about every `rulerSpacing` points at a round
    /// number of milliseconds.
    public static let rulerSpacing = 80.0
    public static let rulerSteps: [Double] = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000, 60000]
    /// The recording clock's refresh.
    public static let clockInterval = 0.2

    /// One timeline track: its title, top and height.
    public struct Track: Equatable, Sendable {
        public var title: String
        public var y: Double
        public var height: Double
    }

    /// The ruler, then CPU, a row per signpost name (or "Signposts"),
    /// Hangs, Frames and GPU.
    public static func tracks(signpostNames: [String]) -> [Track] {
        var y = rulerHeight
        var out = [Track(title: "CPU", y: y, height: cpuHeight)]
        y += cpuHeight
        for title in signpostNames.isEmpty ? ["Signposts"] : signpostNames.map({ "⟐ " + $0 }) {
            out.append(Track(title: title, y: y, height: rowHeight))
            y += rowHeight
        }
        for title in ["Hangs", "Frames"] {
            out.append(Track(title: title, y: y, height: rowHeight))
            y += rowHeight
        }
        out.append(Track(title: "GPU", y: y, height: rowHeight + gpuExtra))
        return out
    }

    /// The timeline's height for its tracks.
    public static func timelineHeight(_ tracks: [Track]) -> Double { (tracks.last.map { $0.y + $0.height } ?? 100) + 6 }

    /// The ruler's step (ms) for a recording of `durationMs` over `plotWidth` points.
    public static func rulerStep(durationMs: Double, plotWidth: Double) -> Double {
        rulerSteps.first { $0 / durationMs * plotWidth >= rulerSpacing } ?? 60000
    }

    /// A flame-graph box's fill: hue, saturation and brightness, or a grey
    /// (`white`) for kernel frames; the hue varies a little by the name's
    /// hash so neighbours differ (app frames warm, libraries cool).
    public struct FlameFill: Equatable, Sendable {
        public var hue = 0.0, saturation = 0.0, brightness = 0.0
        public var white: Double?
    }

    public static func flameFill(name: String, image: String, kind: GaugeTrace.ImageKind) -> FlameFill {
        var h: UInt32 = 2166136261
        for u in name.utf8 { h = (h ^ UInt32(u)) &* 16777619 }
        let v = Double(h % 100) / 100
        switch kind {
        case .app: return FlameFill(hue: 0.04 + 0.08 * v, saturation: 0.65, brightness: 0.95)
        case .kernel: return FlameFill(white: 0.55 + 0.2 * v)
        case .unknown where image.isEmpty: return FlameFill(hue: 0.55, saturation: 0.25, brightness: 0.85)
        default: return FlameFill(hue: 0.55 + 0.08 * v, saturation: 0.45, brightness: 0.9)
        }
    }

    /// The timeline's fills (opacity of the track colours).
    public static let cpuUserOpacity = 0.55
    public static let cpuKernelOpacity = 0.6
    public static let alternateRowOpacity = 0.6
    public static let rangeFillOpacity = 0.12
    public static let rangeEdgeOpacity = 0.7
    /// A hang this many times the threshold is severe (red, else orange).
    public static let severeHangFactor: UInt64 = 4

    public static func rulerLabel(ms: Double, step: Double) -> String {
        step >= 1000 ? String(format: "%.0f s", ms / 1000) : String(format: "%.0f ms", ms)
    }
}

/// Gauge's words and number formats on both IDEs.
public enum GaugeTexts {
    public static let windowTitle = "Gauge"
    public static let record = "Record"
    public static let stop = "Stop"
    public static let recordSymbol = "record.circle"
    public static let stopSymbol = "stop.fill"
    public static let searchPlaceholder = "Find Symbol"
    public static let allThreads = "All Threads"
    public static let optionsTitle = "Call Tree"
    public static let noTrace = "No trace"
    public static let noSamples = "No samples in the selection"
    public static let selectFunction = "Select a function in the call tree or the flame graph."
    public static let nothingSelected = "Nothing selected"
    public static let none = "None"
    public static let unavailableTitle = "Gauge cannot profile this destination yet"

    /// The options menu: (title, tag), a separator before the charges.
    public static let options: [(title: String, tag: Int)] = [
        ("Separate by Thread", 1), ("Invert Call Tree", 2), ("Hide System Libraries", 3), ("Flatten Recursion", 4),
        ("All States (include waiting)", 5),
    ]
    public static let charges: [(title: String, tag: Int)] = [
        ("Charge Function to Callers", 10), ("Charge Library to Callers", 11), ("Restore Charged Symbols", 12),
    ]

    public static func recording(_ target: String) -> String { "Recording \(target)…\nThe trace opens here when the run stops." }
    public static func failed(_ message: String) -> String { "No trace: \(message)" }
    public static func noLines(_ name: String, image: String) -> String {
        "\(name): no line information (the trace has no dSYM lines for \(image))."
    }

    /// "mm:ss.s" while recording.
    public static func elapsed(_ seconds: Double) -> String {
        String(format: "%02d:%04.1f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60))
    }
    /// The recording's length once loaded.
    public static func duration(_ ns: UInt64) -> String { String(format: "%.2f s", Double(ns) / 1e9) }
    /// "1000 Hz · 1234 samples".
    public static func rate(intervalNs: UInt64, samples: Int) -> String {
        String(format: "%.0f Hz · %d samples", 1e9 / Double(max(1, intervalNs)), samples)
    }
    /// "<App>" or "<App> on <device>".
    public static func target(_ t: GaugeTrace) -> String {
        let target = t.processes.first(where: \.isTarget)?.name ?? t.recording.command
        return t.recording.device.isEmpty ? target : "\(target) on \(t.recording.device)"
    }
    /// The call tree's Weight cell.
    public static func weight(ms: Double, percent: Double) -> String { String(format: "%.1f ms  %5.1f%%", ms, percent) }
    /// The call tree's Self Weight cell (empty without self samples).
    public static func selfWeight(ms: Double, samples: Int) -> String { samples > 0 ? String(format: "%.1f ms", ms) : "" }
    /// The bar's status: the range, then the time in samples.
    public static func status(range: Range<UInt64>?, ms: Double, samples: Int) -> String {
        (range.map { String(format: "%.1f–%.1f ms · ", Double($0.lowerBound) / 1e6, Double($0.upperBound) / 1e6) } ?? "")
            + String(format: "%.1f ms in %d samples", ms, samples)
    }
    /// The flame graph's hover text.
    public static func flameTip(_ b: FlameGraph.Box, total: Int) -> String {
        String(format: "%@%@\n%d samples, %.1f %%", b.name, b.image.isEmpty ? "" : " (\(b.image))", b.width,
               100 * Double(b.width) / Double(max(1, total)))
    }
}
