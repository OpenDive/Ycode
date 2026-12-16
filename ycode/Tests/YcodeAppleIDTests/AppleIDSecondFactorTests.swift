import Foundation
import Testing
@testable import YcodeAppleID
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// B7-F15-APPLEID: what the first live sign-in showed (no device prompt, a 403
/// on the text message, a 503 a minute after the code), against the fakes only.
@Suite struct AppleIDSecondFactorTests {
    static let password = "correct horse"

    static func setup(_ factor: FakeGrandSlam.SecondFactor = .trustedDevice, anisette: any AnisetteProvider = FixedAnisette())
        -> (FakeNetwork, FakeGrandSlam, AppleIDSignIn) {
        let net = FakeNetwork()
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: password, secondFactor: factor)
        net.grandSlam = gs
        return (net, gs, AppleIDSignIn(appleID: "dev@example.com", password: password, client: GrandSlamClient(transport: net, anisette: anisette)))
    }

    static let twoFactorHeaders: Set<String> = Set(["Accept", "Content-Type", "User-Agent", "X-Apple-App-Info", "X-Xcode-Version",
                                                    "X-Apple-Identity-Token", "X-MMe-Client-Info", "X-Mme-Device-Id", "X-Apple-Locale",
                                                    "X-Apple-I-TimeZone", "X-Apple-I-Client-Time", "X-Apple-I-MD-RINFO", "X-Apple-I-MD-M",
                                                    "X-Apple-I-MD-LU", "X-Apple-I-MD"].map { $0.lowercased() })

    /// The same headers on every /auth-family request; the JSON ones swap Accept and Content-Type, validate adds security-code.
    @Test func authFamilyHeadersMatchXtool() async throws {
        let (net, gs, s) = Self.setup()
        _ = try await s.start()
        _ = try await s.sendTextMessage()
        _ = try await s.submit(code: "123456")
        _ = gs
        for path in ["/auth/verify/trusteddevice", "/auth", "/auth/verify/phone", "/auth/verify/phone/securitycode"] {
            let r = try #require(net.requests.first { $0.url.path == path }, "\(path)")
            #expect(Set(r.headers.fields.keys) == Self.twoFactorHeaders, "\(path): \(Set(r.headers.fields.keys).symmetricDifference(Self.twoFactorHeaders))")
            #expect(r.headers["X-Apple-Identity-Token"] == Data("000123-08-abcdef:IDMS-TOKEN".utf8).base64EncodedString())
        }
        let (net2, _, s2) = Self.setup()
        _ = try await s2.start()
        _ = try await s2.submit(code: "123456")
        let validate = try #require(net2.requests.first { $0.url.path == "/grandslam/GsService2/validate" })
        #expect(Set(validate.headers.fields.keys) == Self.twoFactorHeaders.union(["security-code"]))
        #expect(validate.headers["Accept"] == "application/x-buddyml" && validate.headers["Content-Type"] == "application/x-plist")
    }

    /// After an accepted code, a second 409 is said as such (with the anisette hint), once, and logged
    /// with the exchange's status, Status au, and whether the device stayed the same.
    @Test func stillAsksAfterTheCode() async throws {
        let lines = AppleIDLogTests.Lines()
        let net = FakeNetwork()
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: Self.password, secondFactor: .trustedDevice)
        gs.asksAgainAfterCode = true
        net.grandSlam = gs
        let s = AppleIDSignIn(appleID: "dev@example.com", password: Self.password,
                              client: GrandSlamClient(transport: LoggedAppleIDTransport(base: net), anisette: FixedAnisette()))
        var thrown: Error?
        await AppleIDLog.$capture.withValue({ lines.add($0) }) {
            do {
                _ = try await s.start()
                _ = try await s.submit(code: "123456")
            } catch { thrown = error }
        }
        #expect(thrown as? GrandSlamError == .stillNeedsSecondFactor("trustedDeviceSecondaryAuth"))
        #expect(AppleIDErrorText.message(for: thrown!) == "Apple accepted the code, then asked for two-factor authentication again.\n" + AppleIDErrorText.twoFactorRefusedHint)
        #expect(net.requests.filter { $0.url.path == "/grandslam/GsService2" }.count == 4, "init and complete twice, no apptokens, no retry")
        let text = lines.all.joined(separator: "\n")
        #expect(text.contains("POST gsa.apple.com/grandslam/GsService2 (complete) → 200, Status ec 0, au trustedDeviceSecondaryAuth in "))
        #expect(text.contains("password exchange 1: status-code 409, url trustedDeviceSecondaryAuth"))
        #expect(text.contains("device identity: init and complete the same: yes"))
        #expect(text.contains("password exchange 2: status-code 409, url trustedDeviceSecondaryAuth"))
        #expect(text.contains("device identity against the first exchange: device ID same, local user same, machine ID same, routing info same, client info same, user agent same; init and complete the same: yes"))
        for secret in [Self.password, "123456", "IDMS-TOKEN", "T1RQ", "TUlE", "DEVICE-ID"] {
            #expect(!text.contains(secret), "the log shows \(secret)")
        }
    }

    /// A device value that changes between the two exchanges is named (never shown).
    @Test func aChangedDeviceIsSaid() async throws {
        final class Changing: AnisetteProvider, @unchecked Sendable {
            let lock = NSLock()
            var calls = 0
            var summary: String { "changing" }
            func deviceInfo() async throws -> AnisetteDeviceInfo { try await FixedAnisette().deviceInfo() }
            func anisette() async throws -> AnisetteData {
                var a = try await FixedAnisette().anisette()
                let n = lock.withLock { calls += 1; return calls }
                if n > 2 { a.machineID = "TUlEMg==" } // after the first exchange's init and complete
                return a
            }
            func reset() async {}
        }
        let lines = AppleIDLogTests.Lines()
        let net = FakeNetwork()
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: Self.password, secondFactor: .trustedDevice)
        net.grandSlam = gs
        let s = AppleIDSignIn(appleID: "dev@example.com", password: Self.password, client: GrandSlamClient(transport: net, anisette: Changing()))
        try await AppleIDLog.$capture.withValue({ lines.add($0) }) {
            _ = try await s.start()
            _ = try await s.submit(code: "123456")
        }
        #expect(lines.all.contains { $0.contains("device identity against the first exchange: device ID same, local user same, machine ID changed,") })
        #expect(!lines.all.joined().contains("TUlEMg=="))
    }

    /// An answer from Apple that isn't a property list: its type and size, so an unreadable 200 shows.
    @Test func answerShapes() {
        #expect(AppleIDLog.answer(status: 200, data: Data("<html>x</html>".utf8), contentType: "text/html; charset=utf-8") == ", answer text/html, 14 bytes")
        #expect(AppleIDLog.answer(status: 200, data: Data(), contentType: nil) == ", answer no type, 0 bytes")
        #expect(AppleIDLog.answer(status: 200, data: FakeNetwork.plist(["Status": ["ec": 0, "em": ""]]), contentType: "application/x-plist") == ", Status ec 0")
        #expect(AppleIDLog.answer(status: 200, data: FakeNetwork.plist(["Response": ["Status": ["ec": -80046, "em": "This action cannot be completed at this time.", "au": "secondaryAuth"]]]),
                                  contentType: nil) == ", Status ec -80046, au secondaryAuth, em \"This action cannot be completed at this time.\"")
        #expect(AppleIDLog.answer(status: 403, data: Self.xmluiRefusal, contentType: "application/x-buddyml") == ", \"Could not connect to iCloud\"")
    }

    static let xmluiRefusal = Data("""
        <xmlui >
            <alert message="Could not connect to iCloud" cancelButtonTitle="OK"/>
        </xmlui>
        """.utf8)

    /// The request that makes the devices show the code: right after the password
    /// exchange, a GET with the identity token, the anisette and client headers.
    @Test func trustedDeviceRequestCarriesTheIdentity() async throws {
        let (net, _, s) = Self.setup()
        let step1 = try await s.start()

        #expect(step1 == .needsCode(.trustedDevice))
        let paths = net.requests.map(\.url.path)
        #expect(paths == ["/grandslam/GsService2/lookup", "/grandslam/GsService2", "/grandslam/GsService2", "/auth/verify/trusteddevice"])
        let r = try #require(net.requests.last)
        #expect(r.method == "GET" && r.body.isEmpty && r.timeout == GrandSlamClient.requestTimeout)
        #expect(r.headers["X-Apple-Identity-Token"] == Data("000123-08-abcdef:IDMS-TOKEN".utf8).base64EncodedString())
        #expect(r.headers["Accept"] == "application/x-buddyml" && r.headers["Content-Type"] == "application/x-plist")
        #expect(r.headers["X-Apple-App-Info"] == AppleIDClientIdentity.xcodeAppToken && r.headers["X-Xcode-Version"] == AppleIDClientIdentity.xcodeVersion)
        let device = try await FixedAnisette().deviceInfo()
        #expect(r.headers["User-Agent"] == device.userAgent && r.headers["X-MMe-Client-Info"] == device.clientInfo && r.headers["X-Mme-Device-Id"] == "DEVICE-ID")
        // Exactly xtool's set for its two-factor requests (GrandSlamTwoFactorRequest, GrandSlamClient.send
        // and AnisetteData.dictionary at a6373094), nothing more and nothing less.
        #expect(Set(r.headers.fields.keys) == Self.twoFactorHeaders)
    }

    /// The old code asked the devices only for the exact mode name: an answer
    /// with no "url", or a URL, sent nothing, and no device ever showed a code.
    @Test(arguments: [nil, "https://gsa.apple.com/auth/verify/trusteddevice", "somethingNew"])
    func anySecondFactorAsksTheDevices(_ url: String?) async throws {
        let (_, gs, s) = Self.setup(url == nil ? .alreadySent : .trustedDevice)
        gs.modeURL = url
        let step2 = try await s.start()

        #expect(step2 == .needsCode(.trustedDevice))
        #expect(gs.codesRequested == ["trusted"])
    }

    @Test func modeNames() {
        let e = GrandSlamEndpoints(gsService: "", secondaryAuth: "https://gsa.apple.com/auth", trustedDeviceSecondaryAuth: "https://gsa.apple.com/auth/verify/trusteddevice",
                                   validateCode: "", midStartProvisioning: "", midFinishProvisioning: "")
        #expect(AppleIDSignIn.secondFactorMode("trustedDeviceSecondaryAuth", endpoints: nil) == .trustedDevice)
        #expect(AppleIDSignIn.secondFactorMode("secondaryAuth", endpoints: nil) == .textMessage)
        #expect(AppleIDSignIn.secondFactorMode("https://gsa.apple.com/auth", endpoints: e) == .textMessage)
        #expect(AppleIDSignIn.secondFactorMode("repair", endpoints: nil) == .repair)
        #expect(AppleIDSignIn.secondFactorMode(nil, endpoints: e) == .unknown)
        #expect(AppleIDSignIn.describe("https://gsa.apple.com/auth/verify/trusteddevice?x=1") == "gsa.apple.com/auth/verify/trusteddevice")
    }

    /// A refused device request is said on the code step (Apple's reason), and a
    /// code generated on a device still signs in.
    @Test func refusedDeviceCodeIsSaid() async throws {
        let (_, gs, s) = Self.setup()
        gs.trustedDeviceAnswer = (403, Self.xmluiRefusal)
        let step3 = try await s.start()

        #expect(step3 == .needsCode(.notSent("Apple answered 403: Could not connect to iCloud")))
        guard case .signedIn = try await s.submit(code: "123456") else { Issue.record("not signed in"); return }
        // A Status error in a 200 is a refusal too.
        let (_, gs2, s2) = Self.setup()
        gs2.trustedDeviceAnswer = (200, FakeNetwork.plist(["Status": ["ec": -80046, "em": "This action cannot be completed at this time."]]))
        let step4 = try await s2.start()

        #expect(step4 == .needsCode(.notSent("This action cannot be completed at this time. (-80046)")))
        #expect(AppleIDSignInPage.codePrompt(.notSent("Apple answered 403")).hasPrefix("Apple didn't send a code to your other devices (Apple answered 403). "))
        // Spec §2: a code *from* a trusted device, without claiming one was sent.
        for delivery in [AppleIDCodeDelivery.trustedDevice, .alreadySent] {
            #expect(AppleIDSignInPage.codePrompt(delivery) == "Enter the verification code from a device signed in to this Apple Account.")
        }
        #expect(AppleIDSignInPage.codePrompt(.textMessage) == "Enter the verification code sent to your trusted phone number.")
    }

    /// The trusted numbers are listed first (`GET /auth`); the text and the code check use the listed ID.
    @Test func textMessageListsTheNumbersFirst() async throws {
        let (net, gs, s) = Self.setup()
        gs.phoneIDs = [3]
        _ = try await s.start()
        let step5 = try await s.sendTextMessage()

        #expect(step5 == .needsCode(.textMessage))
        #expect(gs.codesRequested == ["trusted", "list", "sms"] && gs.textedID == 3)
        let list = try #require(net.requests.first { $0.url.path == "/auth" })
        #expect(list.method == "GET" && list.headers["X-Apple-Identity-Token"] != nil && list.headers["Content-Type"] == "application/json")
        let put = try #require(net.requests.first { $0.url.path == "/auth/verify/phone" })
        #expect(put.headers["Accept"] == "application/json" && put.url.absoluteString == "https://gsa.apple.com/auth/verify/phone")
        #expect(String(decoding: put.body, as: UTF8.self) == #"{"mode":"sms","phoneNumber":{"id":3}}"#)
        guard case .signedIn = try await s.submit(code: "123456") else { Issue.record("not signed in"); return }
        let check = try #require(net.requests.first { $0.url.path == "/auth/verify/phone/securitycode" })
        #expect(check.method == "POST")
    }

    /// No list (an error), then a 412 naming the account's number: asked once more with it, not again.
    @Test func a412IsFollowedOnce() async throws {
        let (net, gs, s) = Self.setup()
        gs.phoneIDs = [2]
        gs.listStatus = 500
        _ = try await s.start()
        let step6 = try await s.sendTextMessage()

        #expect(step6 == .needsCode(.textMessage))
        #expect(gs.codesRequested == ["trusted", "list", "sms", "sms"] && gs.textedID == 2)
        #expect(net.requests.filter { $0.url.path == "/auth/verify/phone" }.count == 2)
    }

    /// A refused text message (403) keeps the sign-in open with Apple's reason; a code from a device still works.
    @Test func refusedTextKeepsTheSignInOpen() async throws {
        let (net, gs, s) = Self.setup()
        gs.textRefusal = (403, Self.xmluiRefusal)
        _ = try await s.start()
        await #expect(throws: GrandSlamError.notAccepted("Apple didn't send a text message (Apple answered 403: Could not connect to iCloud).\n"
                                                         + AppleIDErrorText.twoFactorRefusedHint)) {
            try await s.sendTextMessage()
        }
        let held = await s.holdsPassword
        #expect(held)
        #expect(net.requests.filter { $0.url.path == "/auth/verify/phone" }.count == 1)
        guard case .signedIn = try await s.submit(code: "123456") else { Issue.record("not signed in"); return }
    }

    /// After the code: one password exchange, no retry; a 503 ends the sign-in at once.
    @Test func afterTheCodeOneTry() async throws {
        let (net, gs, s) = Self.setup()
        gs.afterCodeStatus = 503
        _ = try await s.start()
        let before = net.requests.count
        do {
            _ = try await s.submit(code: "123456")
            Issue.record("signed in through a 503")
        } catch let e as AppleIDNetworkError {
            #expect(e == .http(status: 503, url: "https://gsa.apple.com/grandslam/GsService2"))
            #expect(AppleIDErrorText.message(for: e) == "Apple's server answered 503 (busy or refused). Try again later.")
        }
        let after = net.requests.dropFirst(before).map(\.url.path)
        #expect(after == ["/grandslam/GsService2/validate", "/grandslam/GsService2"])
        #expect(net.requests.allSatisfy { $0.timeout == GrandSlamClient.requestTimeout })
        let held = await s.holdsPassword
        #expect(!held)
    }

    /// Validation refusals: -21669 and 400 are a wrong code; a 403 is Apple's reason; a 5xx an HTTP error.
    @Test func codeAnswers() throws {
        func answer(_ status: Int, _ body: Data = Data()) -> (Data, HTTPURLResponse) {
            (body, HTTPURLResponse(url: URL(string: "https://gsa.apple.com/grandslam/GsService2/validate")!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let wrong = answer(200, FakeNetwork.plist(["Status": ["ec": -21669, "em": "Incorrect"]]))
        #expect(throws: GrandSlamError.incorrectCode) { try AppleIDSignIn.checkCodeAnswer(wrong.0, wrong.1) }
        let r400 = answer(400, FakeNetwork.json(["service_errors": [["code": "-21669", "message": "Incorrect verification code."]]]))
        #expect(throws: GrandSlamError.incorrectCode) { try AppleIDSignIn.checkCodeAnswer(r400.0, r400.1) }
        let r403 = answer(403, Self.xmluiRefusal)
        #expect(throws: GrandSlamError.notAccepted("Apple answered 403: Could not connect to iCloud")) { try AppleIDSignIn.checkCodeAnswer(r403.0, r403.1) }
        let r503 = answer(503)
        #expect(throws: AppleIDNetworkError.self) { try AppleIDSignIn.checkCodeAnswer(r503.0, r503.1) }
        let ok = answer(200, FakeNetwork.plist(["Status": ["ec": 0]]))
        try AppleIDSignIn.checkCodeAnswer(ok.0, ok.1)
    }

    @Test func answerReading() {
        #expect(AppleAnswer.alert(Self.xmluiRefusal) == "Could not connect to iCloud")
        let titled = Data(#"<xmlui action="showModal"><alert title="No Trusted Phone Numbers" message="You do not have any trusted phone numbers &amp; more."><button/></alert></xmlui>"#.utf8)
        #expect(AppleAnswer.alert(titled) == "You do not have any trusted phone numbers & more.")
        #expect(AppleAnswer.phoneNumberIDs(FakeNetwork.json(["trustedPhoneNumbers": [["id": 4, "pushMode": "voice"], ["id": 2, "pushMode": "sms"]]])) == [2, 4])
        #expect(AppleAnswer.phoneNumberIDs(FakeNetwork.json(["phoneNumberVerification": ["trustedPhoneNumbers": [["id": "7"]]]])) == [7])
        #expect(AppleAnswer.phoneNumberIDs(Data("not json".utf8)).isEmpty)
    }
}

/// The provisioning state is read from its store once per sign-in (on Linux each read can start `secret-tool`).
@Suite struct AnisetteStateReadsTests {
    final class CountingState: AnisetteStateStore, @unchecked Sendable {
        let base = MemoryAnisetteState()
        let lock = NSLock()
        var loads = 0
        var saves = 0
        func load() -> AnisetteProvisioning? { lock.withLock { loads += 1 }; return base.load() }
        func save(_ state: AnisetteProvisioning?) { lock.withLock { saves += 1 }; base.save(state) }
    }

    @Test func readOncePerSignIn() async throws {
        let net = FakeNetwork()
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .trustedDevice)
        net.grandSlam = gs
        net.anisetteServer = FakeAnisetteServer()
        let state = CountingState()
        let anisette = RemoteAnisetteProvider(server: URL(string: "https://anisette.test")!, transport: net, sockets: net, state: state)
        let s = AppleIDSignIn(appleID: "dev@example.com", password: "correct horse", client: GrandSlamClient(transport: net, anisette: anisette))
        _ = try await s.start()
        guard case .signedIn = try await s.submit(code: "123456") else { Issue.record("not signed in"); return }
        #expect(state.loads == 1 && state.saves == 2, "loads \(state.loads), saves \(state.saves)")
        // Every request to Apple carries the provisioned device; the one-time password is asked for each.
        let apple = net.requests.filter { $0.url.host == "gsa.apple.com" && !$0.url.path.contains("MidService") && !$0.url.path.hasSuffix("/lookup") }
        let headers = net.requests.filter { $0.url.path == "/v3/get_headers" }
        #expect(headers.count == apple.count && apple.count == 7)
    }
}

/// The sheet's short messages (the full error goes to the log).
@Suite struct AppleIDErrorTextTests {
    @Test func hostNotFound() {
        let url = URL(string: "https://ani-example.io/v3/client_info")!
        let e = URLError(.cannotFindHost, userInfo: [NSURLErrorFailingURLErrorKey: url, NSURLErrorFailingURLStringErrorKey: url.absoluteString])
        #expect(AppleIDErrorText.message(for: e) == "Can't find the server ani-example.io. Check the address.")
        let ns = NSError(domain: NSURLErrorDomain, code: -1003, userInfo: [NSURLErrorFailingURLStringErrorKey: url.absoluteString])
        #expect(AppleIDErrorText.message(for: ns) == "Can't find the server ani-example.io. Check the address.")
        #expect(!AppleIDErrorText.message(for: NSError(domain: "Other", code: 7, userInfo: [NSLocalizedDescriptionKey: "Something"])).contains("Error Domain="))
        #expect(AppleIDErrorText.message(for: URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: url])) == "ani-example.io didn't answer in time. Try again.")
        #expect(AppleIDErrorText.message(for: URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "http://127.0.0.1:6969/v3/client_info")!]))
                == "Can't connect to 127.0.0.1. Check that the server is running and the address is right.")
    }

    @Test func statuses() {
        #expect(AppleIDErrorText.message(for: AppleIDNetworkError.http(status: 503, url: "https://gsa.apple.com/grandslam/GsService2"))
                == "Apple's server answered 503 (busy or refused). Try again later.")
        #expect(AppleIDErrorText.message(for: AppleIDNetworkError.http(status: 403, url: "https://gsa.apple.com/auth/verify/phone"))
                == "Apple's server refused the request (403).")
        #expect(AppleIDErrorText.message(for: AppleIDNetworkError.http(status: 500, url: "https://ani-example.io/v3/get_headers")) == "ani-example.io answered 500.")
    }

    @Test func curlTexts() {
        #expect(AppleIDErrorText.message(for: AppleTrustError.request("gsa.apple.com: Could not resolve host: gsa.apple.com"))
                == "Can't find the server gsa.apple.com. Check the address.")
        #expect(AppleIDErrorText.message(for: AppleTrustError.request("gsa.apple.com: Operation timed out after 30001 milliseconds with 0 bytes received"))
                == "gsa.apple.com didn't answer in time. Try again.")
    }

    /// -29003: one more line, a different server.
    @Test func environmentMismatch() {
        let e = AnisetteError.provisioning("gsa.apple.com answered 401 (-29003: This action could not be completed due to possible environment mismatch.)")
        let text = AppleIDErrorText.message(for: e)
        #expect(text == e.description + "\nApple refused the anisette server's device data. Try a different anisette server.")
        #expect(!AppleIDErrorText.message(for: AnisetteError.provisioning("gsa.apple.com answered 401")).contains("different"))
    }
}

