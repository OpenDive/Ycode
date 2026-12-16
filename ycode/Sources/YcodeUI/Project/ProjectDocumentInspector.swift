import AppKit
import YcodeIDECore
import YcodeProject

/// The file inspector's Project Document section for a `.xcodeproj`
/// (reference-ui-3.md §1.13): Compatibility, Encoding (Minimize Project
/// References), Decoding (Strictly Validate), Organization, Class Prefix.
@MainActor
enum ProjectDocumentInspector {
    static var compatibilityTitles: [String] { ProjectDocumentInspectorModel.compatibilityMenuTitles }

    /// Applies an edit to the project file and writes it back.
    static func edit(_ xcodeproj: URL, _ change: (inout ProjectEditorModel) -> Void) throws {
        try ProjectDocumentInspectorModel.edit(xcodeproj, change)
    }

    /// An edit applier: the window's (P-090), else the file itself.
    typealias Apply = (URL, (inout ProjectEditorModel) -> Void) -> Void

    /// Target of the section's controls; kept alive by the controls.
    @MainActor final class Writer: NSObject, NSTextFieldDelegate {
        let url: URL
        let apply: Apply
        init(url: URL, apply: Apply?) {
            self.url = url
            self.apply = apply ?? { u, change in try? ProjectDocumentInspector.edit(u, change) }
        }
        @objc func compatibilityChosen(_ p: NSPopUpButton) {
            guard let t = p.titleOfSelectedItem else { return }
            apply(url) { $0.setCompatibility(t) }
        }
        @objc func minimizeToggled(_ b: NSButton) {
            let on = b.state == .on
            apply(url) { $0.setMinimizeProjectReferences(on) }
        }
        /// Organization and Class Prefix are written when editing ends.
        func controlTextDidEndEditing(_ n: Notification) {
            guard let f = n.object as? NSTextField else { return }
            let v = f.stringValue
            switch f.identifier?.rawValue {
            case "projectOrganization": apply(url) { $0.setOrganization(v) }
            case "projectClassPrefix": apply(url) { $0.setClassPrefix(v) }
            default: break
            }
        }
    }
    nonisolated(unsafe) static var writerKey: UInt8 = 0

    /// The section's values read from the project file, or nil.
    static func section(for xcodeproj: URL) -> ProjectEditorModel.ProjectDocumentSection? {
        ProjectDocumentInspectorModel.section(of: xcodeproj)
    }

    /// (label, control) rows; controls keyed by label in `controls`.
    static func rows(for xcodeproj: URL, controls: inout [String: NSView], apply: Apply? = nil) -> [(String, NSView)] {
        guard let s = section(for: xcodeproj) else { return [] }
        let writer = Writer(url: xcodeproj, apply: apply)
        let compat = NSPopUpButton(frame: .zero, pullsDown: false)
        compat.controlSize = .small
        compat.autoenablesItems = false
        for item in ProjectDocumentInspectorModel.compatibilityMenu(current: s.compatibility) {
            compat.addItem(withTitle: item.title)
            compat.lastItem?.isEnabled = item.enabled
        }
        compat.selectItem(withTitle: s.compatibility)
        compat.target = writer
        compat.action = #selector(Writer.compatibilityChosen(_:))
        let minimize = NSButton(checkboxWithTitle: "Minimize Project References", target: writer, action: #selector(Writer.minimizeToggled(_:)))
        for c in [compat, minimize] as [NSView] { objc_setAssociatedObject(c, &writerKey, writer, .OBJC_ASSOCIATION_RETAIN) }
        minimize.state = s.minimizeProjectReferences ? .on : .off
        let strict = NSButton(checkboxWithTitle: "Strictly Validate", target: nil, action: nil)
        strict.state = s.strictlyValidate ? .on : .off
        let org = NSTextField(string: s.organization)
        let prefix = NSTextField(string: s.classPrefix)
        org.identifier = .init("projectOrganization")
        prefix.identifier = .init("projectClassPrefix")
        for c in [minimize, strict] { c.controlSize = .small; c.font = .systemFont(ofSize: 11) }
        for f in [org, prefix] {
            f.font = .systemFont(ofSize: 11)
            f.widthAnchor.constraint(equalToConstant: 140).isActive = true
            f.delegate = writer
            objc_setAssociatedObject(f, &writerKey, writer, .OBJC_ASSOCIATION_RETAIN)
        }
        let rows: [(String, NSView)] = [("Compatibility", compat), ("Encoding", minimize), ("Decoding", strict),
                                        ("Organization", org), ("Class Prefix", prefix)]
        for (k, v) in rows { controls[k] = v }
        return rows
    }
}
