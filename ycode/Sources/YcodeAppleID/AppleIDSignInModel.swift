import Foundation
import Observation

/// Texts of the account sheets (`specs/ide/apple-account.md`), shared by
/// the macOS IDE (`YcodeUI`'s `AppleIDSignInSheet`) and the Linux IDE
/// (`ycode-ide`'s `AppleIDSignInSheet`).
public enum AppleIDSignInPage {
    // The kind chooser + shows first.
    public static let chooserTitle = "Choose the type of account to add:"
    public static let appleAccountKind = "Apple Account"
    public static let appleAccountKindDetail = "Sign in to use your teams for automatic signing."
    public static let apiKeyKind = "App Store Connect API Key"
    public static let apiKeyKindDetail = "Use a team's API key to download provisioning profiles."
    public static let continueTitle = "Continue"
    public static let cancelTitle = "Cancel"

    // Sign-in.
    public static let signInTitle = "Sign in with your Apple Account"
    public static let appleIDLabel = "Apple Account:"
    public static let appleIDPlaceholder = "Email or Phone Number"
    public static let passwordLabel = "Password:"
    public static let passwordPlaceholder = "Required"
    public static let signInButton = "Sign In"
    public static let passwordNote = "Ycode signs in to Apple's developer services as Xcode does. Your password is sent only to Apple, "
        + "as a cryptographic proof; Ycode never stores it."
    public static let riskNote = "Apple can change these private services or restrict accounts that use them outside Xcode. "
        + "Use a separate Apple Account for development."
    public static let useKeyInstead = "Use an API Key Instead…"

    // The anisette server (macOS and Linux).
    public static let serverHeading = "Anisette Server"
    public static let serverLabel = "Server:"
    public static let serverPlaceholder = "https://anisette.example.com"
    public static let serverDisclosure = "Apple's sign-in needs device data (anisette data) that only Apple's software computes. Ycode asks "
        + "a server you choose for it. The server is run by a third party, not by Apple or Ycode: it sees the device data of every request "
        + "Ycode sends to Apple for this account, and when. It never sees your password or the codes you type."
    public static let serverAcknowledgement = "I understand that this server is run by a third party and sees the device data of my requests."

    // Two-factor authentication.
    public static let codeTitle = "Two-Factor Authentication"
    public static func codePrompt(_ delivery: AppleIDCodeDelivery) -> String {
        switch delivery {
        case .trustedDevice, .alreadySent: "Enter the verification code sent to your other devices."
        case .textMessage: "Enter the verification code sent to your trusted phone number."
        }
    }
    public static let codePlaceholder = "6-digit code"
    public static let sendText = "Send Code by Text Message"
    public static let verifyTitle = "Continue"

    // Progress.
    public static let signingIn = "Signing in…"
    public static let verifying = "Verifying…"
    public static let readingTeams = "Reading your teams…"

    // The Accounts list and the details card.
    public static let rowTitle = "Apple Account"
    public static let teamsHeading = "Teams"
    public static let teamNameColumn = "Name"
    public static let teamRoleColumn = "Role"
    public static let noTeams = "No teams"
    public static let expired = "Session expired. Remove the account and sign in again."
    public static func storedIn(_ name: String) -> String { "The account's token is kept in \(name). The password is not stored." }
}

/// The account sheet's state on both IDEs: the kind chooser, the sign-in
/// fields, the code, progress and the reason something failed. The
/// password is handed to `AppleIDSignIn` and cleared from here at once.
@MainActor @Observable
public final class AppleIDSignInModel {
    public enum Kind: Equatable, Sendable { case appleAccount, apiKey }

    public enum Stage: Equatable, Sendable {
        case chooseKind
        case credentials
        case code(AppleIDCodeDelivery)
        case working(String)
        case finished(String)
    }

    public var stage: Stage = .chooseKind
    public var kind: Kind = .appleAccount
    public var appleID = ""
    public var password = ""
    public var code = ""
    public var serverAddress = ""
    public var serverAcknowledged = false
    public var problem: String?
    /// Set when a sign-in finished: the account now listed.
    public private(set) var account: AppleIDAccount?