/// The sign-in log: each request's method, host, path, status and time; never a secret.
@Suite struct AppleIDLogTests {
    final class Lines: @unchecked Sendable {
        let lock = NSLock()
        var all: [String] = []
        func add(_ s: String) { lock.withLock { all.append(s) } }
    }

    @Test func requestsAreLoggedWithoutSecrets() async throws {
        let lines = Lines()
        let net = FakeNetwork()
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .trustedDevice)
        gs.trustedDeviceAnswer = (403, AppleIDSecondFactorTests.xmluiRefusal)
        gs.afterCodeStatus = 503
        net.grandSlam = gs
        let s = AppleIDSignIn(appleID: "dev@example.com", password: "correct horse",
                              client: GrandSlamClient(transport: LoggedAppleIDTransport(base: net), anisette: FixedAnisette()))
        try await AppleIDLog.$capture.withValue({ lines.add($0) }) {
            _ = try await s.start()
            _ = try? await s.submit(code: "123456")
        }
        let text = lines.all.joined(separator: "\n")
        #expect(text.contains("ycode appleid: POST gsa.apple.com/grandslam/GsService2 (init) → 200, Status ec 0 in "))
        #expect(text.contains("second factor required (409, url trustedDeviceSecondaryAuth, mode trustedDevice)"))
        #expect(text.contains("GET gsa.apple.com/auth/verify/trusteddevice → 403, \"Could not connect to iCloud\" in "))
        #expect(text.contains("POST gsa.apple.com/grandslam/GsService2 (init) → 503 in "))
        for secret in ["correct horse", "123456", "IDMS-TOKEN", "T1RQ", "TUlE", "DEVICE-ID", Data("000123-08-abcdef:IDMS-TOKEN".utf8).base64EncodedString(), "cookie"] {
            #expect(!text.contains(secret), "the log shows \(secret)")
        }
    }

    @Test func offInTestsUnlessAsked() {
        #expect(AppleIDLog.defaultSink([:]) == nil)
        #expect(AppleIDLog.defaultSink(["YCODE_APPLEID_LOG": "0"]) == nil)
        #expect(AppleIDLog.defaultSink(["YCODE_APPLEID_LOG": "1"]) != nil)
    }
}

