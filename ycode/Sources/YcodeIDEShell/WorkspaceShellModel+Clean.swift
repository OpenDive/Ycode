import Foundation
import YcodeBuild
import YcodeIDECore

/// Product ▸ Clean Build Folder… on the Linux IDE, as the macOS IDE's
/// `confirmCleanBuildFolder` (P-130, L-157; `CleanBuildFolderPrompt`): ⇧⌘K
/// asks, "Clean" cleans; Clean Build Folder Immediately (⌥⇧⌘K) does not ask.
extension WorkspaceShellModel {
    public func askCleanBuildFolder() {
        guard !isBusy else { return }
        menuCoverage.cleanBuildFolder = CleanBuildFolderPrompt.title(scheme: scheme ?? session.model.displayName)
    }

    /// The question answered; true when the clean started.
    @discardableResult
    public func answerCleanBuildFolder(clean: Bool) -> Bool {
        guard menuCoverage.cleanBuildFolder != nil else { return false }
        menuCoverage.cleanBuildFolder = nil
        guard clean else { return false }
        cleanBuildFolderImmediately()
        return true
    }

    public func cleanBuildFolderImmediately() {
        Task { await build(.clean) }
    }
}

extension WorkspaceShellModel {
    /// P-209: Build, Run and Test show in the toolbar in the command's own
    /// event, when the files are saved (a save that needs the user stops
    /// the command in `build`, `run` and `runTests`).
    func noteStarting(_ action: BuildRequest.Action) {
        guard !isBusy, saveAllBeforeBuilding() else { return }
        if action == .test {
            session.noteTestStarting()
        } else {
            session.noteToolActivity(.building(BuildStartTiming.acceptedText(action)))
        }
    }
}
