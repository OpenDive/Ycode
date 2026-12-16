// Which anisette servers the sign-in suggests and which it warns about
// (B7-F15-APPLEID, owner decisions of 2026-12-15).
//
// Reports associate refused GrandSlam two-factor steps with device data
// computed with Android's libraries (xtool issue #378 and pull request #380,
// which moved xtool's default to a server that runs macOS anisette); an old
// macOS client profile can give the same symptoms (spec §4.1). The field
// starts with the self-run macOS-backed server's local address (owner
// decision, 2026-12-15 evening), still unticked; the public macOS-based
// server is the one-click suggestion. The sheet warns when the typed server
// is one a public list names as Android-based. A warning only: the user may
// still use it.
import Foundation

public enum AnisetteServers {
    /// What the Server field starts with when no server was saved: the self-run
    /// macOS-backed server of docs/APPLE-ACCOUNT-LINUX.md (spec §4).
    public static let defaultAddress = "http://127.0.0.1:6971"

    /// The public macOS-based server the one-click suggestion names (xtool's default since 1.23.0).
    public static let recommended = "https://mac-ani.jkcoxson.com"
    public static let recommendedHost = "mac-ani.jkcoxson.com"

    /// Hosts known to run Android-based anisette: iloader (MIT),
    /// `src/pages/Settings.tsx` at 0464ab04 (2026-12-03), the list headed
    /// "Old android servers", read 2026-12-15. See specs/ide/apple-account.md.
    public static let androidHosts: Set<String> = [
        "ani.sidestore.io", "ani.stikstore.app", "ani.sidestore.app", "ani.sidestore.zip",
        "ani.846969.xyz", "ani.neoarz.xyz", "ani.xu30.top", "anisette.wedotstud.io",
    ]

    /// The host of a typed address, with or without a scheme, lower-cased.
    public static func host(_ address: String) -> String? {
        let t = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let withScheme = t.contains("://") ? t : "https://" + t
        guard let h = URLComponents(string: withScheme)?.host, !h.isEmpty else { return nil }
        let lower = h.lowercased()
        return lower.hasSuffix(".") ? String(lower.dropLast()) : lower
    }

    public static func isAndroidBased(_ address: String) -> Bool { host(address).map(androidHosts.contains) ?? false }

    public static func isRecommended(_ address: String) -> Bool { host(address) == recommendedHost }
}