/// The sheet model: a refused text keeps the code step; a 503 after the code is a short message.
@MainActor @Suite(.serialized) struct AppleIDSignInModelF15Tests {
    static func model() -> (AppleIDSignInModel, FakeGrandSlam, URL) {
        let dir = AppleIDProvisioningTests.scratch()
        let net = FakeNetwork()
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .trustedDevice)
        net.grandSlam = gs
        net.anisetteServer = FakeAnisetteServer()
        net.developer = FakeDeveloperServices()
        let m = AppleIDSignInModel(accounts: AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: net))
        m.chooseKind()
        m.appleID = "dev@example.com"
        m.password = "correct horse"
        m.serverAddress = "https://anisette.test"
        m.serverAcknowledged = true
        return (m, gs, dir)
    }

    @Test func refusedTextStaysOnTheCode() async throws {
        let (m, gs, dir) = Self.model()
        defer { try? FileManager.default.removeItem(at: dir) }
        gs.textRefusal = (403, AppleIDSecondFactorTests.xmluiRefusal)
        await m.signIn()
        #expect(m.stage == .code(.trustedDevice))
        await m.sendTextMessage()
        #expect(m.stage == .code(.trustedDevice)
                && m.problem == "Apple didn't send a text message (Apple answered 403: Could not connect to iCloud).\n" + AppleIDErrorText.twoFactorRefusedHint
                    + "\n" + AppleIDSignInPage.recommendedServerSuggestion)
        m.code = "123456"
        await m.submitCode()
        #expect(m.stage == .finished("dev@example.com"))
    }

    @Test func a503AfterTheCodeIsShort() async throws {
        let (m, gs, dir) = Self.model()
        defer { try? FileManager.default.removeItem(at: dir) }
        gs.afterCodeStatus = 503
        let lines = AppleIDLogTests.Lines()
        await AppleIDLog.$capture.withValue({ lines.add($0) }) {
            await m.signIn()
            m.code = "123456"
            await m.submitCode()
        }
        #expect(m.stage == .credentials && m.problem == "Apple's server answered 503 (busy or refused). Try again later.")
        // The last line is the short message; the request's own line has the URL and status.
        #expect(lines.all.last == "ycode appleid: sign-in failed: Apple's server answered 503 (busy or refused). Try again later.")
        #expect(!lines.all.contains { $0.contains("sign-in failed") && $0.contains("https://") })
    }

    /// Spec §2: text a server controls (Apple's em, an anisette server's error message, a
    /// WebSocket close reason) never brings a code, token or anisette value into the sign-in
    /// log or the anisette check; Apple's error codes and HTTP statuses stay.
    @Test func reflectedSecretsAreRedacted() async throws {
        let secrets = ["482913", "9f86d081884c7d65", "AAAABQAAABAxNzEwNjE3Ng=="]
        let reflected = "code \(secrets[0]) token \(secrets[1]) md \(secrets[2])"
        let refusal = FakeNetwork.plist(["Response": ["Status": ["ec": -29003, "em": "Refused: " + reflected]]])
        let anisette: [(FakeAnisetteServer) -> Void] = [{ $0.sessionError = reflected }, { $0.closeReason = reflected }]
        var logs: [String] = []
        var checks: [String] = []
        for index in 0..<4 {
            let (m, gs, dir) = Self.model()
            defer { try? FileManager.default.removeItem(at: dir) }
            let net = try #require(m.accounts.transport as? FakeNetwork)
            switch index {
            case 0: net.provisioningRefusal = (401, refusal)
            case 1, 2: anisette[index - 1](net.anisetteServer!)
            default: gs.afterCodeStatus = 503
            }
            let lines = AppleIDLogTests.Lines()
            await AppleIDLog.$capture.withValue({ lines.add($0) }) {
                await m.signIn()
                m.code = "123456"
                await m.submitCode()
            }
            #expect(m.stage == .credentials && lines.all.last?.contains("sign-in failed: ") == true, "\(lines.all)")
            logs.append(lines.all.joined(separator: "\n"))
            if index < 3 {
                let server = try #require(net.anisetteServer)
                server.lock.withLock { server.messages = [] } // a new provisioning session
                let report = await AnisetteCheck.run(server: URL(string: "https://anisette.test")!, network: net, state: MemoryAnisetteState(),
                                                     saved: false, stateNote: "memory", verbose: true)
                checks.append(AnisetteCheck.text(report).joined(separator: "\n"))
            }
        }
        for text in logs + checks {
            for secret in secrets { #expect(!text.contains(secret), "\(text)") }
        }
        #expect(logs[0].contains("Status ec -29003") && logs[0].contains("sign-in failed: Provisioning with the anisette server failed: gsa.apple.com answered 401 (-29003: Refused: code <redacted>"))
        #expect(checks[0].contains("Status ec -29003") && checks[0].contains("answered 401 (-29003: Refused: code <redacted> token <redacted> md <redacted>)"))
        #expect(logs[1].contains("the server answered ProvisioningError: code <redacted> token <redacted> md <redacted>"))
        #expect(checks[2].contains("closed the WebSocket (1011): code <redacted>"))
        #expect(logs[3].contains(" → 503 in ") && logs[3].hasSuffix("sign-in failed: Apple's server answered 503 (busy or refused). Try again later."))
    }
}

