// An Apple TV's remote on the control socket (b7-tvos; docs/beta7/b7-tvos.md):
//
//   remote <button> [hold-ms]          one press of menu|tv|playPause|select|up|down|
//                                      left|right|volumeUp|volumeDown (aliases: back,
//                                      home, play, enter, ok), held `hold-ms` (default
//                                      100; up to 10000)
//   remote press <b1> <b2> …           presses in order, 350 ms apart (walks)
//   remote swipe up|down|left|right [n]  n arrow presses (default 1), 150 ms apart,
//                                      as the touch surface sends them
//   remote list                        the buttons and the usage pair each sends
//
// Every press goes through TVRemote's table (YcodeDisplayStream), the one the
// display stream's buttons use: keyboard-page pairs from the HID bundle's
// keyboard service (kind 2), the others from its buttons service (kind 3).
// `ycrun`'s `remote` verb and the viewers' on-screen remote send the same.

#if os(Linux) && arch(arm64)
import Foundation
import YcodeDisplayStream
import YcodeHostServices

enum TVRemoteCommand {
    static let verb = "remote"
    static let maxHold = 10_000
    static let maxPresses = 200

    /// The button a command word names.
    static func button(named word: String) -> DisplayButton? {
        switch word.lowercased() {
        case "back", "menu": .menu
        case "tv", "home": .tv
        case "play", "pause", "playpause", "play-pause": .playPause
        case "select", "enter", "ok", "click": .select
        case "up": .up
        case "down": .down
        case "left": .left
        case "right": .right
        case "volumeup", "volume-up": .volumeUp
        case "volumedown", "volume-down": .volumeDown
        default: nil
        }
    }

    /// One press: down, held, up. Nil when sent; else the error.
    static func press(_ button: DisplayButton, hold: Int, hid: HIDHostService) -> String? {
        guard let pair = TVRemote.usage(of: button) else { return "error: remote: no \(button.name) button" }
        func event(_ down: Bool) -> HIDHostService.Event {
            TVRemote.isKeyboard(pair) ? .key(usagePage: pair.page, usage: pair.usage, down: down)
                : .button(usagePage: pair.page, usage: pair.usage, down: down)
        }
        guard hid.send(event(true)) else { return "error: remote: the guest's HID bundle is not registered" }
        if hold > 0 { usleep(UInt32(hold) * 1000) }
        return hid.send(event(false)) ? nil : "error: remote: the release was not sent"
    }

    /// The reply to a `remote` command, or nil for another verb.
    static func handle(_ words: [String], hid: HIDHostService?, family: DeviceButtonTable.Family) -> String? {
        guard words.first == verb else { return nil }
        guard family == .tv else { return "error: remote: this device is not an Apple TV" }
        let usage = "remote <button> [hold-ms] | remote press <b>… | remote swipe up|down|left|right [n] | remote list"
        guard words.count >= 2 else { return "error: " + usage }
        if words[1] == "list" {
            return "ok " + TVRemote.onScreenButtons.compactMap { b in TVRemote.usage(of: b).map { "\(b.name)=\($0)" } }
                .joined(separator: " ")
        }
        guard let hid else { return "error: remote: this run has no HID bundle (--hid-bundle or --display-server)" }
        switch words[1] {
        case "press":
            let buttons = words.dropFirst(2).map(button(named:))
            guard !buttons.isEmpty, buttons.count <= maxPresses, buttons.allSatisfy({ $0 != nil }) else { return "error: " + usage }
            for (i, b) in buttons.compactMap({ $0 }).enumerated() {
                if i > 0 { usleep(350_000) }
                if let error = press(b, hold: 100, hid: hid) { return error }
            }
            return "ok remote press \(buttons.count)"
        case "swipe":
            guard (3...4).contains(words.count), let b = button(named: words[2]), [.up, .down, .left, .right].contains(b),
                  let n = words.count == 4 ? Int(words[3]) : 1, (1...maxPresses).contains(n) else { return "error: " + usage }
            for i in 0..<n {
                if i > 0 { usleep(150_000) }
                if let error = press(b, hold: 60, hid: hid) { return error }
            }
            return "ok remote swipe \(b.name) x \(n)"
        default:
            guard (2...3).contains(words.count), let b = button(named: words[1]),
                  let hold = words.count == 3 ? Int(words[2]) : 100, (0...maxHold).contains(hold) else { return "error: " + usage }
            if let error = press(b, hold: hold, hid: hid) { return error }
            return "ok remote \(b.name) \(TVRemote.usage(of: b).map(String.init(describing:)) ?? "") held \(hold) ms"
        }
    }
}
#endif
