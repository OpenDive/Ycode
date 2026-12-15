import Foundation

/// The File inspector's Identity values that both IDEs draw the same way
/// (B7-F14-SETTINGS items 7 and 8; `workflows-observed.md` §4).
public enum FileInspectorIdentity {
    /// The Name field's text: a project document shows the project's name
    /// without its `.xcodeproj` extension; any other file its file name.
    public static func name(for url: URL) -> String {
        url.pathExtension == "xcodeproj" ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
    }

    /// The file name a typed Name renames `url` to: a project keeps its
    /// `.xcodeproj` extension when the typed name leaves it out.
    public static func fileName(forTypedName typed: String, of url: URL) -> String {
        let t = typed.trimmingCharacters(in: .whitespaces)
        guard url.pathExtension == "xcodeproj", !t.isEmpty, (t as NSString).pathExtension != "xcodeproj" else { return t }
        return t + ".xcodeproj"
    }
}

extension MultipleFileInspector {
    /// The value every item shares, or nil when they differ (or there are
    /// none, or one of them has no value).
    public static func shared(_ values: [String?]) -> String? {
        guard let first = values.first, let value = first, values.allSatisfy({ $0 == value }) else { return nil }
        return value
    }

    /// Identity and Type for several files: each field shows the value the
    /// files share, or "Multiple Values" where they differ (the Name field
    /// is then empty with "Multiple Values" as its placeholder).
    public struct Identity: Equatable, Sendable {
        /// The shared name, or "" (drawn with the "Multiple Values" placeholder).
        public var name: String
        public var type: String
        public var location: String
        public var fullPath: String
        /// nil outside a working copy (the rows are left out).
        public var workingCopy: String?
        public var relativePath: String?
        /// Whether a field shows "Multiple Values" (tests and drawing).
        public func isMultiple(_ field: String) -> Bool {
            switch field {
            case "Name": name.isEmpty
            case "Type": type == MultipleFileInspector.multipleValues
            case "Full Path": fullPath == MultipleFileInspector.multipleValues
            case "Working Copy": workingCopy == MultipleFileInspector.multipleValues
            case "Relative Path": relativePath == MultipleFileInspector.multipleValues
            default: false
            }
        }
    }

    /// The Identity rows for `urls` with their inspector infos and type
    /// names (in the same order).
    public static func identity(urls: [URL], infos: [FileInspectorInfo], typeNames: [String]) -> Identity {
        let name = shared(urls.map { FileInspectorIdentity.name(for: $0) }) ?? ""
        let fullPath = shared(urls.map(\.path)) ?? multipleValues
        let inRepository = !infos.isEmpty && infos.allSatisfy { $0.workingCopy != nil }
        let workingCopy = inRepository ? (shared(infos.map(\.workingCopy)) ?? multipleValues) : nil
        let relativePath = inRepository ? (shared(infos.map(\.relativePath)) ?? multipleValues) : nil
        return Identity(name: name, type: type(typeNames), location: location, fullPath: fullPath, workingCopy: workingCopy,
                        relativePath: relativePath)
    }
}