/// B7-F15 owner decisions: the macOS-based server in the field, a warning for known
/// Android-based servers, and the suggestion after the failures they cause.
@MainActor @Suite(.serialized) struct AnisetteServerChoiceTests {
    func model(_ dir: URL, _ gs: FakeGrandSlam? = nil, server: String = "https://anisette.test", net: FakeNetwork = FakeNetwork()) -> AppleIDSignInModel {
        net.grandSlam = gs
        net.anisetteServer = FakeAnisetteServer()
        net.developer = FakeDeveloperServices()
        let m = AppleIDSignInModel(accounts: AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: net))
        m.chooseKind()
        m.appleID = "dev@example.com"
        m.password = "correct horse"
        m.serverAddress = server
        m.serverAcknowledged = true
        return m
    }

    /// Spec §4: a fresh sheet starts with the self-run server's local address, unticked;
    /// mac-ani stays the suggestion.
    @Test func aFreshSheetStartsWithTheLocalServerUnticked() {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = AppleIDSignInModel(accounts: AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: FakeNetwork()))
        #expect(AnisetteServers.defaultAddress == "http://127.0.0.1:6971")
        #expect(AnisetteServers.recommended == "https://mac-ani.jkcoxson.com" && AnisetteServers.recommendedHost == "mac-ani.jkcoxson.com")
        #expect(m.serverAddress == "http://127.0.0.1:6971" && !m.serverAcknowledged && m.serverWarning == nil)
        #expect(m.canSuggestServer, "the local default is not the suggested server")
        m.appleID = "dev@example.com"
        m.password = "pw"
        #expect(!m.canSignIn && m.credentialsProblem?.contains("third party") == true, "nothing is sent until the box is ticked")
        #expect(AppleIDSignInPage.serverDisclosure.contains("run by a third party"))
        // A server chosen earlier stays.
        let accounts = AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: FakeNetwork())
        try? accounts.setAnisetteServer(AnisetteServerSetting(address: "https://anisette.example.com", acknowledged: true))
        let earlier = AppleIDSignInModel(accounts: accounts)
        #expect(earlier.serverAddress == "https://anisette.example.com")
    }

    /// Spec §4: a new sheet starts unticked even when the saved server was acknowledged.
    @Test func aNewSheetStartsUntickedForASavedServer() throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let accounts = AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: FakeNetwork())
        try accounts.setAnisetteServer(AnisetteServerSetting(address: "https://anisette.example.com", acknowledged: true))
        #expect(accounts.anisetteServer?.acknowledged == true)
        let m = AppleIDSignInModel(accounts: accounts)
        #expect(m.serverAddress == "https://anisette.example.com" && !m.serverAcknowledged)
        m.appleID = "dev@example.com"
        m.password = "pw"
        #expect(!m.canSignIn && m.credentialsProblem?.contains("third party") == true)
    }

    /// Spec §4: editing the Server address clears the acknowledgement until it is ticked again.
    @Test func editingTheServerClearsTheAcknowledgement() {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = model(dir)
        #expect(m.serverAcknowledged && m.canSignIn)
        m.serverAddress = "https://anisette.test"
        #expect(m.serverAcknowledged, "the same address again is not an edit")
        m.serverAddress = "https://anisette.test/"
        #expect(!m.serverAcknowledged && !m.canSignIn)
        m.serverAcknowledged = true
        #expect(m.canSignIn)
    }

    @Test func aKnownAndroidServerIsWarnedAboutNotBlocked() {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = model(dir, server: "https://ani.sidestore.io")
        #expect(m.serverWarning == AppleIDSignInPage.serverWarning)
        #expect(m.serverWarning?.contains("mac-ani.jkcoxson.com") == true)
        #expect(m.serverWarning?.contains("which have been associated with refused two-factor steps.") == true)
        #expect(m.canSignIn, "a warning, never a block")
        for typed in ["ani.sidestore.io", "HTTPS://Ani.SideStore.io/", "https://ani.stikstore.app/v3", "anisette.wedotstud.io:443"] {
            m.serverAddress = typed
            #expect(m.serverWarning != nil, "\(typed)")
        }
        for typed in ["https://mac-ani.jkcoxson.com", "https://new.ani.sidestore.io", "http://127.0.0.1:6969", "", "https://sidestore.io"] {
            m.serverAddress = typed
            #expect(m.serverWarning == nil, "\(typed)")
        }
        #expect(AnisetteServers.androidHosts.count == 8)
    }

    func expectSuggestion(_ m: AppleIDSignInModel, _ stage: AppleIDSignInModel.Stage, _ comment: Comment) {
        #expect(m.stage == stage, comment)
        #expect(m.suggestsRecommendedServer, comment)
        #expect(m.problem?.hasSuffix("\n" + AppleIDSignInPage.recommendedServerSuggestion) == true, comment)
        // One click fills the field with the macOS-based server, its box unticked again.
        m.useRecommendedServer()
        #expect(m.stage == .credentials && m.serverAddress == AnisetteServers.recommended && !m.serverAcknowledged, comment)
        #expect(m.problem == nil && !m.suggestsRecommendedServer, comment)
    }

    @Test func afterASecond409() async {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .trustedDevice)
        gs.asksAgainAfterCode = true
        let m = model(dir, gs)
        await m.signIn()
        m.code = "123456"
        await m.submitCode()
        #expect(m.problem?.hasPrefix("Apple accepted the code, then asked for two-factor authentication again.\n"
            + "The anisette device profile or saved state may be incompatible. "
            + "A freshly provisioned server with a current macOS client profile may help.") == true)
        expectSuggestion(m, .credentials, "a second 409")
    }

    @Test func afterARefusedTextMessage() async {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .trustedDevice)
        gs.textRefusal = (403, AppleIDSecondFactorTests.xmluiRefusal)
        let m = model(dir, gs)
        await m.signIn()
        #expect(m.stage == .code(.trustedDevice) && !m.suggestsRecommendedServer)
        await m.sendTextMessage()
        expectSuggestion(m, .code(.trustedDevice), "a text message refused with 403")
    }

    @Test func afterARefusedAutomaticTextMessage() async {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .textMessage)
        gs.textRefusal = (403, AppleIDSecondFactorTests.xmluiRefusal)
        let m = model(dir, gs)
        await m.signIn()
        #expect(m.problem?.hasPrefix(AppleIDSignInPage.textRefusedNote) == true)
        expectSuggestion(m, .code(.trustedDevice), "Apple asked for a text message and refused it with 403")
    }

    /// Spec §2, §4: a failure pointing to the server suggests mac-ani while the field holds
    /// the local default (the fake answers for 127.0.0.1; nothing leaves the process).
    @Test func aSecond409WithTheLocalDefaultSuggestsMacAni() async {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .trustedDevice)
        gs.asksAgainAfterCode = true
        let net = FakeNetwork()
        net.grandSlam = gs
        net.anisetteServer = FakeAnisetteServer()
        net.developer = FakeDeveloperServices()
        net.anisetteHost = "127.0.0.1"
        let m = AppleIDSignInModel(accounts: AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: net))
        m.chooseKind()
        #expect(m.serverAddress == AnisetteServers.defaultAddress)
        m.appleID = "dev@example.com"
        m.password = "correct horse"
        m.serverAcknowledged = true
        await m.signIn()
        #expect(net.requests.contains { $0.url.absoluteString.hasPrefix("http://127.0.0.1:6971/") })
        m.code = "123456"
        await m.submitCode()
        #expect(m.problem?.hasPrefix(GrandSlamError.stillNeedsSecondFactor("").description + "\n" + AppleIDErrorText.twoFactorRefusedHint) == true)
        expectSuggestion(m, .credentials, "a second 409 with the local default selected")
    }

    /// Spec §2: with the suggested server already selected, the refused text still shows
    /// the note and its possible cause, but no suggestion and no button.
    @Test func aRefusedAutomaticTextWithTheSuggestedServerSelected() async {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .textMessage)
        gs.textRefusal = (403, AppleIDSecondFactorTests.xmluiRefusal)
        // The fake answers for the suggested server's host; nothing goes to the network.
        let net = FakeNetwork()
        net.anisetteHost = AnisetteServers.recommendedHost
        let m = model(dir, gs, server: AnisetteServers.recommended, net: net)
        await m.signIn()
        #expect(m.stage == .code(.trustedDevice))
        #expect(m.problem == AppleIDSignInPage.textRefusedNote + "\n" + AppleIDErrorText.twoFactorRefusedHint)
        #expect(!m.suggestsRecommendedServer)
    }

    /// Apple refuses the anisette server's provisioning with -29003 (the owner's local
    /// Docker server, 2026-12-14), through the whole sign-in.
    @Test func after29003() async {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let net = FakeNetwork()
        net.provisioningRefusal = (401, FakeNetwork.plist(["Response": ["Status": ["ec": -29003,
            "em": "This action could not be completed due to possible environment mismatch."]]]))
        let m = model(dir, FakeGrandSlam(appleID: "dev@example.com", password: "correct horse"), net: net)
        await m.signIn()
        #expect(m.problem?.contains("-29003") == true && m.problem?.contains(AppleIDErrorText.environmentMismatchHint) == true)
        #expect(!net.requests.contains { $0.url.path == "/grandslam/GsService2" }, "no password exchange without provisioning")
        expectSuggestion(m, .credentials, "-29003")
    }

    /// xtool #378's error after the code, from the same cause.
    @Test func afterMinus80046() {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = model(dir)
        m.fail(GrandSlamError.refused(code: -80046, message: "This action cannot be completed at this time."))
        expectSuggestion(m, .credentials, "-80046")
    }

    /// The numbers list (`GET /auth`) refused with 403 and the text then not sent.
    @Test func afterARefusedNumbersList() async {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .trustedDevice)
        gs.listStatus = 403
        gs.textRefusal = (400, Data())
        let m = model(dir, gs)
        await m.signIn()
        await m.sendTextMessage()
        #expect(m.problem?.contains(AppleIDErrorText.twoFactorRefusedHint) == true)
        expectSuggestion(m, .code(.trustedDevice), "the numbers list refused with 403")
    }

    /// Not suggested when the field already holds it, nor after unrelated failures.
    @Test func notSuggestedOtherwise() async {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = model(dir, server: AnisetteServers.recommended)
        m.fail(GrandSlamError.stillNeedsSecondFactor("trustedDeviceSecondaryAuth"))
        #expect(!m.suggestsRecommendedServer && m.problem?.contains(AppleIDSignInPage.recommendedServerSuggestion) == false)
        let other = model(dir)
        other.fail(AppleIDNetworkError.http(status: 503, url: "https://gsa.apple.com/grandslam/GsService2"))
        #expect(!other.suggestsRecommendedServer && other.problem == "Apple's server answered 503 (busy or refused). Try again later.")
        other.fail(GrandSlamError.incorrectCode)
        #expect(!other.suggestsRecommendedServer)
        // A text message refused for another reason (not 403): no suggestion.
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .trustedDevice)
        gs.textRefusal = (429, Data())
        let texting = model(dir, gs)
        await texting.signIn()
        await texting.sendTextMessage()
        #expect(texting.stage == .code(.trustedDevice) && texting.problem != nil && !texting.suggestsRecommendedServer)
    }
}
