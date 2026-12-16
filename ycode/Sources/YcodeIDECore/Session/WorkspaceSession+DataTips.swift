import Foundation
import YcodeDebug

/// Data tips' values (P-124, `DataTipModel.swift`) through the paused
/// session: first the selected frame's variables, by name and then by path
/// through their children (`stats.total`; a property of `self` named
/// alone); else the adapter's `evaluate` with context `hover` in the
/// selected frame, when it says it evaluates for hovers
/// (`supportsEvaluateForHovers`). Nothing while running.
extension WorkspaceSession {
    /// Whether the adapter evaluates expressions for data tips.
    public var supportsEvaluateForHovers: Bool { debugClient?.capabilities["supportsEvaluateForHovers"]?.bool == true }

    /// The value for a data tip, named after the expression; nil when there
    /// is none (not paused, unknown name, the adapter's error).
    public func dataTipValue(for e: DataTipExpression) async -> DataTipValue? {
        guard stoppedThread != nil, !e.path.isEmpty else { return nil }
        if var v = await variableByPath(e.path) {
            v.name = e.text
            return DataTipValue(variable: v, source: .variables)
        }
        guard let client = debugClient, supportsEvaluateForHovers,
              let r = try? await client.evaluateFull(e.text, frameID: selectedFrameID, context: "hover") else { return nil }
        return DataTipValue(variable: Variable(name: e.text, value: r.result, type: r.type, variablesReference: r.variablesReference,
                                               memoryReference: r.memoryReference), source: .evaluate)
    }

    /// A shown variable by its path: the first component among the frame's
    /// variables (or `self`'s members), the rest among the children.
    func variableByPath(_ path: [String]) async -> Variable? {
        guard let first = path.first else { return nil }
        var current: Variable
        if let v = variables.first(where: { $0.name == first }) {
            current = v
        } else if first != "self", let me = variables.first(where: { $0.name == "self" }), me.variablesReference != 0,
                  let v = await children(of: me.variablesReference).first(where: { $0.name == first }) {
            current = v
        } else {
            return nil
        }
        for name in path.dropFirst() {
            guard current.variablesReference != 0,
                  let v = await children(of: current.variablesReference).first(where: { $0.name == name }) else { return nil }
            current = v
        }
        return current
    }
}
