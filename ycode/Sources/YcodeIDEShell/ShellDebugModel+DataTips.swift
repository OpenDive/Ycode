import Foundation
import Observation
import YcodeDebug
import YcodeIDECore

/// Data tips in the Linux IDE (P-124; the shared model is
/// `YcodeIDECore/Debug/DataTipModel.swift`, the macOS IDE's presenter
/// `YcodeUI/Debug/DataTipPopover.swift`). The editor reports the pointer
/// (the expression under it and its word's rectangle) and calls `frame` on
/// a timer while `needsFrames`; the view (`ycode-ide/DataTipView.swift`)
/// draws `rows` at `opacity` in the anchored popover. A scroll or an edit
/// under the hover, typing, Escape, a click and the program resuming close
/// it. No toolkit types.
@MainActor
@Observable
public final class ShellDataTips {
    @ObservationIgnored public let controller: DataTipController

    // MARK: Mirror for the view

    /// The popover is on screen (from the fade's start).
    public private(set) var isPresented = false
    public private(set) var opacity = 0.0
    public private(set) var rows: [DataTipRow] = []
    /// The file and the hovered word's rectangle (editor viewport points,
    /// y down) at the hover's start.
    public private(set) var file: String?
    public private(set) var wordRect: CGRect = .zero
    /// The editor (pane) the hover is in: the tip shows over the editor
    /// under the pointer, focused or not, as the macOS IDE's (each text
    /// view has its own presenter).
    public private(set) var source: AnyHashable?

    /// The editor's scroll origin and text revision when the hover started.
    @ObservationIgnored private var origin: CGPoint?
    @ObservationIgnored private var revision: Int?
    @ObservationIgnored private var hoverStart: Double?

    init(session: WorkspaceSession) {
        controller = DataTipController(session: session)
        controller.onChange = { [weak self] in self?.sync() }
    }

    /// The pointer over the editor: on `expression` (its word at
    /// `wordRect`) in `file`, or on nothing; `point` is the pointer's
    /// position (for the region between the word and the popover);
    /// `origin` and `revision` the editor's scroll origin and text revision.
    /// `source`: the editor reporting (a pane's editor); nil: one editor.
    public func pointer(over expression: DataTipExpression?, wordRect: CGRect, file: String, point: CGPoint?, text: @escaping () -> String,
                        language: SourceTokenizer.Language, origin: CGPoint, revision: Int, source: AnyHashable? = nil) {
        // Another editor saying the pointer is on nothing (its hover ending
        // after this one's began) does not end this editor's hover.
        if expression == nil, controller.phase != .idle, let source, let mine = self.source, source != mine { return }
        let over = point.map { controller.phase == .shown && DataTipLayout.keepRect(word: controller.wordRect).contains($0) } ?? false
        controller.pointer(over: expression, wordRect: wordRect, file: file, overTip: over,
                           validate: { e in e.isCode(in: text(), language: language) })
        if controller.phase == .dwelling, controller.hoverStart != hoverStart {
            hoverStart = controller.hoverStart
            self.origin = origin
            self.revision = revision
            self.source = source
        }
        sync()
    }

    /// The pointer entered or left the popover.
    public func pointerOverTip(_ over: Bool) {
        controller.pointerOverTip(over)
        sync()
    }

    /// One frame (or a check while shown): closes the tip when the editor
    /// scrolled or its text changed under it; else the controller's timing.
    /// True while the editor should call again (`needsFrames`).
    @discardableResult
    public func frame(origin: CGPoint, revision: Int) -> Bool {
        if controller.phase != .idle, let o = self.origin, let r = self.revision {
            if r != revision { controller.close(.typing) } else if o != origin { controller.close(.scroll) }
        }
        controller.frame()
        sync()
        return needsFrames
    }

    /// Whether `editor` (a `source` given to `pointer`) shows the tip, or
    /// drives its frames: the hover's own editor, or any while idle.
    public func belongs(to editor: AnyHashable) -> Bool { source == nil || source == editor }

    /// The editor should keep calling `frame`: during the hover and the
    /// fade every frame (`DataTipTiming.frame`), while shown every
    /// `DataTipTiming.poll`.
    public var needsFrames: Bool { controller.needsFrames || controller.phase == .shown }
    public var frameInterval: Double { controller.needsFrames ? DataTipTiming.frame : DataTipTiming.poll }

    /// Typing or moving the insertion point.
    public func editorActivity() {
        controller.close(.typing)
    }

    /// Escape: true when it closed a shown tip.
    public func escape() -> Bool { controller.close(.escape) }

    /// A click outside the popover.
    public func clickOutside() { controller.close(.click) }

    /// The "i" button: `po <expression>` in the console; the tip stays.
    public func printDescription() {
        Task { await controller.printDescription() }
    }

    public func setExpanded(_ id: String, _ on: Bool) {
        Task { await controller.setExpanded(id, on) }
    }

    private func sync() {
        let presented = controller.isPresented
        if isPresented != presented { isPresented = presented }
        let o = presented ? controller.opacity : 0
        if opacity != o { opacity = o }
        let r = presented ? controller.rows : []
        if rows != r { rows = r }
        if file != controller.file { file = controller.file }
        if wordRect != controller.wordRect { wordRect = controller.wordRect }
        if controller.phase == .idle {
            origin = nil
            revision = nil
            hoverStart = nil
            if source != nil { source = nil }
        }
    }
}

extension ShellDebugModel {
    /// Escape in the editor: closes a shown data tip first.
    public func closeDataTipOnEscape() -> Bool { dataTips.escape() }
}
