import Foundation
import Testing
@testable import YcodeAppleID

@Suite struct AppleLocaleTests {
    @Test func parsesPOSIXLocaleNames() {
        let cases: [(String, String, String)] = [
            ("en_US.UTF-8", "en", "US"), ("de_DE@euro", "de", "DE"), ("fr-CA", "fr", "CA"), ("en_GB.ISO-8859-1", "en", "GB"),
            ("en_US@rg=gbzzzz", "en", "US"), ("pt_BR.utf8", "pt", "BR"),
            // Foundation on Linux says "001" (the world); C and POSIX name no region: Accept-Language's en_US.
            ("en_001", "en", "US"), ("C", "en", "US"), ("C.UTF-8", "en", "US"), ("POSIX", "en", "US"), ("", "en", "US"), ("en", "en", "US"),
        ]
        for (text, language, region) in cases {
            let p = AppleLocale.parse(text)
            #expect(p.language == language && p.region == region, "\(text) → \(p)")
        }
    }

    #if os(Linux)
    @Test func readsLCAllThenLCMessagesThenLang() {
        #expect(AppleLocale.source(environment: ["LANG": "en_US.UTF-8"]) == "en_US.UTF-8")
        #expect(AppleLocale.source(environment: ["LANG": "en_US.UTF-8", "LC_MESSAGES": "de_DE.UTF-8"]) == "de_DE.UTF-8")
        #expect(AppleLocale.source(environment: ["LANG": "en_US.UTF-8", "LC_MESSAGES": "de_DE.UTF-8", "LC_ALL": "fr_FR.UTF-8"]) == "fr_FR.UTF-8")
        #expect(AppleLocale.source(environment: ["LC_ALL": "", "LANG": "en_GB.UTF-8"]) == "en_GB.UTF-8")
        #expect(AppleLocale.source(environment: [:]) == "")
    }
    #endif

    @Test func headersNeverCarryANumericRegion() {
        #expect(AppleLocale.region.count == 2 && AppleLocale.region.allSatisfy(\.isLetter))
        #expect(AppleLocale.identifier.contains("_") && !AppleLocale.identifier.contains("001"))
    }
}
