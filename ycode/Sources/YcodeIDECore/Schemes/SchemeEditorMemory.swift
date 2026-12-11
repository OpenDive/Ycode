import Foundation

/// The scheme editor's last section and tab (P-114;
/// `specs/ide/workflows-observed.md` §1): the sheet reopens there, also
/// after Ycode is quit and opened again. Both IDEs keep it in their
/// preferences (`UserDefaults`); test runs pass no defaults and keep it per
/// window only.
public enum SchemeEditorMemory {
    /// The preferences key: "<action>,<tab>".
    public static let key = "Ycode.SchemeEditorSelection"
    /// The first open: Run ▸ Info.
    public static let initial = (action: 1, tab: 0)

    /// The kept section and tab, within the editor's actions and tabs
    /// (nil: none kept, or unreadable).
    public static func load(from defaults: UserDefaults?) -> (action: Int, tab: Int)? {
        guard let s = defaults?.string(forKey: key) else { return nil }
        let parts = s.split(separator: ",").compactMap { Int($0) }
        guard parts.count == 2, SchemeEditorSpec.actions.indices.contains(parts[0]) else { return nil }
        let tabs = SchemeEditorSpec.tabs(forAction: parts[0]).count
        return (parts[0], tabs == 0 ? 0 : min(max(parts[1], 0), tabs - 1))
    }

    /// Keeps the section and tab.
    public static func save(action: Int, tab: Int, to defaults: UserDefaults?) {
        defaults?.set("\(action),\(tab)", forKey: key)
    }

    /// The defaults the IDEs use: the app's, none inside a test run.
    public static var appDefaults: UserDefaults? { IDEProcess.isTestProcess ? nil : .standard }
}
