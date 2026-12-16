import Foundation
import Testing
@testable import YcodeAppleID
import YcodeCodeSigner
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
#endif

/// Apple's root for Apple's hosts: the fingerprint check, the kept copy, the
/// override and the CA file, with generated certificates (nothing is downloaded).
@Suite(.serialized) struct AppleRootTrustTests {
    final class Fetches: @unchecked Sendable {
        let lock = NSLock()
        var count = 0
        let answer: @Sendable () throws -> Data
        init(_ answer: @escaping @Sendable () throws -> Data) { self.answer = answer }
        func fetch(_ url: URL) throws -> Data {
            lock.withLock { count += 1 }
            #expect(url == AppleRootCertificate.downloadURL)
            return try answer()
        }
    }

    static func fakeRoot(_ name: String = "Ycode Test Root") throws -> [UInt8] { try SelfSignedCertificate.make(commonName: name).certificate.der }

    static func system(_ dir: URL) throws -> String {
        let f = dir.appendingPathComponent("system.pem")
        try Data("SYSTEM-BUNDLE-MARKER".utf8).write(to: f)
        return f.path
    }

    func trust(_ dir: URL, der: [UInt8], fetches: Fetches, override: String? = nil) throws -> AppleRootTrust {
        AppleRootTrust(directory: dir.appendingPathComponent("Trust"), expectedSHA256: AppleRootTrust.sha256(der), overridePath: override,
                       systemBundles: [dir.appendingPathComponent("missing.pem").path, try Self.system(dir)], fetch: { try fetches.fetch($0) })
    }

    @Test func theConstantsNameApplesPublishedRoot() {
        #expect(AppleRootCertificate.downloadURL.scheme == "https" && AppleRootCertificate.downloadURL.host == "www.apple.com")
        #expect(AppleRootCertificate.sha256.count == 64 && AppleRootCertificate.sha256.allSatisfy(\.isHexDigit))
        #expect(AppleRootCertificate.overrideVariable == "YCODE_APPLE_ROOT_CA")
    }

