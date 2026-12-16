import AppKit
import YcodeIDECore

// The editor's data tips (P-124, `Debug/DataTipPopover.swift`): each
// editor keeps its presenter; Escape in the text closes a shown tip first.
extension SourceEditorController {
    nonisolated(unsafe) private static var dataTipsKey = 0

    /// This editor's data tips (set by the window, `wireDataTips`).
    public internal(set) var dataTips: DataTipPresenter? {
        get { objc_getAssociatedObject(self, &Self.dataTipsKey) as? DataTipPresenter }
        set { objc_setAssociatedObject(self, &Self.dataTipsKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// Escape: closes a shown data tip; true when there was one.
    func closeDataTipOnEscape() -> Bool { dataTips?.escape() ?? false }
}
