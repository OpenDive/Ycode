import Foundation

/// View ▸ Editor's jump-bar keys (⌃1 Related Items, ⌃2 previous history,
/// ⌃3 next history, ⌃4 top level, ⌃5 group files, ⌃6 document items;
/// `editor-depth-observed.md` §7) inside the source editor (B7-F15-EDITOR,
/// item 5). These keystrokes are commands, never text: when the menu bar
/// does not take one (its item is disabled, for example ⌃3 with no
/// forward history, which opens nothing), the editor must not type its
/// digit either. Both IDEs use this table.
public enum JumpBarMenuKeys {
    /// The command a keystroke stands for: Control alone with a digit 1–6,
    /// from `CommandTable` (so the table stays the one place shortcuts
    /// live). Nil for any other keystroke.
    public static func action(key: String, modifiers: MenuCommand.Modifiers) -> String? {
        guard modifiers == .control, key.count == 1, let d = key.first, ("1"..."6").contains(d) else { return nil }
        return table[key]
    }

    /// Digit → action, read once from the menu bar's commands.
    static let table: [String: String] = {
        var out: [String: String] = [:]
        for c in CommandTable.allCommands where c.modifiers == .control && c.key.count == 1 && ("1"..."6").contains(c.key.first!) {
            out[c.key] = out[c.key] ?? c.action
        }
        return out
    }()
}
