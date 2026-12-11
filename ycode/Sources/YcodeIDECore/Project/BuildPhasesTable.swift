import Foundation
import YcodePlist
import YcodeProject

// The Build Phases tab as data (P-104): phases open collapsed as header
// rows with their counts, the trash button on removable phases, file rows
// with a glyph kind and Compile Sources' Compiler Flags column. Both IDEs
// draw `BuildPhaseRow`. UI-free.

/// One file row of a phase.
public struct BuildPhaseItem: Equatable, Sendable {
    /// The build file's ID; nil for a file of a synchronized folder.
    public var id: String?
    /// "AppMain.swift", or "AppMain.swift …in App" for a synchronized file.
    public var name: String
    /// The file's glyph kind (`BuildPhaseItem.glyph(forName:)`).
    public var glyph: String
    /// Compile Sources' Compiler Flags (`settings.COMPILER_FLAGS`); nil in
    /// other phases.
    public var compilerFlags: String?
    /// Link Binary With Libraries' Status: "Optional" for a weakly linked
    /// build file (`ATTRIBUTES` holds `Weak`), else "Required"; nil in
    /// other phases. The capture saw only the empty table, so the two words
    /// are best evidence.
    public var status: String?

    /// The glyph kind of a file name: "swift", "c", "header", "assetCatalog",
    /// "interfaceBuilder", "framework", "library", "plist", "strings",
    /// "folder", "package", "script" or "document".
    public static func glyph(forName name: String, isPackageProduct: Bool = false) -> String {
        if isPackageProduct { return "package" }
        let base = name.components(separatedBy: " \u{2026}in ").first ?? name
        switch (base as NSString).pathExtension.lowercased() {
        case "swift": return "swift"
        case "m", "mm", "c", "cc", "cpp", "cxx", "s", "metal": return "c"
        case "h", "hh", "hpp": return "header"
        case "xcassets": return "assetCatalog"
        case "storyboard", "xib": return "interfaceBuilder"
        case "framework", "xcframework": return "framework"
        case "a", "dylib", "tbd", "so": return "library"
        case "plist", "entitlements": return "plist"
        case "strings", "stringsdict", "xcstrings": return "strings"
        case "sh", "py", "rb": return "script"
        case "bundle", "lproj", "": return "folder"
        default: return "document"
        }
    }
}

/// One phase of the tab: a collapsible header row "<Phase> (N items)".
public struct BuildPhaseRow: Equatable, Sendable {
    /// The phase's name ("Compile Sources", or a named Copy Files phase).
    public var title: String
    /// The header text with the count: "Compile Sources (6 items)".
    public var header: String
    public var phaseID: String?
    public var isa: String?
    /// Has a trash button (every phase but Target Dependencies and Run
    /// Build Tool Plug-ins).
    public var isRemovable: Bool
    /// Table columns: Name and Compiler Flags for Compile Sources, Name
    /// and Status for Link Binary With Libraries, Name for the others
    /// (`workflows-observed.md` §4).
    public var columns: [String]
    public var items: [BuildPhaseItem]
    /// A Run Script phase's script and shell.
    public var script: String?
    public var shell: String?
    /// The empty table's centred grey placeholder, where the phase has one.
    public var emptyText: String?
    /// Static text beside the table's + / − ("Drag to reorder linked
    /// binaries" for Link Binary With Libraries).
    public var barNote: String?
}

extension ProjectEditorModel {
    /// Phases start collapsed: only their header rows show (P-104).
    public static let buildPhasesStartCollapsed = true
    /// The tab's bar: a plain "+" (the phase menu) at the top left and the
    /// Filter field at the top right.
    public static let buildPhasesAddButtonTitle = "+"
    /// Tables are unboxed (no border, no zebra stripes).
    public static let buildPhaseTablesBoxed = false
    /// Expanded tables (`workflows-observed.md` §4): a 28-pt header, 22-pt
    /// rows, Name 412 pt and the second column 122 pt.
    public static let buildPhaseHeaderHeight = 28.0
    public static let buildPhaseRowHeight = 22.0
    public static let buildPhaseColumnWidths = [412.0, 122.0]
    public static let linkBinaryEmptyText = "Add frameworks & libraries here"
    public static let linkBinaryBarNote = "Drag to reorder linked binaries"

    /// The Build Phases tab's rows. `filter` keeps the files whose name
    /// contains it (case-insensitive); the counts follow the filter.
    public func buildPhaseRows(target name: String, filter: String = "") -> [BuildPhaseRow] {
        let synced = synchronizedPhaseItems(target: name)
        let q = filter.trimmingCharacters(in: .whitespaces)
        func keep(_ n: String) -> Bool { q.isEmpty || n.localizedCaseInsensitiveContains(q) }
        return phaseSections(target: name).map { s in
            let isa = s.phaseID.flatMap { proj[$0]?.isa }
            let extra = s.title == "Compile Sources" ? synced.sources : s.title == "Copy Bundle Resources" ? synced.resources : []
            let isSources = isa == "PBXSourcesBuildPhase"
            let isLink = isa == "PBXFrameworksBuildPhase"
            var items = extra.filter(keep).map { BuildPhaseItem(id: nil, name: $0, glyph: BuildPhaseItem.glyph(forName: $0),
                                                                compilerFlags: isSources ? "" : nil) }
            for item in s.items where keep(item.name) {
                let bf = proj[item.id]
                let isProduct = bf?.string("productRef") != nil
                let flags = bf?["settings"]?.dictionary?["COMPILER_FLAGS"]?.string ?? ""
                let glyph = s.phaseID == nil ? "target" : BuildPhaseItem.glyph(forName: item.name, isPackageProduct: isProduct)
                let weak = bf?["settings"]?.dictionary?["ATTRIBUTES"]?.array?.contains { $0.string == "Weak" } ?? false
                items.append(BuildPhaseItem(id: s.phaseID == nil ? nil : item.id, name: item.name, glyph: glyph,
                                            compilerFlags: isSources ? flags : nil, status: isLink ? (weak ? "Optional" : "Required") : nil))
            }
            // Compile Sources' rows are sorted by name (§4).
            if isSources { items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
            return BuildPhaseRow(title: s.title, header: Self.phaseTitle(s.title, count: items.count), phaseID: s.phaseID, isa: isa,
                                 isRemovable: s.phaseID != nil && Self.phaseIsRemovable(s.title),
                                 columns: isSources ? ["Name", "Compiler Flags"] : isLink ? ["Name", "Status"] : ["Name"], items: items,
                                 script: s.script, shell: s.shell, emptyText: isLink ? Self.linkBinaryEmptyText : nil,
                                 barNote: isLink ? Self.linkBinaryBarNote : nil)
        }
    }

    /// Sets a Compile Sources file's Compiler Flags (`settings.COMPILER_FLAGS`
    /// of its build file); empty removes the key, and an empty `settings`
    /// goes too.
    public mutating func setCompilerFlags(_ flags: String, buildFile id: String) {
        guard var bf = proj[id], bf.isa == "PBXBuildFile" else { return }
        var settings = bf["settings"]?.dictionary ?? PlistDictionary()
        let v = flags.trimmingCharacters(in: .whitespaces)
        settings["COMPILER_FLAGS"] = v.isEmpty ? nil : .string(v)
        bf["settings"] = settings.isEmpty ? nil : .dictionary(settings)
        proj[id] = bf
    }
}
