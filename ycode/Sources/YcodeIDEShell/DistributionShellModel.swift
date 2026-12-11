import Foundation
import Observation
import YcodeCodeSigner
import YcodeIDECore
import YcodeXcodebuild

/// The Linux IDE's Distribute App / Validate App sheet: the core's
/// `DistributionFlow` and `DistributionRunner`, for the views to draw (the
/// macOS IDE's `DistributeAppSheetController` draws the same flow).
/// `specs/ide/distribution.md` §4.
@MainActor
@Observable
public final class DistributionShellModel {
    public private(set) var flow: DistributionFlow
    @ObservationIgnored public var runner: DistributionRunner
    public private(set) var review: Result<[DistributionReviewItem], ExportError>?
    /// Where exports go (the file chooser's folder; tests and walks set it).
    public var exportParent: URL
    /// Called when the sheet closes, with the outcome (nil: cancelled).
    @ObservationIgnored public var onFinish: (DistributionOutcome?) -> Void = { _ in }
    /// Whether the run is going (the sheet shows the progress page).
    public private(set) var running = false

    public init(flow: DistributionFlow, runner: DistributionRunner, exportParent: URL) {
        self.flow = flow
        self.runner = runner
        self.exportParent = exportParent
    }

    /// The certificates the manual re-sign page offers (the method's kind).
    public var certificates: [(hash: String, name: String)] {
        let kind = flow.method == "debugging" ? "Apple Development" : "Apple Distribution"
        return runner.signing.environment().identities.filter { $0.identity.kind == kind }.map { ($0.identity.hash, $0.identity.name) }
    }

    public func choose(_ preset: DistributionFlow.Preset) { flow.choose(preset) }
    public func update(_ change: (inout DistributionFlow) -> Void) { change(&flow) }
    public func back() { flow.back() }

    /// The blocker shown next to the buttons (the review's error too).
    public var blocker: String? {
        if flow.page == .review, case .failure(let e)? = review { return e.message }
        return flow.blocker
    }

    /// Next (Distribute, Upload, Export, Validate, Done). The run starts in
    /// the background; `wait` runs it to the end before returning (walks,
    /// tests).
    public func advance(wait: Bool = false) {
        if flow.page == .result { finish(); return }
        guard blocker == nil else { return }
        let before = flow.page
        flow.next()
        if flow.page == .review { review = runner.review(flow) }
        if before == .review && flow.page == .progress { start(wait: wait) }
    }

    public func cancel() {
        guard !running else { return }
        onFinish(flow.page == .result ? flow.outcome : nil)
    }

    func finish() { onFinish(flow.outcome) }

    func start(wait: Bool) {
        running = true
        let flow = self.flow, runner = self.runner, parent = exportParent
        let report: @Sendable (String, Double) -> Void = { [weak self] line, fraction in
            Task { @MainActor in self?.note(line, fraction) }
        }
        if wait {
            let outcome = (try? AppStoreConnectDistribution.blocking { await runner.run(flow, parent: parent, progress: report) }) ?? .failed(["The run stopped."])
            done(outcome)
            return
        }
        Task { [weak self] in
            let outcome = await Task.detached { await runner.run(flow, parent: parent, progress: report) }.value
            self?.done(outcome)
        }
    }

    func note(_ line: String, _ fraction: Double) {
        guard flow.page == .progress else { return }
        flow.progressLines.append(line)
        flow.progressFraction = max(flow.progressFraction, fraction)
    }

    func done(_ outcome: DistributionOutcome) {
        running = false
        flow.finish(outcome)
    }
}
