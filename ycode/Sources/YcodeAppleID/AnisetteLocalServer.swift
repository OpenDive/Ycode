// A suggestion for the sign-in sheet (B7-ANISETTE): when the anisette
// server field is empty and an anisette v3 server answers on this computer
// (the address docs/APPLE-ACCOUNT-LINUX.md sets up), the sheet pre-fills
// that address. The acknowledgement stays unticked, so nothing is used
// until the user ticks it and signs in. Shared by both IDEs through
// `AppleIDSignInModel`; the probe never leaves this computer and is off in
// test processes (tests pass their own).
import Foundation
import YcodeProvisioning
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum AnisetteLocalServer {
    /// Where docs/APPLE-ACCOUNT-LINUX.md runs the server (published on loopback only).
    public static let address = "http://127.0.0.1:6969"
    public static let timeout: Duration = .milliseconds(300)

    /// Whether an anisette v3 server answers `GET /v3/client_info` at
    /// `server` with its client info within `timeout`.
    public static func answers(_ server: URL, timeout: Duration = timeout,
                               transport: any AppleIDTransport = URLSessionAppleIDTransport()) async -> Bool {
        final class Once: @unchecked Sendable {
            let lock = NSLock()
            var continuation: CheckedContinuation<Bool, Never>?
            var work: Task<Void, Never>?
            func finish(_ value: Bool) {
                let (c, w) = lock.withLock { () -> (CheckedContinuation<Bool, Never>?, Task<Void, Never>?) in
                    defer { continuation = nil; work = nil }
                    return (continuation, work)
                }
                w?.cancel()
                c?.resume(returning: value)
            }
        }
        let once = Once()
        return await withCheckedContinuation { c in
            once.lock.withLock { once.continuation = c }
            let work = Task {
                var r = URLRequest(url: server.appendingPathComponent("v3/client_info"))
                r.httpMethod = "GET"
                r.timeoutInterval = max(0.05, timeout / .seconds(1))
                guard let (data, response) = try? await transport.send(r), response.isSuccess,
                      let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any], info["client_info"] is String else {
                    once.finish(false)
                    return
                }
                once.finish(true)
            }
            once.lock.withLock { if once.continuation != nil { once.work = work } }
            Task {
                try? await Task.sleep(for: timeout)
                once.finish(false)
            }
        }
    }
}

extension AppleIDSignInModel {
    /// The probe new sheets use: the live one, or none in a test process.
    /// The Linux walk replaces it so its pictures don't depend on the machine.
    public static var defaultLocalServerProbe: (@Sendable (URL) async -> Bool)? = ProvisioningNetwork.isTestProcess ? nil : liveLocalServerProbe

    static let liveLocalServerProbe: @Sendable (URL) async -> Bool = { await AnisetteLocalServer.answers($0) }

    /// Nothing typed yet (a suggestion then changes nothing the user did;
    /// the macOS sheet redraws its fields from the model).
    var isUntouched: Bool {
        serverAddress.trimmingCharacters(in: .whitespaces).isEmpty && appleID.isEmpty && password.isEmpty
    }

    /// Pre-fills `address` when the sign-in is showing, nothing is typed and
    /// an anisette server answers there. The acknowledgement stays unticked.
    @discardableResult
    public func suggestLocalServer(at address: String = AnisetteLocalServer.address) async -> Bool {
        guard showsServer, stage == .credentials, isUntouched, let probe = localServerProbe, let url = URL(string: address) else { return false }
        guard await probe(url), stage == .credentials, isUntouched else { return false }
        serverAddress = address
        serverAcknowledged = false
        changed()
        return true
    }
}
