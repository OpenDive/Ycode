import Foundation

/// An `-exportOptionsPlist` read with the defaults `xcodebuild -help`
/// states (`DistributionValues`). See `specs/xcodebuild/archive.md` §4 and
/// `specs/ide/distribution.md`.
public struct ExportOptions: Equatable, Sendable {
    /// The method, deprecated names replaced (`app-store` → `app-store-connect`).
    public var method: String
    /// `export` or `upload`.
    public var destination: String
    /// `manual`, `automatic`, or nil (the archive's own style).
    public var signingStyle: String?
    public var signingCertificate: String?
    public var teamID: String?
    /// Bundle identifier (or path under `Products/`) → profile name or UUID.
    public var provisioningProfiles: [String: String]
    public var uploadSymbols: Bool
    public var stripSwiftSymbols: Bool
    public var manageAppVersionAndBuildNumber: Bool
    public var testFlightInternalTestingOnly: Bool
    public var generateAppStoreInformation: Bool
    /// `<none>`, `<thin-for-all-variants>` or a device model identifier.
    public var thinning: String
    /// The over-the-air manifest's URLs (`appURL`, `displayImageURL`, `fullSizeImageURL`).
    public var manifest: [String: String]?
    public var iCloudContainerEnvironment: String?
    public var distributionBundleIdentifier: String?
    /// The `method` as given, when it was a deprecated name.
    public var deprecatedMethod: String?
    public var embedOnDemandResourcesAssetPacksInBundle: Bool?
    public var onDemandResourcesAssetPacksBaseURL: String?

    typealias K = DistributionValues.Key

    public init(method: String = DistributionValues.defaultMethod, destination: String = "export", signingStyle: String? = nil,
                signingCertificate: String? = nil, teamID: String? = nil, provisioningProfiles: [String: String] = [:],
                uploadSymbols: Bool = DistributionValues.defaultUploadSymbols, stripSwiftSymbols: Bool = DistributionValues.defaultStripSwiftSymbols,
                manageAppVersionAndBuildNumber: Bool = DistributionValues.defaultManageVersionAndBuildNumber,
                testFlightInternalTestingOnly: Bool = false, generateAppStoreInformation: Bool = false,
                thinning: String = DistributionValues.thinningNone, manifest: [String: String]? = nil,
                iCloudContainerEnvironment: String? = nil, distributionBundleIdentifier: String? = nil) {
        self.method = DistributionValues.deprecatedMethods[method] ?? method
        if DistributionValues.deprecatedMethods[method] != nil { deprecatedMethod = method }
        self.destination = destination
        self.signingStyle = signingStyle
        self.signingCertificate = signingCertificate
        self.teamID = teamID
        self.provisioningProfiles = provisioningProfiles
        self.uploadSymbols = uploadSymbols
        self.stripSwiftSymbols = stripSwiftSymbols
        self.manageAppVersionAndBuildNumber = manageAppVersionAndBuildNumber
        self.testFlightInternalTestingOnly = testFlightInternalTestingOnly
        self.generateAppStoreInformation = generateAppStoreInformation
        self.thinning = thinning
        self.manifest = manifest
        self.iCloudContainerEnvironment = iCloudContainerEnvironment
        self.distributionBundleIdentifier = distributionBundleIdentifier
    }

