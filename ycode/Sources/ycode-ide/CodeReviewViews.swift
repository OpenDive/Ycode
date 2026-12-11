import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell

/// Code Review's controls in the debug bar (P-067, P-135; the AppKit
/// `CodeReviewBar`): "‹ n changes ›", then the left source, the swap
/// glyph and the right source. Shown only while Code Review is on.
struct CodeReviewBarView: View {
    var model: WorkspaceShellModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let r = model.codeReview
        if r.isOn {
            let c = ShellColors(scheme)
            HStack(spacing: 6) {
                Button { model.stepReviewChange(forward: false) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)).foregroundStyle(c.barIcon)
                }
                .buttonStyle(.plain).help("Previous Change").disabled(r.changes.isEmpty)
                .shellTarget("review previous")
                Text(verbatim: r.stepperTitle).font(ShellFonts.small).foregroundStyle(c.label).lineLimit(1).fixedSize()
                    .shellTarget("review count")
                Button { model.stepReviewChange(forward: true) } label: {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(c.barIcon)
                }
                .buttonStyle(.plain).help("Next Change").disabled(r.changes.isEmpty)
                .shellTarget("review next")
                Rectangle().fill(c.separator).frame(width: 1, height: 14)
                Text(verbatim: r.leftSource.title).font(ShellFonts.small).foregroundStyle(c.label).lineLimit(1).fixedSize()
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 10)).foregroundStyle(c.barIcon)
                Text(verbatim: r.rightSource.title).font(ShellFonts.small).foregroundStyle(c.label).lineLimit(1).fixedSize()
                    .shellTarget("review right source")
            }
            .shellTarget("review bar")
        }
    }
}

/// The assistant pane's mode pop-up at the start of its jump bar (P-067;
/// the AppKit assistant's): every mode in the reference's groups, the
/// unavailable ones disabled, the current one checked.
struct AssistantModeMenu: View {
    var model: WorkspaceShellModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = ShellColors(scheme)
        let off = model.disabledAssistantModeTitles
        let current = model.assistantModeTitle
        Menu {
            ForEach(Array(AssistantModeCatalog.groups.enumerated()), id: \.offset) { i, group in
                if i > 0 { Divider() }
                ForEach(group, id: \.self) { title in
                    Toggle(isOn: Binding(get: { title == current }, set: { _ in model.setAssistantMode(title: title) })) {
                        Label(title, systemImage: AssistantModeCatalog.glyph(title))
                    }
                    .disabled(off.contains(title))
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: AssistantModeCatalog.glyph(current)).font(.system(size: 11))
                Text(verbatim: current).font(ShellFonts.small).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .semibold))
            }
            .foregroundStyle(c.label)
            .fixedSize()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Assistant mode")
        .shellTarget("assistant mode")
    }
}

/// The change bar's menu (P-135): Show Change, Stage Change, Discard
/// Change at the bar the pointer pressed, opened from code.
struct ChangeBarMenuLayer: View {
    var model: WorkspaceShellModel
    let controller: SourceEditorController
    @State private var trigger = MenuTrigger()

    var body: some View {
        ZStack(alignment: .topLeading) {
            menu
            AuthorsDetailsAnchor(model: model, controller: controller)   // P-073 (CommitDetailsPopoverView.swift)
        }
    }

    @ViewBuilder var menu: some View {
        let r = model.codeReview
        let line = r.menuLine ?? 1
        let items = model.changeBarItems(line: line)
        GeometryReader { _ in
            Menu {
                ForEach(items, id: \.title) { item in
                    Button(item.title) { model.performChangeBarAction(item.action, line: line) }.disabled(!item.isEnabled)
                }
            } label: { Color.clear.frame(width: 1, height: 1) }
            .menuStyle(.borderlessButton)
            .menuTrigger(trigger)
            .frame(width: 1, height: 1)
            .offset(x: CGFloat(EditorAnnotationLook.changeBarX), y: controller.lineTop(line - 1) - controller.top + controller.lineHeight - 4)
        }
        .allowsHitTesting(false)
        // After the menu is rebuilt with the pressed bar's items: the
        // change runs before the new body's menu is connected.
        .onChange(of: r.menuRequests) { _, _ in
            let t = trigger
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 60_000_000)   // about four frames
                t.open()
            }
        }
    }
}

/// The source editor's change-bar column and Authors column: a press on
/// a change bar opens its menu instead of moving the caret (P-135); a
/// press on an Authors block opens its commit's details popover (P-073).
@MainActor
enum EditorColumnsClick {
    static func handle(_ p: CGPoint, controller c: SourceEditorController, model: WorkspaceShellModel) -> Bool {
        guard c.document.path == model.document?.path, let line = c.lineNumber(at: p) else { return false }
        if model.authors.isShown, p.x >= c.viewport.width - CGFloat(AuthorsColumn.width), let e = model.authors.entry(atLine: line) {
            model.authors.select(e)
            Task { await model.openAuthorDetails(line: line) }   // the commit details popover
            return true
        }
        let right = CGFloat(EditorAnnotationLook.changeBarX + EditorAnnotationLook.changeBarWidth) + 3
        guard p.x >= 0, p.x <= right else { return false }
        return model.openChangeBarMenu(line: line)
    }

    /// The Authors block under the pointer (its hover fill).
    static func hover(_ phase: HoverPhase, controller c: SourceEditorController, model: WorkspaceShellModel) {
        guard model.authors.isShown else { return }
        var line: Int?
        if case .active(let p) = phase, p.x >= c.viewport.width - CGFloat(AuthorsColumn.width),
           let n = c.lineNumber(at: p), let e = model.authors.entry(atLine: n) {
            line = e.firstLine
        }
        if model.authors.hoveredLine != line { model.authors.hoveredLine = line }
    }
}
