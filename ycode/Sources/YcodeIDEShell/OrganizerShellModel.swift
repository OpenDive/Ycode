import Foundation
import Observation
import YcodeCodeSigner
import YcodeIDECore
import YcodeXcodebuild

/// The Linux IDE's Organizer window (Window ▸ Organizer): the core's
/// `OrganizerState` over the archives folder ycodebuild writes, for the
/// views to draw. See `specs/ide/organizer.md`.
///
/// Distribute App and Validate App open the shared sheet
/// (`DistributionShellModel`) for iOS-family archives
/// (`specs/ide/distribution.md`); macOS archives keep the button disabled.
@MainActor
@Observable
public final class OrganizerShellModel {
    /// Where the archives are (`~/Library/Developer/Xcode/Archives`, where
    /// `ycodebuild archive` puts them; tests pass their own).
    public var archivesDirectory: URL
    public private(set) var state = OrganizerState()
    /// Shows a file or folder in the desktop's file manager (the view
    /// layer installs it; tests record the calls).
    @ObservationIgnored public var revealInFiles: (URL) -> Void = { _ in }
    /// The archive the last Show in Files asked for.
    public private(set) var lastRevealed: URL?

    public init(archivesDirectory: URL = Organizer.defaultArchivesDirectory) {
        self.archivesDirectory = archivesDirectory
    }

    /// Reads the archives folder again (the window's appearance and Reload).
    public func reload() {
        state.load(Organizer.archives(in: archivesDirectory), statuses: statuses)
    }

    /// Selects the archive at a path, switching to its application.
    public func select(archiveAt url: URL) {
        reload()
        state.select(archiveAt: url)
    }

    /// Selects a row of the list (headings select nothing).
    public func selectRow(_ row: Int?) { state.selectRow(row) }

    public func chooseApp(_ app: String) { state.chooseApp(app) }

    public func showPage(_ page: String, section: String) {
        state.notificationsShown = false
        state.showPage(page, section: section)
    }

    public func goBack() { state.moveInHistory(-1) }
    public func goForward() { state.moveInHistory(1) }

    public func toggleNotifications() { state.notificationsShown.toggle() }
    public func hideNotifications() { state.notificationsShown = false }

    /// Distribute App: iOS, tvOS, watchOS and visionOS archives.
    public var canDistribute: Bool { state.selected?.isDeviceApp == true }
    public var canValidate: Bool { state.canValidate }

    /// The Distribute App / Validate App sheet while it is shown.
    public private(set) var distribution: DistributionShellModel?
    /// The runner the sheet uses (tests and walks give a throwaway identity
    /// and a mock App Store Connect). The default reads the user's
    /// identities and the key in Settings ▸ Accounts; URLSession is used
    /// only when the user presses Upload.
    @ObservationIgnored public var distributionRunner: () -> DistributionRunner = {
        let key = DistributionRunner.storedKey()
        return DistributionRunner(key: key, transport: key == nil ? nil : URLSessionTransport())
    }
    /// Where exports go (the user's home unless a folder is chosen).
    public var exportParent = URL(fileURLWithPath: NSHomeDirectory())
    /// Statuses of this run (`Exported`, `Uploaded`, `Validated`) by path.
    public private(set) var statuses: [String: String] = [:]
    /// The archive Delete Archive… asks about (the in-window confirmation).
    public private(set) var pendingDelete: ArchiveEntry?
    /// The output of the last Product ▸ Archive.
    public var lastArchiveOutput: String?
    /// The last error of a comment or delete (shown under the details).
    public private(set) var lastError: String?

    /// Opens the sheet for the selection.
    @discardableResult
    public func presentDistribution(_ mode: DistributionFlow.Mode = .distribute) -> DistributionShellModel? {
        guard let a = state.selected, a.isDeviceApp, let contents = ArchiveContents.read(a.url) else { return nil }
        let runner = distributionRunner()
        var flow = DistributionFlow(archive: contents, mode: mode)
        runner.prepare(&flow)
        let sheet = DistributionShellModel(flow: flow, runner: runner, exportParent: exportParent)
        sheet.onFinish = { [weak self] outcome in self?.distributionFinished(outcome, archive: a.url) }
        distribution = sheet
        return sheet
    }

    func distributionFinished(_ outcome: DistributionOutcome?, archive: URL) {
        distribution = nil
        let status: String
        switch outcome {
        case .exported?: status = DistributionValues.statusExported
        case .uploaded?: status = DistributionValues.statusUploaded
        case .validated?: status = DistributionValues.statusValidated
        default: return
        }
        statuses[archive.standardizedFileURL.path] = status
        state.mark(archive, status: status)
    }

    /// Saves the selection's comment (Info.plist `Comment`).
    @discardableResult
    public func setComment(_ text: String) -> Bool {
        guard let a = state.selected else { return false }
        do { try OrganizerArchiveActions.setComment(text, archive: a.url) } catch {
            lastError = error.description
            return false
        }
        lastError = nil
        state.setComment(a.url, text)
        return true
    }

    /// Moves an archive to the Trash (tests move it to a folder of their own).
    @ObservationIgnored public var trash: (URL) throws -> URL = { try OrganizerArchiveActions.trash($0) }

    /// Delete Archive…: asks first (`pendingDelete`), then `confirmDelete`.
    public func requestDelete(row: Int? = nil) {
        let r = row ?? state.selectedRow
        guard let r, state.rows.indices.contains(r), let a = state.rows[r].archive else { return }
        pendingDelete = a
    }

    public func cancelDelete() { pendingDelete = nil }

    /// Moves the archive asked about to the Trash. Returns where it went.
    @discardableResult
    public func confirmDelete() -> URL? {
        guard let a = pendingDelete else { return nil }
        pendingDelete = nil
        do {
            let moved = try trash(a.url)
            if state.selected?.url == a.url { state.selectRow(nil) }
            reload()
            return moved
        } catch {
            lastError = "\(error)"
            return nil
        }
    }

    /// Show in Files: the archive at a row (else the selection), selected
    /// in its folder. Returns it (nil: a heading or nothing selected).
    @discardableResult
    public func showInFiles(row: Int? = nil) -> URL? {
        let r = row ?? state.selectedRow
        guard let r, state.rows.indices.contains(r), let a = state.rows[r].archive else { return nil }
        lastRevealed = a.url
        revealInFiles(a.url)
        return a.url
    }
}