    public init(propertyList d: [String: Any]) {
        func bool(_ k: String, _ def: Bool) -> Bool { (d[k] as? Bool) ?? (d[k] as? NSNumber)?.boolValue ?? def }
        func string(_ k: String) -> String? { (d[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        self.init(method: string(K.method) ?? DistributionValues.defaultMethod, destination: string(K.destination) ?? "export",
                  signingStyle: string(K.signingStyle), signingCertificate: string(K.signingCertificate), teamID: string(K.teamID),
                  provisioningProfiles: d[K.provisioningProfiles] as? [String: String] ?? [:],
                  uploadSymbols: bool(K.uploadSymbols, DistributionValues.defaultUploadSymbols),
                  stripSwiftSymbols: bool(K.stripSwiftSymbols, DistributionValues.defaultStripSwiftSymbols),
                  manageAppVersionAndBuildNumber: bool(K.manageAppVersionAndBuildNumber, DistributionValues.defaultManageVersionAndBuildNumber),
                  testFlightInternalTestingOnly: bool(K.testFlightInternalTestingOnly, false),
                  generateAppStoreInformation: bool(K.generateAppStoreInformation, false),
                  thinning: string(K.thinning) ?? DistributionValues.thinningNone, manifest: d[K.manifest] as? [String: String],
                  iCloudContainerEnvironment: string(K.iCloudContainerEnvironment), distributionBundleIdentifier: string(K.distributionBundleIdentifier))
        embedOnDemandResourcesAssetPacksInBundle = d[K.embedOnDemandResourcesAssetPacksInBundle] as? Bool
        onDemandResourcesAssetPacksBaseURL = string(K.onDemandResourcesAssetPacksBaseURL)
    }

    /// The keys whose values must have a type (`distribution.md` §5.1):
    /// a value of another type fails when the plist is read.
    static let types: [String: String] = [
        K.method: "String", K.destination: "String", K.teamID: "String", K.signingStyle: "String", K.signingCertificate: "String",
        K.installerSigningCertificate: "String", K.thinning: "String", K.iCloudContainerEnvironment: "String",
        K.onDemandResourcesAssetPacksBaseURL: "String", K.distributionBundleIdentifier: "String",
        K.uploadSymbols: "Bool", K.manageAppVersionAndBuildNumber: "Bool", K.testFlightInternalTestingOnly: "Bool",
        K.generateAppStoreInformation: "Bool", K.stripSwiftSymbols: "Bool", K.embedOnDemandResourcesAssetPacksInBundle: "Bool",
        K.provisioningProfiles: "Dictionary", K.manifest: "Dictionary",
    ]

    /// Reads the options strictly: a known key with a value of the wrong
    /// type is an error (`Couldn't load -exportOptionsPlist Failed to decode …`).
    /// Unknown keys are ignored.
    public static func decode(_ d: [String: Any]) throws(ExportError) -> ExportOptions {
        for key in d.keys.sorted() {
            guard let expected = types[key], let v = d[key] else { continue }
            let found = Self.typeName(v)
            if found.expected != expected {
                throw ExportError(DistributionValues.Message.wrongType(key, expected: expected, found: found.article), plain: true)
            }
        }
        return ExportOptions(propertyList: d)
    }

    static func typeName(_ v: Any) -> (expected: String, article: String) {
        if v is String { return ("String", "a string") }
        if let n = v as? NSNumber {
            #if canImport(Darwin)
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return ("Bool", "a bool") }
            #else
            if v is Bool { return ("Bool", "a bool") }
            #endif
            return ("Number", "a number")
        }
        if v is Bool { return ("Bool", "a bool") }
        if v is [String: Any] { return ("Dictionary", "a dictionary") }
        if v is [Any] { return ("Array", "an array") }
        if v is Date { return ("Date", "a date") }
        if v is Data { return ("Data", "data") }
        return ("?", "a value")
    }

    /// Reads an options file.
    public static func load(_ url: URL) throws -> ExportOptions {
        let data = try Data(contentsOf: url)
        guard let d = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        return ExportOptions(propertyList: d)
    }

    /// Whether the method sends the app to App Store Connect.
    public var isAppStore: Bool { method == "app-store-connect" }
    /// Whether the method signs for distribution (not development).
    public var isDistribution: Bool { method != "debugging" }

    /// The options as the export folder's `ExportOptions.plist` records
    /// them (`distribution.md` §5.2): per method, the keys in effect.
    /// `stripSwiftSymbols` echoes the given value only for an app that
    /// embeds Swift libraries (else YES); `iCloudContainerEnvironment` only
    /// for an app with the entitlement.
    public func echoed(team: String?, appHasSwiftLibraries: Bool = false, hasICloud: Bool = false) -> [String: Any] {
        var d: [String: Any] = [K.method: method, K.destination: destination, K.stripSwiftSymbols: appHasSwiftLibraries ? stripSwiftSymbols : true]
        if let signingStyle { d[K.signingStyle] = signingStyle }
        if let signingCertificate { d[K.signingCertificate] = signingCertificate }
        if let team = teamID ?? team { d[K.teamID] = team }
        if !provisioningProfiles.isEmpty { d[K.provisioningProfiles] = provisioningProfiles }
        if isAppStore || method == "validation" {
            d[K.uploadSymbols] = uploadSymbols
            d[K.manageAppVersionAndBuildNumber] = manageAppVersionAndBuildNumber
            d[K.testFlightInternalTestingOnly] = testFlightInternalTestingOnly
            d[K.generateAppStoreInformation] = generateAppStoreInformation
        } else {
            d[K.thinning] = thinning
            if let manifest { d[K.manifest] = manifest }
        }
        if hasICloud, let iCloudContainerEnvironment { d[K.iCloudContainerEnvironment] = iCloudContainerEnvironment }
        if let distributionBundleIdentifier { d[K.distributionBundleIdentifier] = distributionBundleIdentifier }
        return d
    }

    /// The options as a property list to give `-exportOptionsPlist` (what
    /// the Distribute App sheet writes): the method's keys.
    public var propertyList: [String: Any] { echoed(team: nil, appHasSwiftLibraries: true, hasICloud: true) }

    public func propertyListData() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: propertyList, format: .xml, options: 0)
    }

    /// The certificate selector used when none is given: distribution for
    /// the distribution methods, development for `debugging`.
    public var defaultCertificateSelector: String { DistributionValues.defaultCertificateKind(forMethod: method) }
}
