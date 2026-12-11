// A small unsigned big integer for the SRP exchange (Ycode's own code):
// the four operations, comparison and modular exponentiation on 32-bit
// limbs. Division is Knuth's algorithm D (The Art of Computer Programming,
// vol. 2, §4.3.1). Only what SRP-6a with a 2048-bit group needs; not
// constant time (the exchange is one sign-in, on the user's own machine).
import Foundation

struct BigUInt: Equatable, Comparable, Sendable, CustomStringConvertible {
    /// Little-endian limbs with no trailing zero limbs (zero is empty).
    private(set) var limbs: [UInt32]

    init() { limbs = [] }

    init(_ value: UInt64) {
        limbs = [UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]
        normalize()
    }

    init(limbs: [UInt32]) {
        self.limbs = limbs
        normalize()
    }

    /// Big-endian bytes, as SRP sends numbers.
    init<C: Collection>(bytes: C) where C.Element == UInt8 {
        let b = Array(bytes)
        var out = [UInt32](repeating: 0, count: (b.count + 3) / 4)
        for (i, byte) in b.reversed().enumerated() { out[i / 4] |= UInt32(byte) << (8 * UInt32(i % 4)) }
        limbs = out
        normalize()
    }

    /// Hexadecimal digits (spaces and line breaks are ignored).
    init?(hex: String) {
        let digits = hex.filter { !$0.isWhitespace }
        var bytes: [UInt8] = []
        var chars = Array(digits)
        if chars.count % 2 == 1 { chars.insert("0", at: 0) }
        var i = 0
        while i < chars.count {
            guard let v = UInt8(String(chars[i...i + 1]), radix: 16) else { return nil }
            bytes.append(v)
            i += 2
        }
        self.init(bytes: bytes)
    }

    private mutating func normalize() {
        while limbs.last == 0 { limbs.removeLast() }
    }

    var isZero: Bool { limbs.isEmpty }

    var bitWidth: Int { limbs.isEmpty ? 0 : limbs.count * 32 - limbs[limbs.count - 1].leadingZeroBitCount }

    /// The shortest big-endian bytes (none for zero).
    var bytes: [UInt8] {
        var out: [UInt8] = []
        for limb in limbs.reversed() {
            out += [UInt8(limb >> 24), UInt8(truncatingIfNeeded: limb >> 16), UInt8(truncatingIfNeeded: limb >> 8), UInt8(truncatingIfNeeded: limb)]
        }
        return Array(out.drop { $0 == 0 })
    }

    /// Big-endian bytes left-padded with zeros to `count`.
    func bytes(padded count: Int) -> [UInt8] {
        let b = bytes
        return b.count >= count ? b : [UInt8](repeating: 0, count: count - b.count) + b
    }

    var description: String { bytes.map { String(format: "%02X", $0) }.joined() }

    static func < (l: BigUInt, r: BigUInt) -> Bool {
        if l.limbs.count != r.limbs.count { return l.limbs.count < r.limbs.count }
        for i in stride(from: l.limbs.count - 1, through: 0, by: -1) where l.limbs[i] != r.limbs[i] { return l.limbs[i] < r.limbs[i] }
        return false
    }

    static func + (l: BigUInt, r: BigUInt) -> BigUInt {
        var out = [UInt32](repeating: 0, count: max(l.limbs.count, r.limbs.count) + 1)
        var carry: UInt64 = 0
        for i in 0..<out.count {
            let s = UInt64(i < l.limbs.count ? l.limbs[i] : 0) + UInt64(i < r.limbs.count ? r.limbs[i] : 0) + carry
            out[i] = UInt32(truncatingIfNeeded: s)
            carry = s >> 32
        }
        return BigUInt(limbs: out)
    }

    /// `l - r`; `l` must not be less than `r`.
    static func - (l: BigUInt, r: BigUInt) -> BigUInt {
        precondition(l >= r, "BigUInt subtraction would be negative")
        var out = l.limbs
        var borrow: Int64 = 0
        for i in 0..<out.count {
            var d = Int64(out[i]) - Int64(i < r.limbs.count ? r.limbs[i] : 0) - borrow
            if d < 0 { d += 1 << 32; borrow = 1 } else { borrow = 0 }
            out[i] = UInt32(d)
        }
        return BigUInt(limbs: out)
    }

    static func * (l: BigUInt, r: BigUInt) -> BigUInt {
        if l.isZero || r.isZero { return BigUInt() }
        var out = [UInt32](repeating: 0, count: l.limbs.count + r.limbs.count)
        for i in 0..<l.limbs.count {
            var carry: UInt64 = 0
            let a = UInt64(l.limbs[i])
            for j in 0..<r.limbs.count {
                let t = a * UInt64(r.limbs[j]) + UInt64(out[i + j]) + carry
                out[i + j] = UInt32(truncatingIfNeeded: t)
                carry = t >> 32
            }
            out[i + r.limbs.count] = UInt32(carry)
        }
        return BigUInt(limbs: out)
    }

