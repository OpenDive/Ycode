import Foundation
import YcodeIDECore

/// The console's Metadata Options on the Linux IDE (P-127, L-167), as the
/// macOS IDE's output-options popover (`reference-ui-2.md` §9): a Metadata
/// switch and the columns, those Ycode has data for enabled (Type,
/// Timestamp, PID:TID). Shown columns prefix each console row.
extension ShellDebugModel {
    /// The columns the console shows (nil: none, the switch off or no
    /// column checked).
    public var visibleConsoleMetadata: ConsoleMetadata? {
        consoleMetadata.enabled && !consoleMetadata.checked.isEmpty ? consoleMetadata : nil
    }

    /// A console row as shown: its metadata columns, then its text.
    public func shownText(_ row: ConsoleRow) -> String { ConsoleRows.copyText(row, metadata: visibleConsoleMetadata) }

    public func setConsoleMetadataEnabled(_ on: Bool) { consoleMetadata.enabled = on }

    public func setConsoleMetadataColumn(_ index: Int, _ on: Bool) {
        guard ConsoleMetadata.supportedColumns.contains(index) else { return }
        consoleMetadata.set(index, on)
    }
}
