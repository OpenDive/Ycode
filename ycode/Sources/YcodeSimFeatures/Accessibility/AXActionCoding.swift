// AXAction's JSON: one object with "op" and its fields (docs/beta7/b7-simagent.md
// "Contract" §3.3). This is what travels from `ycrun ui` and the MCP tools to
// the device (the control socket's `ui` command).
//
//   {"op":"snapshot"}
//   {"op":"tap","target":{"query":{"ref":"@e3"}},"count":1}
//   {"op":"tap","target":{"x":200,"y":400}}
//   {"op":"longPress","target":…,"seconds":1}
//   {"op":"type","text":"wifi","into":…,"replace":false,"submit":false}
//   {"op":"swipe","from":…,"to":…,"seconds":0.3}
//   {"op":"scroll","direction":"down","in":…,"pages":0.6}
//   {"op":"scrollTo","query":…,"direction":"down","maxSwipes":10}
//   {"op":"press","button":"home","seconds":0.1}
//   {"op":"perform","action":"activate","on":…}
//   {"op":"wait","condition":{"kind":"exists","query":…},"timeout":10}
//   {"op":"expect","condition":…}

import Foundation

extension AXAction: Codable {
    enum Key: String, CodingKey {
        case op, target, count, seconds, text, into, replace, submit, from, to, direction, `in`, pages, query, maxSwipes,
             button, action, on, condition, timeout
    }

    public var op: String {
        switch self {
        case .snapshot: "snapshot"
        case .tap: "tap"
        case .longPress: "longPress"
        case .type: "type"
        case .swipe: "swipe"
        case .scroll: "scroll"
        case .scrollTo: "scrollTo"
        case .press: "press"
        case .perform: "perform"
        case .wait: "wait"
        case .expect: "expect"
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let op = try c.decode(String.self, forKey: .op)
        switch op {
        case "snapshot": self = .snapshot
        case "tap": self = .tap(try c.decode(AXTarget.self, forKey: .target), count: try c.decodeIfPresent(Int.self, forKey: .count) ?? 1)
        case "longPress":
            self = .longPress(try c.decode(AXTarget.self, forKey: .target), seconds: try c.decodeIfPresent(Double.self, forKey: .seconds) ?? 1)
        case "type":
            self = .type(try c.decode(String.self, forKey: .text), into: try c.decodeIfPresent(AXTarget.self, forKey: .into),
                         replace: try c.decodeIfPresent(Bool.self, forKey: .replace) ?? false,
                         submit: try c.decodeIfPresent(Bool.self, forKey: .submit) ?? false)
        case "swipe":
            self = .swipe(from: try c.decode(AXTarget.self, forKey: .from), to: try c.decode(AXTarget.self, forKey: .to),
                          seconds: try c.decodeIfPresent(Double.self, forKey: .seconds) ?? 0.3)
        case "scroll":
            self = .scroll(try c.decode(AXDirection.self, forKey: .direction), in: try c.decodeIfPresent(AXTarget.self, forKey: .in),
                           pages: try c.decodeIfPresent(Double.self, forKey: .pages) ?? 0.6)
        case "scrollTo":
            self = .scrollTo(try c.decode(AXQuery.self, forKey: .query),
                             direction: try c.decodeIfPresent(AXDirection.self, forKey: .direction) ?? .down,
                             maxSwipes: try c.decodeIfPresent(Int.self, forKey: .maxSwipes) ?? 10)
        case "press":
            self = .press(try c.decode(AXButton.self, forKey: .button), seconds: try c.decodeIfPresent(Double.self, forKey: .seconds) ?? 0.1)
        case "perform": self = .perform(try c.decode(String.self, forKey: .action), on: try c.decode(AXQuery.self, forKey: .on))
        case "wait":
            self = .wait(try c.decode(AXCondition.self, forKey: .condition), timeout: try c.decodeIfPresent(Double.self, forKey: .timeout) ?? 10)
        case "expect": self = .expect(try c.decode(AXCondition.self, forKey: .condition))
        default:
            throw DecodingError.dataCorruptedError(forKey: .op, in: c, debugDescription: "unknown op \(op)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(op, forKey: .op)
        switch self {
        case .snapshot: break
        case .tap(let t, let n):
            try c.encode(t, forKey: .target)
            try c.encode(n, forKey: .count)
        case .longPress(let t, let s):
            try c.encode(t, forKey: .target)
            try c.encode(s, forKey: .seconds)
        case .type(let text, let into, let replace, let submit):
            try c.encode(text, forKey: .text)
            try c.encodeIfPresent(into, forKey: .into)
            try c.encode(replace, forKey: .replace)
            try c.encode(submit, forKey: .submit)
        case .swipe(let from, let to, let s):
            try c.encode(from, forKey: .from)
            try c.encode(to, forKey: .to)
            try c.encode(s, forKey: .seconds)
        case .scroll(let d, let inside, let pages):
            try c.encode(d, forKey: .direction)
            try c.encodeIfPresent(inside, forKey: .in)
            try c.encode(pages, forKey: .pages)
        case .scrollTo(let q, let d, let n):
            try c.encode(q, forKey: .query)
            try c.encode(d, forKey: .direction)
            try c.encode(n, forKey: .maxSwipes)
        case .press(let b, let s):
            try c.encode(b, forKey: .button)
            try c.encode(s, forKey: .seconds)
        case .perform(let a, let q):
            try c.encode(a, forKey: .action)
            try c.encode(q, forKey: .on)
        case .wait(let cond, let t):
            try c.encode(cond, forKey: .condition)
            try c.encode(t, forKey: .timeout)
        case .expect(let cond):
            try c.encode(cond, forKey: .condition)
        }
    }

    public func jsonData() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }

    public static func decode(_ data: Data) throws -> AXAction {
        try JSONDecoder().decode(AXAction.self, from: data)
    }
}
