// Reading Apple's two-factor answers, the short messages the sign-in sheet
// shows for errors, and the sign-in log (B7-F15-APPLEID). Original Ycode
// code. The answer formats (a property list "Status", a JSON
// "trustedPhoneNumbers" list, an "xmlui" document with an <alert>) are
// interop facts from xtool (MIT, https://github.com/xtool-org/xtool, its
// issues #283, #345 and #424 and pull request #405, which quote Apple's
// answers); see specs/ide/apple-account.md §3.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import YcodeProvisioning

/// What an answer from Apple's two-factor service says.
enum AppleAnswer {
    /// The property list "Status" (`ec`, `em`), at the top or under "Response".
    static func status(_ data: Data) -> (code: Int, message: String)? { GrandSlamPlist.status(data) }

    /// The trusted phone numbers' IDs a JSON answer lists (`GET /auth`, or a 412 from
    /// `PUT /auth/verify/phone`), in Apple's order; text-message numbers first.
    static func phoneNumberIDs(_ data: Data) -> [Int] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let lists = [root["trustedPhoneNumbers"], (root["phoneNumberVerification"] as? [String: Any])?["trustedPhoneNumbers"]]
        guard let numbers = lists.lazy.compactMap({ $0 as? [[String: Any]] }).first(where: { !$0.isEmpty }) else { return [] }
        func id(_ n: [String: Any]) -> Int? { (n["id"] as? Int) ?? Int(n["id"] as? String ?? "") }
        let sms = numbers.filter { ($0["pushMode"] as? String).map { $0.lowercased() == "sms" } ?? true }
        return (sms + numbers).compactMap(id).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
    }

    /// The message in an `xmlui` answer's `<alert … message="…">` (or its title).
    static func alert(_ data: Data) -> String? {
        let text = String(decoding: data.prefix(16_384), as: UTF8.self)
        guard let open = text.range(of: "<alert") else { return nil }
        let tag = text[open.upperBound...].prefix { $0 != ">" }
        func attribute(_ name: String) -> String? {
            guard let r = tag.range(of: " \(name)=\"") ?? tag.range(of: "\n\(name)=\"") ?? tag.range(of: "\t\(name)=\"") else { return nil }
            let value = tag[r.upperBound...].prefix { $0 != "\"" }
            return decodeEntities(String(value)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return [attribute("message"), attribute("title")].compactMap { $0 }.first { !$0.isEmpty }
    }

    /// The first message of a JSON answer's service errors.
    static func serviceError(_ data: Data) -> (code: String?, message: String)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["service_errors", "serviceErrors", "validationErrors"] {
            guard let first = (root[key] as? [[String: Any]])?.first, let message = first["message"] as? String, !message.isEmpty else { continue }
            return ((first["code"] as? String) ?? (first["code"] as? Int).map(String.init), message)
        }
        return nil
    }

    static func decodeEntities(_ s: String) -> String {
        var out = s
        for (entity, char) in [("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: entity, with: char)
        }
        return out
    }

    /// Apple's own reason in an answer (a Status, a service error or an alert), short and
    /// with token-like text redacted, or nil.
    static func reason(_ data: Data) -> String? {
        let raw: String?
        if let s = status(data), s.code != 0 {
            raw = s.message.isEmpty ? "\(s.code)" : "\(s.message) (\(s.code))"
        } else if let e = serviceError(data) {
            raw = e.message
        } else {
            raw = alert(data)
        }
        guard let raw, !raw.isEmpty else { return nil }
        return short(raw)
    }

    /// At most 160 characters, with token-like runs hidden (before the cut, so a
    /// secret is never left in part).
    static func short(_ raw: String) -> String {
        let text = AnisetteCheck.redact(raw)
        return text.count > 160 ? String(text.prefix(157)) + "…" : text
    }

    /// "Apple answered 403: Could not connect to iCloud" (or without the reason).
    static func refusal(_ data: Data, _ response: HTTPURLResponse) -> String {
        let reason = reason(data)
        if response.isSuccess { return reason ?? "Apple refused the request" }
        return "Apple answered \(response.statusCode)" + (reason.map { ": \($0)" } ?? "")
    }
}

/// Short messages for the sign-in sheet. The full error (with its URL and
/// status) goes to the sign-in log (`AppleIDLog`).
public enum AppleIDErrorText {
    /// Added when Apple refuses an anisette server's provisioning with -29003.
    public static let environmentMismatchHint = "Apple refused the anisette server's device data. Try a different anisette server."
    /// Added after a second 409 following an accepted code and after a text message
    /// refused with 403. Reports associate these with anisette servers built on Android's
    /// libraries (xtool #378, #380), but a macOS-derived server with an old client profile
    /// can give them too; they do not identify the backend (spec §2, §4.1).
    public static let twoFactorRefusedHint = "The anisette device profile or saved state may be incompatible. A freshly provisioned server with a current macOS client profile may help."
    /// The errors that point to the anisette server (the sheet then suggests a
    /// macOS-based server when another is selected, B7-F15): -29003 at provisioning, a
    /// second 409 after an accepted code, and -80046 (xtool #378's error). A text message
    /// refused with 403 is read from the sign-in (`AppleIDSignIn.textRefused`).
    public static func pointsToAnisetteServer(_ error: Error) -> Bool {
        switch error {
        case GrandSlamError.stillNeedsSecondFactor: return true
        case GrandSlamError.refused(let code, _) where code == -80046: return true
        case let e as AnisetteError: return e.description.contains("-29003")
        default: return false
        }
    }

    public static let deviceDataRefusedHint = "Apple may be refusing the anisette server's device data for sign-in. Try a different anisette server."

    public static func message(for error: Error) -> String {
        if let e = error as? AppleIDNetworkError { return network(e) }
        if let e = error as? AppleTrustError, case .request(let text) = e { return curl(text) }
        if let e = error as? AnisetteError {
            let text = e.description
            return text.contains("-29003") ? text + "\n" + environmentMismatchHint : text
        }
        if let e = error as? GrandSlamError {
            if case .refused(let code, _) = e, code == -80046 { return e.description + "\n" + deviceDataRefusedHint }
            if case .stillNeedsSecondFactor = e { return e.description + "\n" + twoFactorRefusedHint }
            return e.description
        }
        if let e = error as? URLError { return url(e.code, host: e.failingURL?.host ?? host(of: e as NSError)) }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain, let code = urlCode(ns.code) { return url(code, host: host(of: ns)) }
        let text = "\(error)"
        // Never show an NSError dump ("Error Domain=… UserInfo=…").
        return text.contains("Error Domain=") ? ns.localizedDescription : text
    }

    /// `URLError.Code(rawValue:)` is failable on Linux and not on macOS.
    static func urlCode(_ raw: Int) -> URLError.Code? { URLError.Code(rawValue: raw) }

    static func host(of e: NSError) -> String? {
        (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host ?? (e.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap { URL(string: $0)?.host }
    }

    static func isApple(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return h == "apple.com" || h.hasSuffix(".apple.com")
    }

    static func url(_ code: URLError.Code, host: String?) -> String {
        let name = host ?? "the server"
        switch code {
        case .cannotFindHost, .dnsLookupFailed: return "Can't find the server \(name). Check the address."
        case .cannotConnectToHost: return "Can't connect to \(name). Check that the server is running and the address is right."
        case .timedOut: return "\(name) didn't answer in time. Try again."
        case .notConnectedToInternet: return "This computer isn't connected to the internet."
        case .networkConnectionLost: return "The connection to \(name) was lost. Try again."
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .clientCertificateRejected:
            return "Can't make a secure connection to \(name)."
        case .badURL, .unsupportedURL: return "The address of \(name) isn't valid."
        default: return "Can't reach \(name) (error \(code.rawValue))."
        }
    }

    static func network(_ e: AppleIDNetworkError) -> String {
        guard case .http(let status, let urlText) = e else { return e.description }
        let host = URL(string: urlText)?.host
        if isApple(host) {
            switch status {
            case 503: return "Apple's server answered 503 (busy or refused). Try again later."
            case 500...: return "Apple's server answered \(status). Try again later."
            case 429: return "Apple's server answered 429 (too many requests). Wait a while, then try again."
            default: return "Apple's server refused the request (\(status))."
            }
        }
        return "\(host ?? "The server") answered \(status)."
    }

    /// libcurl's messages on Linux's route to Apple ("gsa.apple.com: Could not resolve host: …").
    static func curl(_ text: String) -> String {
        let host = text.split(separator: ":", maxSplits: 1).first.map(String.init)
        let name = host.flatMap { $0.contains(".") && !$0.contains(" ") ? $0 : nil }
        let l = text.lowercased()
        if l.contains("resolve host") { return url(.cannotFindHost, host: name) }
        if l.contains("timed out") || l.contains("timeout") { return url(.timedOut, host: name) }
        if l.contains("couldn't connect") || l.contains("failed to connect") || l.contains("connection refused") { return url(.cannotConnectToHost, host: name) }
        if l.contains("ssl") || l.contains("certificate") || l.contains("tls") { return url(.secureConnectionFailed, host: name) }
        return text
    }
}

/// The sign-in log: one line per request to Apple or the anisette server
/// (method, host, path, status, time, Apple's status code) and each failure
/// with its full text. Never headers, bodies, passwords, codes, tokens or
/// anisette values. Standard error by default; off in test processes unless
/// `YCODE_APPLEID_LOG=1`; `YCODE_APPLEID_LOG=0` turns it off.
public enum AppleIDLog {
    public nonisolated(unsafe) static var sink: (@Sendable (String) -> Void)? = defaultSink(ProcessInfo.processInfo.environment)
    /// A sink for the current task only (tests), ahead of `sink`.
    @TaskLocal static var capture: (@Sendable (String) -> Void)?
    /// The GrandSlam operation a request carries ("init", "complete", "apptokens"), for its line.
    @TaskLocal static var operation: String?

    static func defaultSink(_ env: [String: String]) -> (@Sendable (String) -> Void)? {
        switch env["YCODE_APPLEID_LOG"] {
        case "0": return nil
        case "1": break
        default: if ProvisioningNetwork.isTestProcess { return nil }
        }
        return { line in FileHandle.standardError.write(Data((line + "\n").utf8)) }
    }

    static var output: (@Sendable (String) -> Void)? { capture ?? sink }

    static func line(_ text: String) { output?("ycode appleid: " + text) }

    static func where_(_ url: URL?) -> String { "\(url?.host ?? "?")\(url?.path ?? "")" }

    static func request(_ r: URLRequest, status: Int?, data: Data?, contentType: String? = nil, error: Error?, milliseconds: Int) {
        guard output != nil else { return }
        var text = "\(r.httpMethod ?? "GET") \(where_(r.url))"
        if let operation { text += " (\(operation))" }
        if let status {
            text += " → \(status)"
            if AppleIDErrorText.isApple(r.url?.host), let data { text += answer(status: status, data: data, contentType: contentType) }
        } else if let error {
            text += " → failed: \(AnisetteCheck.redact("\(error)"))"
        }
        line(text + " in \(milliseconds) ms")
    }
}

extension AppleIDLog {
    /// What an answer from Apple said, for its log line: a property list's Status
    /// (`ec`, `au`, `em`), else a refusal's reason, else, for a 2xx with neither,
    /// the answer's type and size (an answer Ycode can't read shows up as such).
    static func answer(status: Int, data: Data, contentType: String?) -> String {
        if let s = GrandSlamPlist.statusFields(data) {
            var t = ", Status ec \(s.code)"
            // An action name ("secondaryAuth", "trustedDeviceSecondaryAuth"): letters only, else not shown.
            if let au = s.action, !au.isEmpty {
                t += ", au " + (au.count <= 64 && au.allSatisfy { $0.isASCII && $0.isLetter } ? au : "(not a name)")
            }
            if !s.message.isEmpty { t += ", em \"\(AppleAnswer.short(s.message))\"" }
            return t
        }
        if !(200..<300).contains(status) { return AppleAnswer.reason(data).map { ", \"\($0)\"" } ?? "" }
        if (try? PropertyListSerialization.propertyList(from: data, format: nil)) != nil { return "" }
        let type = contentType.map { $0.split(separator: ";").first.map(String.init) ?? $0 } ?? "no type"
        return ", answer \(type), \(data.count) bytes"
    }
}

/// Logs each request through `AppleIDLog` (names and statuses only) and sends it on.
struct LoggedAppleIDTransport: AppleIDTransport, AppleIDWebSocketFactory {
    let base: any AppleIDTransport & AppleIDWebSocketFactory

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let start = Date()
        func ms() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        do {
            let (data, response) = try await base.send(request)
            AppleIDLog.request(request, status: response.statusCode, data: data, contentType: response.value(forHTTPHeaderField: "Content-Type"),
                               error: nil, milliseconds: ms())
            return (data, response)
        } catch {
            AppleIDLog.request(request, status: nil, data: nil, error: error, milliseconds: ms())
            throw error
        }
    }

    func open(_ url: URL) async throws -> any AppleIDWebSocket { try await base.open(url) }
}
