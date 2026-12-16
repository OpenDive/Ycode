import Foundation
import YcodePlist
import YcodeProject

// Build Rules as cards (B7-F14-SETTINGS item 5): each rule is a full-width
// card with a label column on the left (Name, Process, Using) and the
// values on the right. The Process pop-up shows the file type's
// human-readable name ("Swift source files"), never its identifier; an
// "Add Build Rule" row closes the list. UI-free; both IDEs draw these.

/// File types a build rule can process, by identifier, with the names the
/// Process pop-up shows. The identifiers are interop facts (the
/// `fileType` of `PBXBuildRule` and of the system rules); the names are
/// Ycode's own wording, in the style of the four the capture shows
/// (`workflows-observed.md` §3: "Swift source files", "Metal shader
/// source files", "Reality Assets", "SceneKit shader cache").
public enum BuildRuleFileTypes {
    /// The pseudo file type of a rule that matches file names
    /// (`fileType = pattern.proxy`, with `filePatterns`).
    public static let patternProxy = "pattern.proxy"
    /// The pop-up's title for `pattern.proxy`.
    public static let patternTitle = "Source files with names matching:"

    /// Every known file type and its name, in the pop-up's order (by name).
    public static let names: [String: String] = [
        "sourcecode.swift": "Swift source files",
        "sourcecode.metal": "Metal shader source files",
        "folder.rkassets": "Reality Assets",
        "wrapper.scncache": "SceneKit shader cache",
        "file.skybox": "Skybox files",
        "image.png": "PNG images",
        "wrapper.scnassets": "SceneKit asset folders",
        "image.tiff": "TIFF images",
        "folder.skatlas": "SpriteKit texture atlases",
        "folder.assetcatalog": "Asset catalogs",
        "folder.imagecatalog": "Image catalogs",
        "folder.stickers": "Sticker packs",
        "folder.iconcomposer.icon": "Icon Composer icons",
        "file.mlmodel": "Core ML model files",
        "folder.mlpackage": "Core ML packages",
        "folder.iconset": "Icon sets",
        "sourcecode.iig": "IOKit interface definitions",
        "com.apple.instruments.package-definition": "Instruments package definitions",
        "file.intentdefinition": "Intent definition files",
        "compiled.air": "Metal intermediate files",
        "sourcecode.mig": "Mach interface definitions",
        "wrapper.xcdatamodeld": "Versioned Core Data models",
        "wrapper.xcdatamodel": "Core Data models",
        "wrapper.xcmappingmodel": "Core Data mapping models",
        "text.plist.xcappextensionpoints": "App extension point definitions",
        "file.referenceobject": "Reference objects",
        "text.xml.dae": "COLLADA documents",
        "text.json.xcstrings": "String catalogs",
        "file.xib": "Interface Builder XIB files",
        "wrapper.nib": "Interface Builder NIB files",
        "file.storyboard": "Interface Builder storyboards",
        "wrapper.storyboardc": "Compiled storyboards",
        "text.plist": "Property lists",
        "file.bplist": "Binary property lists",
        "text.plist.strings": "Strings files",
        "text.plist.stringsdict": "Strings dictionaries",
        "folder.aimodel": "AI model folders",
        "folder.documentationcatalog": "Documentation catalogs",
        "sourcecode.dtrace": "DTrace scripts",
        "sourcecode.c": "C source files",
        "sourcecode.c.c": "C source files",
        "sourcecode.c.objc": "Objective-C source files",
        "sourcecode.cpp.cpp": "C++ source files",
        "sourcecode.cpp.objcpp": "Objective-C++ source files",
        "sourcecode.c.h": "C header files",
        "sourcecode.asm": "Assembly source files",
        "sourcecode.yacc": "Yacc grammars",
        "sourcecode.lex": "Lex files",
        "text.script.sh": "Shell scripts",
        "file": "Any file",
    ]

    /// The Process pop-up's text for a file type: its name, else the
    /// identifier itself (an unknown type stays readable).
    public static func name(_ fileType: String) -> String {
        if fileType == patternProxy { return patternTitle }
        return names[fileType] ?? fileType
    }

    /// The pop-up's items: "Source files with names matching:", then
    /// every named file type by name (one item per name).
    public static var choices: [(fileType: String, title: String)] {
        var seen = Set<String>()
        let sorted = names.sorted { a, b in
            a.value.localizedStandardCompare(b.value) == .orderedAscending || (a.value == b.value && a.key < b.key)
        }
        return [(patternProxy, patternTitle)] + sorted.filter { seen.insert($0.value).inserted }.map { ($0.key, $0.value) }
    }

    /// The file type a chosen title stands for.
    public static func fileType(forTitle title: String) -> String? { choices.first { $0.title == title }?.fileType }
}

/// One card of the Build Rules tab.
public enum BuildRuleCard {
    /// The left column's labels, in order.
    public static let labels = ["Name", "Process", "Using"]
    /// The label column's width; labels are right-aligned in it.
    public static let labelColumnWidth: Double = 110
    /// The gap between the label column and the values.
    public static let labelGap: Double = 8
    /// Cards span the tab's width (less the page insets); one card's
    /// minimum width.
    public static let minimumWidth: Double = 560
    public static let cornerRadius: Double = 8
    /// A custom rule's script field and file tables, right of the label
    /// column, fit a card in a 1400-pt window's editor.
    public static let customTableWidth: Double = 440
    public static let padding: Double = 12
    /// The row after the last card.
    public static let addRowTitle = "Add Build Rule"
    public static let addRowHelp = "Add a custom build rule"
    /// A custom rule's script tool and how Using names it.
    public static let scriptTool = "com.apple.compilers.proxy.script"
    public static let scriptTitle = "Custom script"
}

extension BuildRuleEntry {
    /// The Process value without its "Process: " prefix: the file type's name.
    public var processTitle: String { process.hasPrefix("Process: ") ? String(process.dropFirst("Process: ".count)) : process }
    /// The Using value without its "Using: " prefix; a script rule's tool
    /// reads "Custom script".
    public var usingTitle: String {
        let tool = using.hasPrefix("Using: ") ? String(using.dropFirst("Using: ".count)) : using
        return tool == BuildRuleCard.scriptTool ? BuildRuleCard.scriptTitle : tool
    }
    /// Only a custom rule's Process and Using can change.
    public var isEditable: Bool { !isSystem }
}

extension ProjectEditorModel {
    /// A custom rule's Process pop-up choice: a file type, or
    /// `pattern.proxy` (names matching patterns). Written to its
    /// `PBXBuildRule`; nothing changes for the same type.
    public mutating func setBuildRuleFileType(_ id: String, fileType: String) {
        guard var r = proj[id], r.isa == "PBXBuildRule", r.string("fileType") != fileType else { return }
        r["fileType"] = .string(fileType)
        if fileType != BuildRuleFileTypes.patternProxy, r["filePatterns"] != nil { r["filePatterns"] = nil }
        proj[id] = r
    }

    /// A custom rule's raw file type (`PBXBuildRule.fileType`).
    public func buildRuleFileType(_ id: String) -> String? {
        guard let r = proj[id], r.isa == "PBXBuildRule" else { return nil }
        return r.string("fileType")
    }
}
