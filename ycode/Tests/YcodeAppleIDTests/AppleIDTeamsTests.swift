import Foundation
import Testing
@testable import YcodeAppleID
import YcodeProvisioning

/// B7-F15-APPLEID3: listTeams answers of other shapes, the sign-in log's view of
/// them (names and types, never values), and `ycode appleid teams`.
@Suite(.serialized) struct AppleIDTeamsTests {
    /// Made-up values; none may appear in the log.
    static let companyName = "Example Company Ltd", companyID = "COMPANY0001"
    static let individualName = "Example Individual", individualID = "INDIVIDUAL01"
    static let freeNumericID = 4_242_424_242, oddStatus = "Example-Status-Value"

    /// An old company team (expired, paid program), the owner's individual paid team
    /// (no status), a free team with a numeric ID and nothing else, an entry without an
    /// ID and one that isn't a dictionary.
    static var mixedTeams: [Any] { [
        ["teamId": companyID, "name": companyName, "status": "expired", "type": "Company/Organization",
         "memberships": [["name": "Apple Developer Program", "platform": "ios", "status": "expired"]]],
        ["teamId": individualID, "name": individualName, "type": "Individual",
         "memberships": [["name": "Apple Developer Program", "platform": "ios"]]],
        ["teamId": freeNumericID, "status": oddStatus],
        ["name": "Example Nameless Entry", "status": "active"],
        "not a team",
    ] }

    static func client(answer: Data) -> DeveloperServicesClient {
        let (net, ds, c) = DeveloperServicesTests.client()
        _ = net
        ds.listTeamsAnswer = answer
        return c
    }

    static func capture(_ body: () async throws -> Void) async rethrows -> [String] {
        let lines = AppleIDLogTests.Lines()
        try await AppleIDLog.$capture.withValue({ lines.add($0) }) { try await body() }
        return lines.all
    }

    @Test func otherShapesAreKeptWithTheirStatus() async throws {
        let c = Self.client(answer: FakeNetwork.plist(["resultCode": 0, "teams": Self.mixedTeams]))
        var teams: [DeveloperTeam] = []
        let log = try await Self.capture { teams = try await c.teams() }
        #expect(teams.map(\.id) == [Self.companyID, Self.individualID, "\(Self.freeNumericID)"])
        #expect(teams.map(\.name) == [Self.companyName, Self.individualName, "\(Self.freeNumericID)"], "a missing name becomes the ID")
        #expect(teams.map(\.status) == ["expired", "", Self.oddStatus], "statuses as Apple sent them")
        // Paid or free comes from the program membership (xtool's isFree), never from the name or type.
        #expect(teams.map(\.isPersonal) == [false, false, true])
        #expect(AppleIDAccountProvider.teams(of: AppleIDAccount(appleID: "dev@example.com", teams: teams, expiry: Date()))
            .map(\.menuTitle) == [Self.companyName, Self.individualName, "\(Self.freeNumericID) (Personal Team)"])

