import Foundation
import Observation
import YcodeIDECore
import YcodeProject

/// The New Target sheet on Linux (L-152, P-107): the macOS
/// `NewTargetSheetController`'s two steps. The template step is the
/// chooser (platform tabs, filter, the grid of `TargetTemplateCatalog`);
/// Next shows "Choose options for your new target:" with Product Name and,
/// for a test bundle, Target to be Tested; Finish adds the target.
@MainActor
@Observable
public final class NewTargetShellModel {
    public private(set) var steps = TemplateSheetSteps(count: 2)
    public private(set) var platform: String
    public private(set) var filter = ""
    public private(set) var sections: [TemplateSection] = []
    public private(set) var selected: TemplateEntry?
    public var productName = ""
    /// The project's targets, offered as the target to be tested (apps first).
    public let hostTargets: [String]
    public var hostTarget: String?
    /// Why the last Finish failed.
    public internal(set) var error: String?
    /// (platform, template, product name, target to be tested) → error text or nil.
    @ObservationIgnored public var onFinish: ((String, String, String, String?) -> String?)?

    public init(platform: String, hostTargets: [String]) {
        self.platform = TargetTemplateCatalog.platforms.contains(platform) ? platform : "iOS"
        self.hostTargets = hostTargets
        hostTarget = hostTargets.first
        reloadSections()
    }

    public var heading: String { steps.index == 0 ? TargetTemplateCatalog.heading : TargetTemplateCatalog.optionsHeading }
    public var tabs: [String] { TargetTemplateCatalog.platforms }
    public var isOptionsStep: Bool { steps.index == 1 }
    public var isPreviousEnabled: Bool { steps.isPreviousEnabled }
    public var nextTitle: String { steps.isLast ? "Finish" : "Next" }

    public var isNextEnabled: Bool {
        steps.index == 0 ? selected != nil : !productName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The options step asks for the target to be tested.
    public var asksForHost: Bool { selected.map { TargetTemplateCatalog.isTest($0.title) } ?? false }

    func reloadSections() {
        sections = TargetTemplateCatalog.sections(platform: platform, filter: filter)
        let all = sections.flatMap(\.entries)
        if let s = selected, all.contains(where: { $0.title == s.title }) { return }
        selected = all.first
    }

    public func setPlatform(_ p: String) {
        guard tabs.contains(p) else { return }
        platform = p
        reloadSections()
    }

    public func setFilter(_ f: String) {
        filter = f
        reloadSections()
    }

    public func select(_ title: String) {
        selected = sections.flatMap(\.entries).first { $0.title == title }
    }

    public func previous() {
        guard steps.isPreviousEnabled else { return }
        steps.previous()
        error = nil
    }

    /// Next on the template step; Finish on the options step. True when
    /// the target was added (the sheet then closes).
    @discardableResult
    public func next() -> Bool {
        guard let e = selected else { return false }
        if steps.index == 0 {
            steps.next()
            return false
        }
        if let message = onFinish?(platform, e.title, productName, asksForHost ? hostTarget : nil) {
            error = message
            return false
        }
        return true
    }
}

/// The capability library (P-098, P-099): a filter, the list of
/// capabilities, the selection's detail, an error footer without a team;
/// Add (or a double click) adds the selection, Escape, Cancel and a click
/// outside close it without adding.
@MainActor
@Observable
public final class CapabilityLibraryShellModel {
    /// Names of the capabilities on the target (shown as added).
    public let present: Set<String>
    /// The target's platforms: the library lists what they offer.
    public let platforms: Set<String>
    public let error: [String]?
    public private(set) var filter = ""
    public var selected: CapabilityDefinition?
    public internal(set) var addError: String?
    /// The bar's two toggles (`workflows-observed.md` §5).
    public var showsIconView = false
    public var hidesDetails = false
    @ObservationIgnored public var onAdd: ((CapabilityDefinition) -> String?)?
    /// Called when the filter changes, so the editor keeps it for the next
    /// opening (§5: the library keeps its filter text).
    @ObservationIgnored public var onFilter: ((String) -> Void)?

    public static let iconViewHelp = CapabilityCatalog.barToggleTitles[0]
    public static let hideDetailsHelp = CapabilityCatalog.barToggleTitles[1]

    /// The first row is selected on open (§5), present or not.
    public init(present: Set<String>, platforms: Set<String>, error: [String]?, filter: String = "") {
        self.present = present
        self.platforms = platforms
        self.error = error
        self.filter = filter
        selected = items.first
    }

    public var title: String { CapabilityCatalog.searchPlaceholder }

    /// The catalog for the platforms, alphabetical, filtered by name
    /// (`CapabilityCatalog.library`); those on the target included.
    public var items: [CapabilityDefinition] { CapabilityCatalog.library(platforms: platforms, filter: filter) }

    public func setFilter(_ f: String) {
        filter = f
        onFilter?(f)
        // The first row is selected again after "No Matches" (§5).
        if selected.map({ !items.contains($0) }) ?? true { selected = items.first }
    }

