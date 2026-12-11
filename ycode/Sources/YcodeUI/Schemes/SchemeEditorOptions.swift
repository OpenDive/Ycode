import AppKit
import YcodeIDECore
import YcodeWorkspace

/// A control that reports its own changes to a closure (the scheme
/// editor's bound rows).
@MainActor
final class SchemeOptionButton: NSButton {
    var onChange: ((NSButton) -> Void)?

    static func checkbox(_ title: String, on: Bool, _ change: @escaping (Bool) -> Void) -> SchemeOptionButton {
        let b = SchemeOptionButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = on ? .on : .off
        b.target = b
        b.action = #selector(fire)
        b.onChange = { change($0.state == .on) }
        return b
    }

    static func radio(_ title: String, on: Bool, _ choose: @escaping () -> Void) -> SchemeOptionButton {
        let b = SchemeOptionButton(radioButtonWithTitle: title, target: nil, action: nil)
        b.state = on ? .on : .off
        b.target = b
        b.action = #selector(fire)
        b.onChange = { _ in choose() }
        return b
    }

    @objc func fire() { onChange?(self) }
}

@MainActor
final class SchemeOptionPopUp: NSPopUpButton {
    var onChoose: ((Int) -> Void)?

    convenience init(_ titles: [String], selected: Int, _ choose: @escaping (Int) -> Void) {
        self.init(frame: .zero, pullsDown: false)
        addItems(withTitles: titles)
        selectItem(at: selected)
        target = self
        action = #selector(fire)
        onChoose = choose
    }

    @objc func fire() { onChoose?(indexOfSelectedItem) }
}

@MainActor
final class SchemeOptionField: NSTextField, NSTextFieldDelegate {
    var onCommit: ((String) -> Void)?

    convenience init(_ value: String, placeholder: String, _ commit: @escaping (String) -> Void) {
        self.init(string: value)
        placeholderString = placeholder
        onCommit = commit
        delegate = self
    }

    func controlTextDidEndEditing(_ obj: Notification) { onCommit?(stringValue) }
}