    static func % (l: BigUInt, r: BigUInt) -> BigUInt { l.quotientAndRemainder(dividingBy: r).remainder }

    static func / (l: BigUInt, r: BigUInt) -> BigUInt { l.quotientAndRemainder(dividingBy: r).quotient }

    /// Knuth's algorithm D.
    func quotientAndRemainder(dividingBy divisor: BigUInt) -> (quotient: BigUInt, remainder: BigUInt) {
        precondition(!divisor.isZero, "BigUInt division by zero")
        if self < divisor { return (BigUInt(), self) }
        if divisor.limbs.count == 1 {
            let d = UInt64(divisor.limbs[0])
            var q = [UInt32](repeating: 0, count: limbs.count)
            var rem: UInt64 = 0
            for i in stride(from: limbs.count - 1, through: 0, by: -1) {
                let cur = (rem << 32) | UInt64(limbs[i])
                q[i] = UInt32(cur / d)
                rem = cur % d
            }
            return (BigUInt(limbs: q), BigUInt(rem))
        }
        // Normalize so the divisor's top limb has its high bit set.
        let shift = UInt32(divisor.limbs[divisor.limbs.count - 1].leadingZeroBitCount)
        let v = Self.shiftLeft(divisor.limbs, shift, extra: false)
        var u = Self.shiftLeft(limbs, shift, extra: true)
        let n = v.count, m = u.count - n - 1
        var q = [UInt32](repeating: 0, count: m + 1)
        let base: UInt64 = 1 << 32
        let vTop = UInt64(v[n - 1]), vNext = UInt64(v[n - 2])
        for j in stride(from: m, through: 0, by: -1) {
            let num = (UInt64(u[j + n]) << 32) | UInt64(u[j + n - 1])
            var qhat = num / vTop
            var rhat = num % vTop
            while qhat >= base || qhat * vNext > ((rhat << 32) | UInt64(u[j + n - 2])) {
                qhat -= 1
                rhat += vTop
                if rhat >= base { break }
            }
            // u[j...j+n] -= qhat * v
            var borrow: Int64 = 0
            var carry: UInt64 = 0
            for i in 0..<n {
                let p = qhat * UInt64(v[i]) + carry
                carry = p >> 32
                let t = Int64(u[i + j]) - borrow - Int64(p & 0xFFFF_FFFF)
                u[i + j] = UInt32(truncatingIfNeeded: t)
                borrow = t < 0 ? 1 : 0
            }
            let t = Int64(u[j + n]) - borrow - Int64(carry)
            u[j + n] = UInt32(truncatingIfNeeded: t)
            if t < 0 {
                // Added back: qhat was one too large.
                qhat -= 1
                var c: UInt64 = 0
                for i in 0..<n {
                    let s = UInt64(u[i + j]) + UInt64(v[i]) + c
                    u[i + j] = UInt32(truncatingIfNeeded: s)
                    c = s >> 32
                }
                u[j + n] = UInt32(truncatingIfNeeded: UInt64(u[j + n]) + c)
            }
            q[j] = UInt32(truncatingIfNeeded: qhat)
        }
        let remainder = Self.shiftRight(Array(u[0..<n]), shift)
        return (BigUInt(limbs: q), BigUInt(limbs: remainder))
    }

    private static func shiftLeft(_ a: [UInt32], _ s: UInt32, extra: Bool) -> [UInt32] {
        var out = [UInt32](repeating: 0, count: a.count + (extra ? 1 : 0))
        if s == 0 {
            for i in 0..<a.count { out[i] = a[i] }
            return out
        }
        var carry: UInt32 = 0
        for i in 0..<a.count {
            out[i] = (a[i] << s) | carry
            carry = a[i] >> (32 - s)
        }
        if extra { out[a.count] = carry }
        return out
    }

    private static func shiftRight(_ a: [UInt32], _ s: UInt32) -> [UInt32] {
        if s == 0 { return a }
        var out = a
        for i in 0..<a.count {
            out[i] = (a[i] >> s) | (i + 1 < a.count ? a[i + 1] << (32 - s) : 0)
        }
        return out
    }

    /// `self ** exponent mod modulus` (left-to-right square and multiply).
    func power(_ exponent: BigUInt, modulus: BigUInt) -> BigUInt {
        precondition(!modulus.isZero, "BigUInt power with a zero modulus")
        if modulus == BigUInt(1) { return BigUInt() }
        var result = BigUInt(1)
        let base = self % modulus
        let bits = exponent.bitWidth
        for i in stride(from: bits - 1, through: 0, by: -1) {
            result = (result * result) % modulus
            if exponent.limbs[i / 32] >> UInt32(i % 32) & 1 == 1 { result = (result * base) % modulus }
        }
        return result
    }
}
