import Foundation

/// Captures (spec §4.3) and the HTML audit report (§4.4).
public enum AXAuditReport {
    /// A capture's width in the report, in pixels (twice the 240-pt column).
    public static let captureWidth = 480

    /// The screen with the issue's element outlined in blue (Capture).
    public static func capture(_ pixels: AXPixels, issue: AXAuditIssue) -> AXPixels {
        var p = pixels
        let c = AXInspectorConstants.issueHighlight
        let blue = AXColor(r: UInt8(c.r * 255), g: UInt8(c.g * 255), b: UInt8(c.b * 255))
        let f = issue.frame, w = 2.0
        for edge in [AXRect(x: f.x - w, y: f.y - w, width: f.width + 2 * w, height: w),
                     AXRect(x: f.x - w, y: f.maxY, width: f.width + 2 * w, height: w),
                     AXRect(x: f.x - w, y: f.y, width: w, height: f.height),
                     AXRect(x: f.maxX, y: f.y, width: w, height: f.height)] {
            p.fillRect(edge, blue)
        }
        return p
    }

    /// One self-contained HTML file: one section per audit, one table row
    /// per issue (type, description, detailed description, fix suggestion,
    /// capture as a data URL) (§4.4).
    public static func html(_ runs: [AXAuditRun], target: String, showIgnored: Bool = false, captures: Bool = true) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        let f = ISO8601DateFormatter()
        var out = """
        <!DOCTYPE html>
        <html lang="en"><head><meta charset="utf-8"><title>\(esc(AXInspectorConstants.windowTitle)): \(esc(target))</title>
        <style>body{font:13px -apple-system,system-ui,sans-serif;margin:24px;color:#1d1d1f}h1{font-size:20px}h2{font-size:16px;margin-top:28px}
        table{border-collapse:collapse;width:100%}td,th{border-top:1px solid #d2d2d7;padding:8px;vertical-align:top;text-align:left}
        th{font-weight:600}.d{color:#6e6e73}img{max-width:240px;border:1px solid #d2d2d7;border-radius:8px}</style></head><body>
        <h1>\(esc(AXInspectorConstants.windowTitle)) \u{2014} \(esc(target))</h1>

        """
        for r in runs.sorted(by: { $0.number < $1.number }) {
            let issues = r.visibleIssues(showIgnored: showIgnored)
            out += "<h2>\(esc(r.name)) \u{2014} \(esc(r.appName))</h2>\n<p class=\"d\">\(esc(f.string(from: r.date))) \u{00B7} \(esc(r.summary))</p>\n"
            guard !issues.isEmpty else { continue }
            out += "<table><tr><th>Type</th><th>\(esc(AXInspectorConstants.reportIssue))</th><th>\(esc(AXInspectorConstants.reportFix))</th><th>\(esc(AXInspectorConstants.capture))</th></tr>\n"
            for i in issues {
                var img = ""
                if captures, let p = r.pixels {
                    img = "<img alt=\"\(esc(i.elementName))\" src=\"data:image/png;base64,\(AXPNG.encode(capture(p, issue: i).fitted(maxWidth: captureWidth)).base64EncodedString())\">"
                }
                let fix = i.fix.split(separator: "\n").map { esc(String($0)) }.joined(separator: "<br>")
                out += "<tr><td>\(esc(i.kind.title))</td><td><b>\(esc(i.title))</b><br>\(esc(i.elementName))<br><span class=\"d\">\(esc(i.detail))</span></td>"
                    + "<td>\(fix)</td><td>\(img)</td></tr>\n"
            }
            out += "</table>\n"
        }
        return out + "</body></html>\n"
    }
}

/// A small PNG writer (RFC 2083) for captures in the report: each row
/// filtered with Sub, then DEFLATE (RFC 1951) with the fixed Huffman codes
/// and runs of repeated bytes as distance-1 matches, which keeps the flat
/// colours of a screen small.
public enum AXPNG {
    public static func encode(_ p: AXPixels) -> Data {
        let stride = p.width * 4
        var raw = [UInt8]()
        raw.reserveCapacity((stride + 1) * p.height)
        p.rgba.withUnsafeBufferPointer { px in
            for y in 0..<p.height {
                raw.append(1)   // Sub
                let row = y * stride
                for i in 0..<stride { raw.append(i < 4 ? px[row + i] : px[row + i] &- px[row + i - 4]) }
            }
        }
        var z: [UInt8] = [0x78, 0x01]
        z += deflateFixed(raw)
        z += be32(adler32(raw))
        var out: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        out += chunk("IHDR", be32(UInt32(p.width)) + be32(UInt32(p.height)) + [8, 6, 0, 0, 0])
        out += chunk("IDAT", z)
        out += chunk("IEND", [])
        return Data(out)
    }

    /// Bits, least significant first (RFC 1951 §3.1.1).
    struct Bits {
        var out: [UInt8] = []
        var acc: UInt32 = 0
        var pending: UInt32 = 0
        mutating func put(_ value: UInt32, _ n: UInt32) {
            acc |= value << pending
            pending += n
            while pending >= 8 {
                out.append(UInt8(acc & 0xFF))
                acc >>= 8
                pending -= 8
            }
        }
        /// A Huffman code, most significant bit first.
        mutating func code(_ c: UInt32, _ n: UInt32) {
            var r: UInt32 = 0
            for i in 0..<n where c & (1 << i) != 0 { r |= 1 << (n - 1 - i) }
            put(r, n)
        }
        mutating func flush() -> [UInt8] {
            if pending != 0 { out.append(UInt8(acc & 0xFF)) }
            acc = 0
            pending = 0
            return out
        }
    }

    static let lengthBase: [Int] = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lengthExtra: [UInt32] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]

    static func literal(_ v: Int, _ b: inout Bits) {
        switch v {
        case 0...143: b.code(UInt32(0x30 + v), 8)
        case 144...255: b.code(UInt32(0x190 + v - 144), 9)
        case 256...279: b.code(UInt32(v - 256), 7)
        default: b.code(UInt32(0xC0 + v - 280), 8)
        }
    }

    /// One final fixed-Huffman block; runs of a repeated byte become
    /// matches at distance 1.
    static func deflateFixed(_ data: [UInt8]) -> [UInt8] {
        var b = Bits()
        b.put(1, 1)   // BFINAL
        b.put(1, 2)   // BTYPE 01: fixed codes
        var i = 0
        while i < data.count {
            var run = 0
            if i > 0 {
                while run < 258, i + run < data.count, data[i + run] == data[i - 1] { run += 1 }
            }
            if run >= 3 {
                var k = lengthBase.count - 1
                while lengthBase[k] > run { k -= 1 }
                literal(257 + k, &b)
                b.put(UInt32(run - lengthBase[k]), lengthExtra[k])
                b.code(0, 5)   // distance code 0: distance 1
                i += run
            } else {
                literal(Int(data[i]), &b)
                i += 1
            }
        }
        literal(256, &b)
        return b.flush()
    }

    static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    static func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        let body = Array(type.utf8) + data
        return be32(UInt32(data.count)) + body + be32(crc32(body))
    }

    static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ b: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for x in b { c = crcTable[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    static func adler32(_ b: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, s: UInt32 = 0
        for x in b {
            a = (a + UInt32(x)) % 65521
            s = (s + a) % 65521
        }
        return s << 16 | a
    }
}
