import Foundation
import YcodeWorkspace

/// The per-user scheme list state Xcode keeps in
/// `xcuserdata/<user>.xcuserdatad/xcschemes/xcschememanagement.plist`
/// (`SchemeUserState`: per scheme file `isShown` and `orderHint`; a shared
/// scheme's key has the suffix `_^#shared#^_`). Keys from project corpus
/// files (level 2); see `specs/ide/schemes.md` §Manage Schemes.
public enum SchemeManagementFile {
    public static func url(container: URL, user: String = NSUserName()) -> URL {
        container.appendingPathComponent("xcuserdata/\(user).xcuserdatad/xcschemes/xcschememanagement.plist")
    }

    /// The `SchemeUserState` key of a scheme.
    public static func key(name: String, shared: Bool) -> String { "\(name).xcscheme" + (shared ? "_^#shared#^_" : "") }

    public static func read(_ url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [:] }
        return plist
    }

    public static func state(_ plist: [String: Any], name: String, shared: Bool) -> (isShown: Bool, order: Int?) {
        let entry = (plist["SchemeUserState"] as? [String: Any])?[key(name: name, shared: shared)] as? [String: Any]
        return ((entry?["isShown"] as? Bool) ?? true, entry?["orderHint"] as? Int)
    }

    /// Writes `isShown` / `orderHint` of a scheme, keeping every other key.
    public static func write(_ url: URL, name: String, shared: Bool, isShown: Bool? = nil, order: Int? = nil) throws {
        var plist = read(url)
        var states = plist["SchemeUserState"] as? [String: Any] ?? [:]
        var entry = states[key(name: name, shared: shared)] as? [String: Any] ?? [:]
        if let isShown { entry["isShown"] = isShown }
        if let order { entry["orderHint"] = order }
        states[key(name: name, shared: shared)] = entry
        plist["SchemeUserState"] = states
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

/// Manage Schemes (parity inventory P-116): the rows Show / Scheme /
/// Container / Shared, the filter, + / − / Edit… / the action menu, and
/// Autocreate schemes / Autocreate Schemes Now. Both IDEs draw this model.
@MainActor
public final class ManageSchemesModel {
    public struct Row: Equatable, Sendable {
        public var name: String
        public var container: String
        public var isShared: Bool
        public var isShown: Bool
        /// The scheme has no file yet (autocreated).
        public var isAutocreated: Bool
    }

    public static let columns = ["Show", "Scheme", "Container", "Shared"]
    public static let autocreateTitle = "Autocreate schemes"
    public static let autocreateNowTitle = "Autocreate Schemes Now"
    /// The sheet (workflows-observed.md §2): 768 × 429, rows 24 pt, the
    /// columns Show 58, Scheme 343, Container 290 and Shared 57.
    public static let size = (width: 768.0, height: 429.0)
    public static let rowHeight = 24.0
    public static let columnWidths: [String: Double] = ["Show": 58, "Scheme": 343, "Container": 290, "Shared": 57]

    /// The action menu under the table (an ellipsis in a circle).
    public enum Action: String, CaseIterable, Sendable {
        case show = "Show Schemes", hide = "Hide Schemes"
        case share = "Share Schemes", unshare = "Un-share Schemes"
        case duplicate = "Duplicate", importScheme = "Import...", export = "Export..."
        case convertToTestPlans = "Convert to use Test Plans\u{2026}"
    }

    /// The action menu's groups, separated (workflows-observed.md §2).
    public static let actionGroups: [[Action]] = [[.show, .hide], [.share, .unshare],
                                                  [.duplicate, .importScheme, .export, .convertToTestPlans]]

    /// Whether an action menu item is enabled. With no row selected only
    /// Import... is (observed). With a row selected (not observed again):
    /// Show / Hide and Share / Un-share when they would change the row, and
    /// Duplicate. Export... and Convert to use Test Plans… stay off (not
    /// implemented in this beta).
    public func isEnabled(_ a: Action) -> Bool {
        if a == .importScheme { return true }
        guard let s = selectedScheme else { return false }
        switch a {
        case .show: return !isShown(s)
        case .hide: return isShown(s)
        case .share: return !s.isShared
        case .unshare: return s.isShared
        case .duplicate: return true
        case .importScheme, .export, .convertToTestPlans: return false
        }
    }

    /// Performs an action menu item on the selected row. Import... needs a
    /// file: the sheet asks for it and calls `importScheme(from:)`.
    public func perform(_ a: Action) throws {
        guard isEnabled(a), let s = selectedScheme else { return }
        switch a {
        case .show, .hide: try setShown(a == .show, name: s.name)
        case .share, .unshare: try setShared(a == .share, name: s.name)
        case .duplicate: try duplicateSelected()
        case .importScheme, .export, .convertToTestPlans: break
        }
        reload()
    }

    /// The Container cell: "<project> project" (or "<workspace> workspace").
    public static func containerTitle(_ container: String) -> String {
        guard !container.isEmpty else { return "" }
        let u = URL(fileURLWithPath: container)
        let kind = u.pathExtension == "xcworkspace" ? "workspace" : "project"
        return "\(u.deletingPathExtension().lastPathComponent) \(kind)"
    }

    public let model: WorkspaceModel
    public let user: String
    public private(set) var schemes: [Scheme] = []
    public var filter = ""
    /// The selected row (an index into `rows`).
    public var selection: Int?

    public init(model: WorkspaceModel, user: String = NSUserName()) {
        self.model = model
        self.user = user
        reload()
    }

    /// Re-reads the scheme files (and autocreated schemes), ordered by
    /// their order hints, then by name.
    public func reload() {
        let all = model.schemesForManaging(user: user)
        let order = Dictionary(all.map { ($0.name, orderHint($0) ?? Int.max) }, uniquingKeysWith: min)
        schemes = all.sorted { a, b in
            let (x, y) = (order[a.name] ?? .max, order[b.name] ?? .max)
            return x != y ? x < y : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    func container(of s: Scheme) -> URL? {
        var u = s.url
        while let cur = u, !["xcodeproj", "xcworkspace"].contains(cur.pathExtension), cur.path != "/" { u = cur.deletingLastPathComponent() }
        return u.flatMap { ["xcodeproj", "xcworkspace"].contains($0.pathExtension) ? $0 : nil }
    }

    func plistURL(_ s: Scheme) -> URL? { container(of: s).map { SchemeManagementFile.url(container: $0, user: user) } }

    func orderHint(_ s: Scheme) -> Int? {
        plistURL(s).flatMap { SchemeManagementFile.state(SchemeManagementFile.read($0), name: s.name, shared: s.isShared).order }
    }

    public func isShown(_ s: Scheme) -> Bool {
        plistURL(s).map { SchemeManagementFile.state(SchemeManagementFile.read($0), name: s.name, shared: s.isShared).isShown } ?? true
    }

    /// The schemes the filter keeps.
    public var shownSchemes: [Scheme] {
        let f = filter.trimmingCharacters(in: .whitespaces)
        return schemes.filter { f.isEmpty || $0.name.localizedCaseInsensitiveContains(f) }
    }

    public var rows: [Row] {
        shownSchemes.map { s in
            Row(name: s.name, container: container(of: s)?.lastPathComponent ?? "", isShared: s.isShared, isShown: isShown(s),
                isAutocreated: s.url.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false)
        }
    }

    public var selectedScheme: Scheme? { selection.flatMap { shownSchemes.indices.contains($0) ? shownSchemes[$0] : nil } }

    func index(of name: String) -> Int? { schemes.firstIndex { $0.name == name } }

    /// An autocreated scheme gets its file before any change.
    func materialize(_ i: Int) throws {
        if let url = schemes[i].url, !FileManager.default.fileExists(atPath: url.path) {
            try schemes[i].save()
            model.writeAutocreatedSiblings(of: schemes[i], user: user)
        }
    }

    // MARK: Columns

    /// Show: whether the scheme is listed in the toolbar's scheme menu.
    public func setShown(_ on: Bool, name: String) throws {
        guard let i = index(of: name) else { return }
        try materialize(i)
        guard let url = plistURL(schemes[i]) else { return }
        try SchemeManagementFile.write(url, name: name, shared: schemes[i].isShared, isShown: on)
    }

    /// Shared: moves the file between shared and user data.
    public func setShared(_ on: Bool, name: String, user: String? = nil) throws {
        guard let i = index(of: name) else { return }
        try materialize(i)
        let wasShown = isShown(schemes[i])
        try schemes[i].setShared(on, user: user ?? self.user)
        if !wasShown, let url = plistURL(schemes[i]) { try SchemeManagementFile.write(url, name: name, shared: on, isShown: false) }
    }

    // MARK: Buttons

    /// −: deletes the selected scheme's file (the caller asks first).
    public func removeSelected() throws {
        guard let s = selectedScheme, let i = index(of: s.name) else { return }
        try materialize(i)
        if let url = schemes[i].url { try FileManager.default.removeItem(at: url) }
        reload()
        selection = nil
    }

    /// Action ▸ Duplicate: a copy "<name> Copy" next to the selected scheme.
    @discardableResult
    public func duplicateSelected() throws -> Scheme? {
        guard let s = selectedScheme, let i = index(of: s.name), let url = s.url else { return nil }
        try materialize(i)
        let dir = url.deletingLastPathComponent()
        var name = "\(s.name) Copy"
        var n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(name).xcscheme").path) {
            name = "\(s.name) Copy \(n)"
            n += 1
        }
        var copy = schemes[i]
        copy.name = name
        copy.url = dir.appendingPathComponent("\(name).xcscheme")
        try copy.save()
        reload()
        selection = shownSchemes.firstIndex { $0.name == name }
        return copy
    }

    /// Import...: copies a `.xcscheme` file into the first container's user
    /// schemes (named after the file, made unique), and selects it.
    @discardableResult
    public func importScheme(from url: URL) throws -> Scheme? {
        guard let container = model.schemeContainers.first else { return nil }
        var scheme = try Scheme(contentsOf: url, isShared: false)
        let base = url.deletingPathExtension().lastPathComponent
        let taken = Set(schemes.map(\.name))
        var name = base
        var n = 2
        while taken.contains(name) { name = "\(base) \(n)"; n += 1 }
        scheme.name = name
        scheme.url = Scheme.fileURL(container: container, name: name, shared: false, user: user)
        try scheme.save()
        reload()
        selection = shownSchemes.firstIndex { $0.name == name }
        return scheme
    }

    /// Order hints follow the names (not in the observed action menu; kept
    /// for the model's callers).
    public func sortByName() throws {
        let sorted = schemes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for (n, s) in sorted.enumerated() {
            guard let url = plistURL(s), s.url.map({ FileManager.default.fileExists(atPath: $0.path) }) == true else { continue }
            try SchemeManagementFile.write(url, name: s.name, shared: s.isShared, order: n)
        }
        reload()
    }

    // MARK: Autocreate

    /// The workspace's "Autocreate schemes" setting
    /// (`IDEWorkspaceSharedSettings_AutocreateContextsIfNeeded` in
    /// `xcshareddata/WorkspaceSettings.xcsettings`; absent: on).
    public var autocreates: Bool { WorkspaceSchemeSettings.autocreates(model) }

    public func setAutocreates(_ on: Bool) throws { try WorkspaceSchemeSettings.setAutocreates(on, model) }

    /// Autocreate Schemes Now: a user scheme for each target that no scheme
    /// builds yet. Returns the names written.
    @discardableResult
    public func autocreateNow() -> [String] {
        let have = Set(model.loadSchemes().flatMap { $0.buildEntries.map(\.reference.blueprintIdentifier) })
        var written: [String] = []
        for container in model.schemeContainers {
            guard let proj = model.projects[container.path] else { continue }
            let existing = Set(Scheme.discover(in: container, user: user).map(\.name))
            for t in proj.targets where !have.contains(t.id) {
                guard var s = WorkspaceModel.autocreatedScheme(for: t, in: proj, containerName: container.lastPathComponent),
                      !existing.contains(s.name) else { continue }
                s.url = Scheme.fileURL(container: container, name: s.name, shared: false, user: user)
                if (try? s.save()) == true { written.append(s.name) }
            }
        }
        reload()
        return written
    }

    /// The names the toolbar lists: the schemes Manage Schemes shows.
    public func visibleNames() -> [String] { schemes.filter(isShown).map(\.name) }
}

/// The workspace setting behind "Autocreate schemes".
public enum WorkspaceSchemeSettings {
    public static let key = "IDEWorkspaceSharedSettings_AutocreateContextsIfNeeded"

    /// `<x>.xcworkspace/xcshareddata/WorkspaceSettings.xcsettings`, or the
    /// project's embedded workspace.
    public static func url(_ model: WorkspaceModel) -> URL {
        let u = model.url
        let ws = u.pathExtension == "xcworkspace" ? u : u.appendingPathComponent("project.xcworkspace")
        return ws.appendingPathComponent("xcshareddata/WorkspaceSettings.xcsettings")
    }

    public static func autocreates(_ model: WorkspaceModel) -> Bool {
        SchemeManagementFile.read(url(model))[key] as? Bool ?? true
    }

    public static func setAutocreates(_ on: Bool, _ model: WorkspaceModel) throws {
        let u = url(model)
        var plist = SchemeManagementFile.read(u)
        plist[key] = on
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: u, options: .atomic)
    }
}

extension WorkspaceModel {
    /// The scheme names the toolbar lists once Manage Schemes changed them:
    /// in its order, without the schemes whose Show is off. Empty for a
    /// package (its scheme names stay as loaded).
    @MainActor
    public func visibleSchemeNames(user: String = NSUserName()) -> [String] {
        guard kind != .package else { return schemeNames }
        return ManageSchemesModel(model: self, user: user).visibleNames()
    }
}
