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
        return parse(s)
    }

    /// Keeps the section and tab.
    public static func save(action: Int, tab: Int, to defaults: UserDefaults?) {
        defaults?.set("\(action),\(tab)", forKey: key)
    }

    /// The defaults the IDEs use: the app's, none inside a test run.
    public static var appDefaults: UserDefaults? { IDEProcess.isTestProcess ? nil : .standard }

    // MARK: Per workspace (B7-F14-SCHEME item 3)

    /// The preferences key of the per-workspace selections: a dictionary
    /// from the workspace's path to "<action>,<tab>".
    public static let workspaceKey = "Ycode.SchemeEditorSelectionByWorkspace"

    /// The section and tab last shown in `workspace`'s scheme editor (nil:
    /// none kept for it).
    public static func load(from defaults: UserDefaults?, workspace: String) -> (action: Int, tab: Int)? {
        guard let value = (defaults?.dictionary(forKey: workspaceKey) as? [String: String])?[workspace] else { return nil }
        return parse(value)
    }

    /// Keeps the section and tab for `workspace` (and as the last one used).
    public static func save(action: Int, tab: Int, to defaults: UserDefaults?, workspace: String) {
        guard let defaults else { return }
        var all = defaults.dictionary(forKey: workspaceKey) as? [String: String] ?? [:]
        all[workspace] = "\(action),\(tab)"
        defaults.set(all, forKey: workspaceKey)
        save(action: action, tab: tab, to: defaults)
    }

    /// Where `workspace`'s editor opens: its kept section and tab, else
    /// `fallback` (the window's own memory, which test runs use).
    public static func start(defaults: UserDefaults?, workspace: String, fallback: (action: Int, tab: Int)) -> (action: Int, tab: Int) {
        guard defaults != nil else { return fallback }
        return load(from: defaults, workspace: workspace) ?? initial
    }

    static func parse(_ s: String) -> (action: Int, tab: Int)? {
        let parts = s.split(separator: ",").compactMap { Int($0) }
        guard parts.count == 2, SchemeEditorSpec.actions.indices.contains(parts[0]) else { return nil }
        let tabs = SchemeEditorSpec.tabs(forAction: parts[0]).count
        return (parts[0], tabs == 0 ? 0 : min(max(parts[1], 0), tabs - 1))
    }
}
