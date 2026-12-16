import Foundation

/// Product ▸ Clean Build Folder…'s question on both IDEs (parity inventory
/// P-130, L-157): ⇧⌘K asks first, ⌥⇧⌘K (Clean Build Folder Immediately)
/// does not.
public enum CleanBuildFolderPrompt {
    public static func title(scheme: String) -> String { "Clean the build folder of \u{201C}\(scheme)\u{201D}?" }
    public static let message = "All products and intermediate files in the build folder are deleted. The next build builds everything again."
    public static let confirm = "Clean"
    public static let cancel = "Cancel"
}
