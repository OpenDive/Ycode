// The locale Ycode names in Apple Account requests (X-MMe-Country,
// X-Apple-I-Locale, X-Apple-Locale, sign-in's "loc"). On Linux, Foundation's
// Locale.current.region can be "001" (the world) even with LANG=en_US.UTF-8,
// so Ycode reads the POSIX locale variables itself. Original Ycode code.
import Foundation

public enum AppleLocale {
    /// The locale text to read: LC_ALL, LC_MESSAGES, LANG (the first set) on
    /// Linux; Foundation's identifier elsewhere.
    static func source(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        #if os(Linux)
        return ["LC_ALL", "LC_MESSAGES", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? ""
        #else
        return Locale.current.identifier
        #endif
    }

    /// Language and region of a locale text ("en_US.UTF-8", "de-DE@euro",
    /// "en_US@rg=gbzzzz"). The region is two letters, else "US"; the language
    /// two or three letters, else "en". "C", "POSIX" and "001" give en_US.
    public static func parse(_ text: String) -> (language: String, region: String) {
        let base = text.split(separator: ".", maxSplits: 1).first.map(String.init) ?? ""
        let name = base.split(separator: "@", maxSplits: 1).first.map(String.init) ?? ""
        let parts = name.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
        func letters(_ s: String, _ counts: ClosedRange<Int>) -> Bool { counts.contains(s.count) && s.allSatisfy { $0.isASCII && $0.isLetter } }
        let language = parts.first.flatMap { letters($0, 2...3) ? $0.lowercased() : nil } ?? "en"
        let region = parts.dropFirst().first { letters($0, 2...2) }?.uppercased() ?? "US"
        return (language, region)
    }

    /// X-MMe-Country.
    public static var region: String { parse(source()).region }
    /// X-Apple-I-Locale, X-Apple-Locale, "loc": "en_US".
    public static var identifier: String {
        let p = parse(source())
        return "\(p.language)_\(p.region)"
    }
}
