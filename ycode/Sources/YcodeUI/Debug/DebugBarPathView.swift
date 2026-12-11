import AppKit
import YcodeIDECore

/// The paused debug bar's path as three pop-up menus, "<process> › Thread
/// <n> › <index> <function>" (parity inventory P-129, `DebugBarPathMenus`):
/// the thread menu shows another thread's stack, the frame menu selects a
/// frame as a click in the Debug navigator. Hidden while running.
@MainActor
final class DebugBarPathView: NSStackView {
    let processButton = DebugBarPathView.segment("process")
    let threadButton = DebugBarPathView.segment("thread")
    let frameButton = DebugBarPathView.segment("frame")
    private let frameSeparator = DebugBarPathView.chevron()
    private(set) var menus: DebugBarPathMenus?
    var onSelectThread: ((Int) -> Void)?
    var onSelectFrame: ((Int) -> Void)?
    /// A frame chosen in a thread's submenu: (thread, frame).
    var onSelectThreadFrame: ((Int, Int) -> Void)?

    init() {
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 0
        setViews([processButton, Self.chevron(), threadButton, frameSeparator, frameButton], in: .leading)
        for b in [threadButton, frameButton] {
            b.target = self
            b.action = #selector(chosen(_:))
        }
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Debug path")
        // §8: the frame path's help.
        toolTip = DebugBarTable.pathHelp
        for b in [processButton, threadButton, frameButton] { b.toolTip = DebugBarTable.pathHelp }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The segments' font: the bar's labels (11 points).
    static let fontSize: CGFloat = 11

    static func segment(_ name: String) -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: true)
        b.isBordered = false
        b.font = .systemFont(ofSize: fontSize)
        (b.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        b.setAccessibilityLabel("Debug path \(name)")
        b.setContentHuggingPriority(.required, for: .horizontal)
        return b
    }

    static func chevron() -> NSTextField {
        let l = NSTextField(labelWithString: DebugBarPathMenus.separator.trimmingCharacters(in: .whitespaces))
        l.font = .systemFont(ofSize: fontSize)
        l.textColor = .tertiaryLabelColor
        l.alignment = .center
        l.widthAnchor.constraint(equalToConstant: 14).isActive = true
        return l
    }

    func apply(_ m: DebugBarPathMenus?) {
        guard m != menus else { return }
        menus = m
        isHidden = m == nil
        guard let m else { return }
        Self.fill(processButton, title: m.process, items: [.init(title: m.process, id: 0, checked: true)], tag: 0)
        Self.fill(threadButton, title: m.thread, items: m.threads, tag: 1)
        // §8: each thread row has a thread icon and a submenu chevron (the
        // submenu is the thread's stack).
        for (item, thread) in zip(threadButton.itemArray.dropFirst(), m.threads) {
            item.image = NSImage(systemSymbolName: DebugBarTable.threadMenuSymbol, accessibilityDescription: "Thread")
            item.submenu = threadSubmenu(thread)
        }
        Self.fill(frameButton, title: m.frame, items: m.frames, tag: 2)
        frameButton.isHidden = m.frame.isEmpty
        frameSeparator.isHidden = m.frame.isEmpty
        setAccessibilityValue(m.text)
    }

    /// A pull-down's first item is its title; the others are the choices,
    /// the current one checked.
    static func fill(_ b: NSPopUpButton, title: String, items: [DebugBarPathMenus.Item], tag: Int) {
        // Items go in through the menu: `addItem(withTitle:)` drops an item
        // whose title is already there (the title item repeats one).
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        for i in items {
            let item = NSMenuItem(title: i.title, action: nil, keyEquivalent: "")
            item.tag = i.id
            item.state = i.checked ? .on : .off
            menu.addItem(item)
        }
        b.menu = menu
        b.tag = tag
        b.sizeToFit()
    }

    /// A thread's stack as its submenu; "Loading…" until it is read.
    func threadSubmenu(_ thread: DebugBarPathMenus.Item) -> NSMenu {
        let menu = NSMenu(title: thread.title)
        menu.autoenablesItems = false
        if thread.children.isEmpty {
            let wait = NSMenuItem(title: DebugBarTable.threadStackLoading, action: nil, keyEquivalent: "")
            wait.isEnabled = false
            menu.addItem(wait)
        }
        for f in thread.children {
            let item = NSMenuItem(title: f.title, action: #selector(threadFrameChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = f.id
            item.representedObject = thread.id
            item.state = f.checked ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc func threadFrameChosen(_ item: NSMenuItem) {
        guard let thread = item.representedObject as? Int, item.state != .on else { return }
        onSelectThreadFrame?(thread, item.tag)
    }

    /// Chooses a frame in a thread's submenu by titles (tests).
    func choose(frame: String, inThread thread: String) {
        guard let t = threadButton.itemArray.dropFirst().first(where: { $0.title == thread }),
              let f = t.submenu?.items.first(where: { $0.title == frame }) else { return }
        threadFrameChosen(f)
    }

    @objc func chosen(_ sender: NSPopUpButton) {
        guard let item = sender.selectedItem, sender.indexOfSelectedItem > 0 else { return }
        if sender === threadButton { onSelectThread?(item.tag) } else { onSelectFrame?(item.tag) }
    }

    /// Chooses a thread's or frame's item by title (tests).
    func choose(_ title: String, in button: NSPopUpButton) {
        guard let i = button.itemArray.indices.dropFirst().first(where: { button.itemArray[$0].title == title }) else { return }
        button.selectItem(at: i)
        chosen(button)
    }
}
