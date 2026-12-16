import Foundation

/// What the Debug navigator shows about the debugged process.
public struct DebugProcessInfo: Equatable {
    public var product: String
    public var pid: Int?
    public var gauges: ProcessGauges
    /// The last samples (the gauge rows' sparklines, P-128).
    public var history: GaugeHistory
    public init(product: String, pid: Int?, gauges: ProcessGauges = ProcessGauges(), history: GaugeHistory = GaugeHistory()) {
        self.product = product
        self.pid = pid
        self.gauges = gauges
        self.history = history
    }
}