    public func isPresent(_ d: CapabilityDefinition) -> Bool { present.contains(d.name) }

    /// A listed-only capability (nothing known to write) cannot be added
    /// (`CapabilityDefinition.canAdd`; its detail says why).
    public var canAdd: Bool { selected.map { !isPresent($0) && $0.canAdd } ?? false }

    /// Adds the selection; true when it was added (the library closes).
    @discardableResult
    public func add(_ d: CapabilityDefinition? = nil) -> Bool {
        guard let d = d ?? selected, !isPresent(d), d.canAdd else { return false }
        if let e = onAdd?(d) {
            addError = e
            return false
        }
        return true
    }
}

/// File ▸ Add Package Dependencies… and Package Dependencies' "+" on
/// Linux: the macOS `AddPackageController`'s fields (location, dependency
/// rule and its versions, the target), Add Package fetching the package
/// (listing its products, all checked), then linking the chosen products.
@MainActor
@Observable
public final class AddPackageShellModel {
    public enum Rule: Int, CaseIterable, Sendable {
        case upToNextMajor, upToNextMinor, range, exact, branch, revision
        public var title: String {
            switch self {
            case .upToNextMajor: "Up to Next Major Version"
            case .upToNextMinor: "Up to Next Minor Version"
            case .range: "Range of Versions"
            case .exact: "Exact Version"
            case .branch: "Branch"
            case .revision: "Commit"
            }
        }
    }

    public var location = ""
    public private(set) var rule = Rule.upToNextMajor
    public var value = "1.0.0"
    public var upper = "2.0.0"
    public let targets: [String]
    public var target: String
    public internal(set) var fetchedProducts: [String]?
    public var checkedProducts: Set<String> = []
    public internal(set) var error: String?
    public internal(set) var isFetching = false
    /// (location, requirement) → the package's products or an error.
    @ObservationIgnored public var onFetch: ((String, SwiftPackageRequirement) async -> Result<[String], Error>)?
    /// (chosen products, target) after the fetch.
    @ObservationIgnored public var onLink: (([String], String) -> Void)?

    public init(targets: [String]) {
        self.targets = targets
        target = targets.first ?? ""
    }

    public func setRule(_ r: Rule) {
        rule = r
        let isVersion = value.first?.isNumber == true
        switch r {
        case .branch: if isVersion { value = "main" }
        case .revision: if isVersion { value = "" }
        default: if !isVersion { value = "1.0.0" }
        }
    }

    public var requirement: SwiftPackageRequirement {
        let v = value.trimmingCharacters(in: .whitespaces)
        switch rule {
        case .upToNextMajor: return .upToNextMajor(from: v)
        case .upToNextMinor: return .upToNextMinor(from: v)
        case .range: return .range(from: v, to: upper.trimmingCharacters(in: .whitespaces))
        case .exact: return .exact(v)
        case .branch: return .branch(v)
        case .revision: return .revision(v)
        }
    }

    public var addTitle: String { "Add Package" }
    public var canAdd: Bool { !isFetching && !location.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Add Package's step: fetch (first; lists the products), or link the
    /// checked products (second). True when the sheet is done.
    @discardableResult
    public func add() async -> Bool {
        if fetchedProducts == nil {
            isFetching = true
            defer { isFetching = false }
            switch await onFetch?(location.trimmingCharacters(in: .whitespaces), requirement) ?? .success([]) {
            case .success(let products):
                fetchedProducts = products
                checkedProducts = Set(products)
                error = nil
            case .failure(let e):
                error = "\(e)"
            }
            return false
        }
        onLink?((fetchedProducts ?? []).filter(checkedProducts.contains), target)
        return true
    }
}

extension ProjectEditorShellModel {
    /// Package Dependencies' "+": the Add Package sheet over the project's
    /// targets. Fetching clones off the main thread, as on macOS.
    @discardableResult
    public func showAddPackage(checkoutsDirectory: URL? = nil, afterLink: (() -> Void)? = nil) -> AddPackageShellModel {
        let sheet = AddPackageShellModel(targets: model.targets.compactMap { $0.string("name") })
        var pm = PackageDependencyModel(proj: model.proj, xcodeprojURL: model.xcodeprojURL, checkoutsDirectory: checkoutsDirectory)
        var packageID: String?
        sheet.onFetch = { location, requirement in
            let start = pm
            let (next, result) = await Task.detached { () -> (PackageDependencyModel, Result<(id: String, products: [String]), Error>) in
                var m = start
                let r = Result { try m.addPackage(location, requirement: requirement) }
                return (m, r)
            }.value
            pm = next
            return result.map { added in
                packageID = added.id
                return added.products
            }
        }
        sheet.onLink = { [weak self] products, target in
            guard let self, let packageID else { return }
            pm.link(products, package: packageID, target: target)
            self.model.proj = pm.proj
            self.addPackage = nil
            self.commit()
            afterLink?()
        }
        addPackage = sheet
        return sheet
    }

    public func cancelAddPackage() { addPackage = nil }
}