    @ObservationIgnored public let accounts: AppleIDAccounts
    @ObservationIgnored var session: AppleIDSignIn?
    /// Called on the main actor after each change the sheet must draw (AppKit).
    @ObservationIgnored public var changed: () -> Void = {}

    public init(accounts: AppleIDAccounts) {
        self.accounts = accounts
        if let s = accounts.anisetteServer {
            serverAddress = s.address
            serverAcknowledged = s.acknowledged
        }
    }

    /// Whether this platform shows the anisette server fields.
    public var showsServer: Bool { AnisetteSetup.serverAllowed }

    /// Why sign-in cannot start here at all (macOS today), or nil.
    public var unavailableReason: String? { AnisetteSetup.serverAllowed ? nil : AnisetteSetup.unavailable }

    var serverSetting: AnisetteServerSetting? {
        guard showsServer else { return nil }
        return AnisetteServerSetting(address: serverAddress, acknowledged: serverAcknowledged)
    }

    /// Why the sign-in fields cannot be sent, or nil.
    public var credentialsProblem: String? {
        if let unavailableReason { return unavailableReason }
        if appleID.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter your Apple Account." }
        if password.isEmpty { return "Enter your password." }
        if let s = serverSetting, let p = s.problem { return p }
        return nil
    }

    public var canSignIn: Bool { credentialsProblem == nil }

    var isWorking: Bool { if case .working = stage { true } else { false } }

    func set(_ s: Stage, problem p: String? = nil) {
        stage = s
        problem = p
        changed()
    }

    /// Continue in the chooser: true when the Apple Account sign-in follows,
    /// false when the caller shows the App Store Connect key sheet.
    @discardableResult
    public func chooseKind() -> Bool {
        guard kind == .appleAccount else { return false }
        set(.credentials)
        return true
    }

    /// Sign In: saves the server setting, starts the exchange. The password
    /// field is emptied as soon as the exchange has it.
    public func signIn() async {
        guard !isWorking else { return }
        if let p = credentialsProblem {
            set(.credentials, problem: p)
            return
        }
        if let s = serverSetting {
            do { try accounts.setAnisetteServer(s) } catch {
                set(.credentials, problem: "Ycode could not save the anisette server (\(error))")
                return
            }
        }
        let s = accounts.signIn(appleID: appleID, password: password)
        password = ""
        session = s
        set(.working(AppleIDSignInPage.signingIn))
        await run { try await s.start() }
    }

    /// Continue on the code step.
    public func submitCode() async {
        guard let s = session, !isWorking else { return }
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else {
            problem = "Enter the 6-digit code."
            changed()
            return
        }
        let delivery: AppleIDCodeDelivery = if case .code(let d) = stage { d } else { .trustedDevice }
        set(.working(AppleIDSignInPage.verifying))
        do {
            try await finish(try await s.submit(code: digits))
        } catch GrandSlamError.incorrectCode {
            code = ""
            set(.code(delivery), problem: GrandSlamError.incorrectCode.description)
        } catch {
            fail(error)
        }
    }

    /// "Send Code by Text Message".
    public func sendTextMessage() async {
        guard let s = session, !isWorking else { return }
        set(.working(AppleIDSignInPage.signingIn))
        await run { try await s.sendTextMessage() }
    }

    /// Cancel: ends the sign-in and forgets everything typed.
    public func cancel() {
        if let s = session { Task { await s.cancel() } }
        session = nil
        password = ""
        code = ""
        set(.chooseKind)
    }

    func run(_ step: () async throws -> AppleIDSignIn.Step) async {
        do { try await finish(try await step()) } catch { fail(error) }
    }

    func finish(_ step: AppleIDSignIn.Step) async throws {
        switch step {
        case .needsCode(let d):
            code = ""
            set(.code(d))
        case .signedIn(let credentials):
            session = nil
            set(.working(AppleIDSignInPage.readingTeams))
            do {
                account = try await accounts.complete(credentials)
            } catch {
                // Signed in, but the teams could not be read: keep the account.
                account = accounts.account(credentials.appleID)
            }
            set(.finished(credentials.appleID))
        }
    }

    func fail(_ error: Error) {
        session = nil
        password = ""
        set(.credentials, problem: "\(error)")
    }
}
