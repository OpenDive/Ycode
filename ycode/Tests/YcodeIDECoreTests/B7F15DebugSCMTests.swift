import Foundation
import Testing
@testable import YcodeDebug
@testable import YcodeIDECore

/// B7-F15 (`docs/beta7/b7-f15-debugscm.md`): the shared rules of the second
/// debugger and source control pass, which both IDEs draw.
@MainActor
@Suite struct B7F15DebugSCMTests {
    // MARK: Item 3: data tip values

    /// What lldb-dap reports at the sample's `Counter.tally()` stop: a struct
    /// whose value only names its type and address, an Int and a String.
    static let origin = Variable(name: "origin", value: "Parity.Point @ 0x16fdfe160", type: "Parity.Point", variablesReference: 5)
    static let point = [Variable(name: "x", value: "3", type: "Int"), Variable(name: "y", value: "4", type: "Int")]

    /// Which debugger values say something, and the summaries made from
    /// members.
    @Test func summaryRules() {
        typealias S = DataTipSummary
        #expect(!S.isInformative("Parity.Point @ 0x16fdfe160", type: "Parity.Point"))
        #expect(!S.isInformative("Demo.Stats", type: "Demo.Stats") && !S.isInformative("Stats", type: "Demo.Stats"))
        #expect(!S.isInformative("", type: "Int") && !S.isInformative("0x0000600000c04000", type: "Demo.Box"))
        #expect(S.isInformative("3 values", type: "[Int]") && S.isInformative("\"tally\"", type: "String") && S.isInformative("true", type: "Bool"))
        #expect(S.summary(children: Self.point) == "(x = 3, y = 4)")
        #expect(S.summary(children: []) == nil)
        let four = (1...4).map { Variable(name: "f\($0)", value: "\($0)", type: "Int") }
        #expect(S.summary(children: four) == "(f1 = 1, f2 = 2, f3 = 3, …)")
        let nested = [Variable(name: "origin", value: "Parity.Point", type: "Parity.Point", variablesReference: 9), Variable(name: "n", value: "1")]
        #expect(S.summary(children: nested) == "(origin = {…}, n = 1)")
        #expect(S.summary(children: [Variable(name: "[0]", value: "1"), Variable(name: "[1]", value: "2")]) == "2 elements")
        let long = [Variable(name: "s", value: "\"" + String(repeating: "a", count: 40) + "\"", type: "String")]
        #expect(S.summary(children: long) == "(s = \"" + String(repeating: "a", count: 22) + "…)")
    }

    /// Rows read "name: Type = value" for simple values and "name: Type =
    /// summary" for aggregates; the debugger's summary wins when it says
    /// something.
    @Test func rowTexts() {
        func row(_ v: Variable, members: [Variable]? = nil) -> DataTipRow {
            DataTipRow(id: v.name, level: 0, name: v.name, type: v.type, value: v.value, reference: v.variablesReference, isExpanded: false,
                       members: members)
        }
        #expect(row(Variable(name: "total", value: "17", type: "Int")).text == "total: Int = 17")
        #expect(row(Variable(name: "label", value: "\"tally\"", type: "String")).text == "label: String = \"tally\"")
        #expect(row(Variable(name: "done", value: "false", type: "Bool")).text == "done: Bool = false")
        #expect(row(Self.origin, members: Self.point).text == "origin: Parity.Point = (x = 3, y = 4)")
        #expect(row(Self.origin).text == "origin: Parity.Point", "no summary before the members are read")
        #expect(row(Variable(name: "a", value: "3 values", type: "[Int]", variablesReference: 8), members: Self.point).text == "a: [Int] = 3 values")
        #expect(row(Self.origin, members: Self.point).valueText == "(x = 3, y = 4)")
    }

    /// The tip reads an aggregate's members before it shows, so its first
    /// frame has the summary; expanding reads them no more, and reads the
    /// summaries of the aggregates among them.
    @Test func theTipReadsMembersForTheSummary() async {
        var fetched: [Int] = []
        let inner = Variable(name: "corner", value: "Parity.Point", type: "Parity.Point", variablesReference: 6)
        let c = DataTipController(isPaused: { true }, lookup: { _ in DataTipValue(variable: Self.origin, source: .variables) },
                                  fetchChildren: { r in
                                      fetched.append(r)
                                      return r == 5 ? Self.point + [inner] : Self.point
                                  })
        var t = 100.0
        c.now = { t }
        let e = DataTipExpression(text: "origin", path: ["origin"], word: NSRange(location: 0, length: 6), range: NSRange(location: 0, length: 6))
        c.pointer(over: e, file: "/Counter.swift")
        t += 0.9
        c.frame()
        await c.settle()
        #expect(c.phase == .shown && fetched == [5])
        #expect(c.rows.map(\.text) == ["origin: Parity.Point = (x = 3, y = 4, corner = {…})"])
        await c.setExpanded("origin", true)
        #expect(fetched == [5, 6], "the members were not read again; the inner aggregate's were")
        #expect(c.rows.map(\.text) == ["origin: Parity.Point = (x = 3, y = 4, corner = {…})", "x: Int = 3", "y: Int = 4",
                                       "corner: Parity.Point = (x = 3, y = 4)"])
    }

    /// A scalar needs no members.
    @Test func scalarsAskForNothingMore() async {
        var fetched = 0
        let c = DataTipController(isPaused: { true }, lookup: { _ in DataTipValue(variable: Variable(name: "total", value: "17", type: "Int"), source: .variables) },
                                  fetchChildren: { _ in fetched += 1; return [] })
        var t = 0.0
        c.now = { t }
        c.pointer(over: DataTipExpression(text: "total", path: ["total"], word: NSRange(location: 0, length: 5), range: NSRange(location: 0, length: 5)),
                  file: "/a.swift")
        t += 0.9
        c.frame()
        await c.settle()
        #expect(c.rows.map(\.text) == ["total: Int = 17"] && fetched == 0)
    }
}