        let text = log.joined(separator: "\n")
        #expect(text.contains("ycode appleid: listTeams answer: resultCode:Int, teams:Array(5)"))
        #expect(text.contains("listTeams entry 1 kept: status expired, 1 memberships, Apple Developer Program membership; "
            + "memberships:Array(1), name:String, status:String, teamId:String, type:String"))
        #expect(text.contains("listTeams entry 2 kept: status none, 1 memberships, Apple Developer Program membership"))
        #expect(text.contains("listTeams entry 3 kept: status String, 0 memberships, no Apple Developer Program membership; status:String, teamId:Int"))
        #expect(text.contains("listTeams entry 4 dropped (no team ID): name:String, status:String"))
        #expect(text.contains("listTeams entry 5 dropped: a String, not a dictionary"))
        #expect(text.contains("listTeams: 5 entries, 3 kept"))
        for value in [Self.companyName, Self.companyID, Self.individualName, Self.individualID, "\(Self.freeNumericID)", Self.oddStatus,
                      "Example Nameless Entry", "not a team", "Company/Organization", "Individual", "XCODE-TOKEN", "000123-08-abcdef"] {
            #expect(!text.contains(value), "\(value) is in the log")
        }
    }

    @Test func emptyAndMissingTeamsAreReported() async throws {
        // No teams array: an answer Ycode cannot read, not an empty list.
        let none = Self.client(answer: FakeNetwork.plist(["resultCode": 0, "teamList": [Any]()]))
        let log1 = await Self.capture {
            await #expect(throws: DeveloperServicesError.badAnswer("no teams")) { try await none.teams() }
        }
        #expect(log1.contains("ycode appleid: listTeams answer: resultCode:Int, teamList:Array(0)"))
        #expect(log1.contains("ycode appleid: listTeams answer has no teams array"))
        // An empty list is Apple's answer: no teams, said so.
        let empty = Self.client(answer: FakeNetwork.plist(["resultCode": 0, "teams": [Any]()]))
        var got: [DeveloperTeam] = [DeveloperTeam(id: "x", name: "x")]
        let log2 = try await Self.capture { got = try await empty.teams() }
        #expect(got.isEmpty && log2.contains("ycode appleid: listTeams: 0 entries, 0 kept"))
        // Entries, none readable: an error, not an empty list.
        let unreadable = Self.client(answer: FakeNetwork.plist(["resultCode": 0, "teams": [["name": "Example Nameless Entry"]]]))
        await #expect(throws: DeveloperServicesError.badAnswer("no readable team")) { try await unreadable.teams() }
        // Not a property list at all: its format and size, never its bytes.
        let xml = Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>teams</key><bogus>COMPANY0001</bogus></dict></plist>".utf8)
        let log3 = await Self.capture {
            await #expect(throws: DeveloperServicesError.badAnswer("listTeams")) { try await Self.client(answer: xml).teams() }
            await #expect(throws: DeveloperServicesError.badAnswer("listTeams")) { try await Self.client(answer: Data([0x1F, 0x8B, 8, 0, 1, 2])).teams() }
        }
        #expect(log3.contains { $0.hasPrefix("ycode appleid: listTeams answer is not a property list: XML, \(xml.count) bytes") })
        #expect(log3.contains { $0.hasPrefix("ycode appleid: listTeams answer is not a property list: gzip, 6 bytes") })
        #expect(!log3.joined().contains(Self.companyID))
    }

    /// `ycode appleid teams`: the stored token and saved server, teams saved and printed.
    @Test func teamsCommandRefreshesTheStoredAccount() async throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let net = FakeNetwork()
        net.anisetteServer = FakeAnisetteServer()
        net.grandSlam = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse")   // provisioning's lookup only
        let ds = FakeDeveloperServices()
        ds.listTeamsAnswer = FakeNetwork.plist(["resultCode": 0, "teams": Self.mixedTeams])
        net.developer = ds
        let accounts = AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: net)
        let cache = ProvisioningTeamCache(url: dir.appendingPathComponent("teams.json"))
        func run(_ args: [String]) async -> (Int32, [String], [String]) {
            var out: [String] = [], err: [String] = []
            let code = await AppleIDCLI.runAsync(["teams"] + args, accounts: { accounts }, network: net, teamCache: { cache },
                                                 out: { out.append($0) }, err: { err.append($0) })
            return (code, out, err)
        }
        let (noAccount, _, noAccountErr) = await run([])
        #expect(noAccount == 1 && noAccountErr.first?.contains("no Apple Account is signed in") == true)

        try accounts.setAnisetteServer(AnisetteServerSetting(address: "https://anisette.test", acknowledged: true))
        try accounts.add(DeveloperServicesTests.credentials, name: "Dana Developer")
        #expect(accounts.account("dev@example.com")?.teams.isEmpty == true)
        let (code, out, err) = await run(["--account", "Dev@Example.com"])
        #expect(code == 0 && err.isEmpty)
        #expect(out == ["3 teams", "\(Self.companyName)\t\(Self.companyID)\t(expired)", "\(Self.individualName)\t\(Self.individualID)",
                        "\(Self.freeNumericID) (Personal Team)\t\(Self.freeNumericID)\t(\(Self.oddStatus))"])
        #expect(accounts.account("dev@example.com")?.teams.count == 3, "saved to the account")
        #expect(cache.teams(account: "dev@example.com").map(\.id) == [Self.companyID, Self.individualID, "\(Self.freeNumericID)"],
                "saved to the Team pop-up's cache")
        #expect(net.requests.contains { $0.url.lastPathComponent == "listTeams.action" })
        #expect(!net.requests.contains { $0.url.path == "/grandslam/GsService2" }, "no new sign-in (no password exchange)")

        // Apple lists none: said plainly.
        ds.listTeamsAnswer = FakeNetwork.plist(["resultCode": 0, "teams": [Any]()])
        let (emptyCode, emptyOut, _) = await run([])
        #expect(emptyCode == 0 && emptyOut == ["0 teams: Apple's developer services listed no teams for this account."])
        let (usage, _, _) = await run(["--account"])
        #expect(usage == 64)
    }
}