    @Test func downloadsOnceChecksKeepsAndBuildsTheCAFile() async throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let der = try Self.fakeRoot()
        let fetches = Fetches { Data(der) }
        let t = try trust(dir, der: der, fetches: fetches)
        let path = try await t.caBundle()
        let text = try String(contentsOfFile: path, encoding: .utf8)
        #expect(text.hasPrefix("SYSTEM-BUNDLE-MARKER\n") && text.contains(AppleRootTrust.pem(der)))
        #expect(FileManager.default.contents(atPath: t.directory.appendingPathComponent(AppleRootTrust.rootFileName).path) == Data(der))
        _ = try await t.caBundle()
        // A new process (a new instance) uses the kept copy.
        _ = try await trust(dir, der: der, fetches: fetches).caBundle()
        #expect(fetches.count == 1)
    }

    @Test func aWrongFingerprintIsRefusedAndNotKept() async throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let der = try Self.fakeRoot()
        let other = try Self.fakeRoot("Someone Else")
        let t = try trust(dir, der: der, fetches: Fetches { Data(other) })
        do {
            _ = try await t.caBundle()
            Issue.record("a wrong certificate was accepted")
        } catch let e as AppleTrustError {
            #expect(e == .fingerprintMismatch(found: AppleRootTrust.sha256(other)))
            #expect(e.description.contains("YCODE_APPLE_ROOT_CA") && e.description.contains(AppleRootTrust.sha256(other)))
        }
        #expect(!FileManager.default.fileExists(atPath: t.directory.appendingPathComponent(AppleRootTrust.rootFileName).path))
    }

    @Test func aChangedKeptCopyIsDownloadedAgain() async throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let der = try Self.fakeRoot()
        let fetches = Fetches { Data(AppleRootTrust.pem(der).utf8) }   // a PEM answer is read too
        let t = try trust(dir, der: der, fetches: fetches)
        try FileManager.default.createDirectory(at: t.directory, withIntermediateDirectories: true)
        try Data(try Self.fakeRoot("Tampered")).write(to: t.directory.appendingPathComponent(AppleRootTrust.rootFileName))
        _ = try await t.caBundle()
        #expect(fetches.count == 1 && FileManager.default.contents(atPath: t.directory.appendingPathComponent(AppleRootTrust.rootFileName).path) == Data(der))
    }

    @Test func theOverrideIsUsedAsGiven() async throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mine = try Self.fakeRoot("My Copy")
        let file = dir.appendingPathComponent("mine.pem")
        try Data(AppleRootTrust.pem(mine).utf8).write(to: file)
        let fetches = Fetches { throw URLError(.notConnectedToInternet) }
        let t = try trust(dir, der: try Self.fakeRoot(), fetches: fetches, override: file.path)
        let text = try String(contentsOfFile: try await t.caBundle(), encoding: .utf8)
        #expect(text.contains(AppleRootTrust.pem(mine)) && fetches.count == 0)

        let missing = try trust(dir, der: mine, fetches: fetches, override: dir.appendingPathComponent("nope.pem").path)
        await #expect(throws: AppleTrustError.self) { _ = try await missing.caBundle() }
        // No override and no network: a clear refusal.
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("offline"), withIntermediateDirectories: true)
        let offline = try trust(dir.appendingPathComponent("offline"), der: mine, fetches: fetches)
        do {
            _ = try await offline.caBundle()
            Issue.record("no certificate, yet a CA file")
        } catch let e as AppleTrustError {
            #expect(e.description.contains("could not get it") && e.description.contains("YCODE_APPLE_ROOT_CA"))
        }
    }

    @Test func onlyApplesHostsOverHTTPS() {
        for s in ["https://gsa.apple.com/grandslam/GsService2", "https://developerservices2.apple.com/services/v1/teams", "https://apple.com/x"] {
            #expect(AppleHostsTLS.applies(to: URL(string: s)), "\(s)")
        }
        for s in ["http://gsa.apple.com/x", "https://anisette.test/v3/client_info", "http://127.0.0.1:6969/v3/client_info",
                  "https://apple.com.example.org/", "https://notapple.com/", "https://www.example.com/apple.com"] {
            #expect(!AppleHostsTLS.applies(to: URL(string: s)), "\(s)")
        }
    }

    /// B7-F15-APPLEID3: an answer libcurl left gzip-compressed is noticed, not parsed as data.
    @Test func aGzipBodyLeftEncodedIsNoticed() {
        let gz = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0])
        #expect(AppleHostsTLS.stillCompressed(gz, headers: ["Content-Encoding": "gzip"]))
        #expect(AppleHostsTLS.stillCompressed(gz, headers: ["content-encoding": "GZIP"]))
        #expect(!AppleHostsTLS.stillCompressed(Data("<?xml".utf8), headers: ["Content-Encoding": "gzip"]), "decoded: the header stays, the body is plain")
        #expect(!AppleHostsTLS.stillCompressed(gz, headers: [:]))
    }
}

#if os(Linux)
/// libcurl with a CA file, against a local TLS server whose chain ends at a
/// generated root (`openssl s_server`; skipped where openssl is missing).
@Suite(.serialized) struct AppleHostsTLSTests {
    static let openssl = ["/usr/bin/openssl", "/bin/openssl"].first { FileManager.default.isExecutableFile(atPath: $0) }
    static let gzip = ["/usr/bin/gzip", "/bin/gzip"].first { FileManager.default.isExecutableFile(atPath: $0) }

