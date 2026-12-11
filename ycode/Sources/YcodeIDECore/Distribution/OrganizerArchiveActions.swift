import Foundation

/// The Organizer's archive actions both IDEs share: editing the comment
/// (written as `Comment` in the archive's `Info.plist`, `distribution.md`
/// §2) and Delete (the archive goes to the Trash: the macOS Trash, or the
/// freedesktop.org trash on Linux).
public enum OrganizerArchiveActions {
    public enum ActionError: Error, Equatable, CustomStringConvertible {
        case unreadable(String), unwritable(String), trash(String)
        public var description: String {
            switch self {
            case .unreadable(let n): "The archive “\(n)” could not be read."
            case .unwritable(let n): "The comment of “\(n)” could not be saved."
            case .trash(let why): "The archive could not be moved to the Trash: \(why)"
            }
        }
    }

    /// Writes the comment (an empty one removes the key), keeping the
    /// file's format.
    public static func setComment(_ comment: String, archive: URL) throws(ActionError) {
        let url = archive.appendingPathComponent("Info.plist")
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let data = try? Data(contentsOf: url),
              var plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else {
            throw .unreadable(archive.lastPathComponent)
        }
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        plist["Comment"] = trimmed.isEmpty ? nil : comment
        guard let out = try? PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0),
              (try? out.write(to: url, options: .atomic)) != nil else { throw .unwritable(archive.lastPathComponent) }
    }

    /// Moves the archive to the Trash; returns where it went.
    @discardableResult
    public static func trash(_ archive: URL, home: URL = URL(fileURLWithPath: NSHomeDirectory()),
                             environment: [String: String] = ProcessInfo.processInfo.environment) throws(ActionError) -> URL {
        #if os(macOS)
        var result: NSURL?
        do { try FileManager.default.trashItem(at: archive, resultingItemURL: &result) } catch { throw .trash(error.localizedDescription) }
        return (result as URL?) ?? archive
        #else
        return try freedesktopTrash(archive, home: home, environment: environment)
        #endif
    }

    /// The freedesktop.org Trash specification (1.0): `$XDG_DATA_HOME/Trash`
    /// (default `~/.local/share/Trash`), the item in `files/` and a
    /// `.trashinfo` with its original path and deletion date in `info/`.
    public static func freedesktopTrash(_ item: URL, home: URL, environment: [String: String], now: Date = Date()) throws(ActionError) -> URL {
        let fm = FileManager.default
        let dataHome = environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".local/share")
        let trash = dataHome.appendingPathComponent("Trash")
        let files = trash.appendingPathComponent("files"), info = trash.appendingPathComponent("info")
        do {
            try fm.createDirectory(at: files, withIntermediateDirectories: true)
            try fm.createDirectory(at: info, withIntermediateDirectories: true)
        } catch {
            throw .trash(error.localizedDescription)
        }
        let base = item.lastPathComponent
        var name = base
        var n = 1
        while fm.fileExists(atPath: files.appendingPathComponent(name).path) || fm.fileExists(atPath: info.appendingPathComponent(name + ".trashinfo").path) {
            n += 1
            let ext = item.pathExtension
            let stem = item.deletingPathExtension().lastPathComponent
            name = ext.isEmpty ? "\(stem).\(n)" : "\(stem).\(n).\(ext)"
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let path = item.standardizedFileURL.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.path
        let text = "[Trash Info]\nPath=\(path)\nDeletionDate=\(f.string(from: now))\n"
        let infoURL = info.appendingPathComponent(name + ".trashinfo")
        do {
            try Data(text.utf8).write(to: infoURL)
            let dest = files.appendingPathComponent(name)
            try fm.moveItem(at: item, to: dest)
            return dest
        } catch {
            try? fm.removeItem(at: infoURL)
            throw .trash(error.localizedDescription)
        }
    }
}
