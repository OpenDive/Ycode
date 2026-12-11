import Foundation

extension AccountsPage {
    /// Rows other kinds of account add after the App Store Connect API keys:
    /// the Apple Accounts Ycode is signed in to (B7-APPLEID; `YcodeAppleID`
    /// sets this when an IDE's Accounts pane starts). Empty by default.
    public nonisolated(unsafe) static var extraRows: @Sendable () -> [Row] = { [] }
}