    @discardableResult
    static func run(_ args: [String], in dir: URL) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: openssl!)
        p.arguments = args
        p.currentDirectoryURL = dir
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// A root, a leaf for 127.0.0.1 signed by it, and a server for `dir`'s files
    /// (`-WWW`: the files as bodies; `-HTTP`: each file is a whole HTTP answer, headers included).
    static func server(_ dir: URL, mode: String = "-WWW") throws -> (Process, Int) {
        #expect(try run(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "root.key", "-out", "root.pem", "-days", "1",
                         "-subj", "/CN=Ycode Test Root"], in: dir) == 0)
        #expect(try run(["req", "-newkey", "rsa:2048", "-nodes", "-keyout", "leaf.key", "-out", "leaf.csr", "-subj", "/CN=127.0.0.1"], in: dir) == 0)
        try Data("subjectAltName=IP:127.0.0.1\nbasicConstraints=CA:FALSE\n".utf8).write(to: dir.appendingPathComponent("ext.cnf"))
        #expect(try run(["x509", "-req", "-in", "leaf.csr", "-CA", "root.pem", "-CAkey", "root.key", "-CAcreateserial", "-out", "leaf.pem",
                         "-days", "1", "-extfile", "ext.cnf"], in: dir) == 0)
        try Data("hello from a fake host".utf8).write(to: dir.appendingPathComponent("hello.txt"))
        let free = try FakeLocalListener(.silent)
        let port = Int(free.port)
        free.stop()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: openssl!)
        p.arguments = ["s_server", "-accept", "127.0.0.1:\(port)", "-cert", "leaf.pem", "-key", "leaf.key", mode, "-quiet"]
        p.currentDirectoryURL = dir
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        return (p, port)
    }

    @Test(.enabled(if: AppleHostsTLSTests.openssl != nil)) func trustsTheGivenRootOnly() async throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (server, port) = try Self.server(dir)
        defer {
            // SIGKILL: a child started from a Dispatch worker inherits its blocked signals, SIGTERM included.
            kill(server.processIdentifier, SIGKILL)
            server.waitUntilExit()
        }
        // The fake root through the same path as Apple's (the override, then the CA file).
        let trust = AppleRootTrust(directory: dir.appendingPathComponent("Trust"), overridePath: dir.appendingPathComponent("root.pem").path,
                                   fetch: { _ in throw URLError(.notConnectedToInternet) })
        let caFile = try await trust.caBundle()
        var request = URLRequest(url: URL(string: "https://127.0.0.1:\(port)/hello.txt")!)
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.timeoutInterval = 5
        var answer: (Data, HTTPURLResponse)?
        for _ in 0..<50 where answer == nil {
            do { answer = try await AppleHostsTLS.send(request, caFile: caFile) } catch {
                try await Task.sleep(for: .milliseconds(100))   // the server is still starting
            }
        }
        let (body, response) = try #require(answer)
        #expect(response.statusCode == 200 && String(decoding: body, as: UTF8.self) == "hello from a fake host")

        // --http2 asks libcurl for HTTP/2 over TLS; a server without it (this one) answers over HTTP/1.1.
        let h2 = AppleWireTrace()
        let h2Answer = try await AppleHostsTLS.$preferHTTP2.withValue(true) {
            try await AppleWireTrace.$current.withValue(h2) { try await AppleHostsTLS.send(request, caFile: caFile) }
        }
        #expect(h2Answer.1.statusCode == 200 && h2.protocolVersion == "HTTP/1.1")

        // What libcurl puts on the wire for a body over 1 KiB, as the finish-provisioning
        // request's is: Ycode's headers and libcurl's own, never "Expect: 100-continue"
        // (whatever the fake answers to a POST).
        var post = URLRequest(url: URL(string: "https://127.0.0.1:\(port)/hello.txt")!)
        post.httpMethod = "POST"
        post.setValue("text/x-xml-plist", forHTTPHeaderField: "Content-Type")
        post.setValue("akd/1.0 CFNetwork/1404.0.5 Darwin/22.3.0", forHTTPHeaderField: "User-Agent")
        post.httpBody = Data(repeating: UInt8(ascii: "a"), count: 2000)
        post.timeoutInterval = 5
        let trace = AppleWireTrace()
        _ = try? await AppleWireTrace.$current.withValue(trace) { try await AppleHostsTLS.send(post, caFile: caFile) }
        #expect(trace.protocolVersion == "HTTP/1.1")
        let sent = trace.names.map { $0.lowercased() }
        #expect(sent.contains("content-type") && sent.contains("user-agent") && sent.contains("host") && sent.contains("content-length"), "\(sent)")
        #expect(!sent.contains("expect"), "\(sent)")
        #expect(!trace.names.contains { $0.contains("aaaa") }, "the body is not traced")

        // Without the root (the system bundle only), the chain is refused.
        let system = try #require(AppleRootTrust.systemBundles.first { FileManager.default.fileExists(atPath: $0) })
        do {
            _ = try await AppleHostsTLS.send(request, caFile: system)
            Issue.record("a chain to an untrusted root was accepted")
        } catch let e as AppleTrustError {
            #expect(e.description.lowercased().contains("certificate"), "\(e)")
        }
        // Plain http is never sent this way.
        await #expect(throws: AppleTrustError.self) {
            _ = try await AppleHostsTLS.send(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hello.txt")!), caFile: caFile)
        }
    }

    /// B7-F15-APPLEID3: developer services answer with `Content-Encoding: gzip` (live, 2026-12-15).
    /// libcurl offers the encodings it knows and the body comes out decoded.
    @Test(.enabled(if: AppleHostsTLSTests.openssl != nil && AppleHostsTLSTests.gzip != nil)) func decodesAGzipAnswer() async throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = FakeNetwork.plist(["resultCode": 0, "teams": [["teamId": "TEAM123456", "name": "Example Team", "status": "active"]]])
        try plain.write(to: dir.appendingPathComponent("answer.plist"))
        let gz = Process()
        gz.executableURL = URL(fileURLWithPath: Self.gzip!)
        gz.arguments = ["-n", "-k", "answer.plist"]
        gz.currentDirectoryURL = dir
        try gz.run()
        gz.waitUntilExit()
        let compressed = try Data(contentsOf: dir.appendingPathComponent("answer.plist.gz"))
        #expect(compressed.starts(with: [0x1F, 0x8B]) && compressed != plain)
        let head = "HTTP/1.0 200 OK\r\nContent-Type: text/x-xml-plist\r\nContent-Encoding: gzip\r\nContent-Length: \(compressed.count)\r\n\r\n"
        try (Data(head.utf8) + compressed).write(to: dir.appendingPathComponent("listTeams.http"))
        let (server, port) = try Self.server(dir, mode: "-HTTP")
        defer {
            kill(server.processIdentifier, SIGKILL)
            server.waitUntilExit()
        }
        let trust = AppleRootTrust(directory: dir.appendingPathComponent("Trust"), overridePath: dir.appendingPathComponent("root.pem").path,
                                   fetch: { _ in throw URLError(.notConnectedToInternet) })
        let caFile = try await trust.caBundle()
        var request = URLRequest(url: URL(string: "https://127.0.0.1:\(port)/listTeams.http")!)
        request.timeoutInterval = 5
        let trace = AppleWireTrace()
        var answer: (Data, HTTPURLResponse)?
        for _ in 0..<50 where answer == nil {
            do { answer = try await AppleWireTrace.$current.withValue(trace) { try await AppleHostsTLS.send(request, caFile: caFile) } } catch {
                try await Task.sleep(for: .milliseconds(100))   // the server is still starting
            }
        }
        let (body, response) = try #require(answer)
        #expect(response.statusCode == 200 && response.value(forHTTPHeaderField: "Content-Encoding") == "gzip")
        #expect(body == plain, "the body comes out decoded")
        #expect((try GrandSlamPlist.dictionary(body)["teams"] as? [Any])?.count == 1)
        #expect(trace.names.map { $0.lowercased() }.contains("accept-encoding"), "\(trace.names)")
    }
}
#endif
