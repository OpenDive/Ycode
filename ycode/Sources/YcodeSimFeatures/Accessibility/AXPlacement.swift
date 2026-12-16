// A letterboxed app's snapshot in the device's coordinates
// (docs/beta7/b7-simfix.md §1).
//
// An app the system runs in a compatibility size (a 375x667 pt screen on a
// wider panel) sees a screen of that size: the UI agent's frames are in it.
// The panel shows that screen centred, one point per point, with black
// margins; touches go to the panel's points. `placed` moves every frame by
// the margins and makes the panel the snapshot's screen, so a frame's centre
// is where a touch hits it and any point on the panel can be addressed.

import Foundation

extension AXSnapshot {
    /// The snapshot on a panel of `panelWidth` x `panelHeight` points
    /// (portrait, as the HID input takes touches). Unchanged when the app's
    /// screen is the panel's size (within half a point), larger, or the
    /// panel is unknown (zero).
    public func placed(onPanelWidth panelWidth: Double, height panelHeight: Double) -> AXSnapshot {
        let w = screen.width, h = screen.height
        guard panelWidth > 0, panelHeight > 0, w > 0, h > 0,
              w <= panelWidth + 0.5, h <= panelHeight + 0.5,
              panelWidth - w > 0.5 || panelHeight - h > 0.5 else { return self }
        let dx = (panelWidth - w) / 2, dy = (panelHeight - h) / 2
        var s = self
        s.elements = elements.map { $0.moved(dx: dx, dy: dy) }
        s.screen = AXScreen(width: panelWidth, height: panelHeight, scale: screen.scale, orientation: screen.orientation,
                            appFrame: AXFrame(x: dx, y: dy, width: w, height: h))
        s.notes.append("\(app.name ?? app.bundleID) runs letterboxed: its \(AXFrame.number(w))x\(AXFrame.number(h)) pt screen is centred on the "
                       + "\(AXFrame.number(panelWidth))x\(AXFrame.number(panelHeight)) pt display; frames and points are the display's")
        return s
    }
}

extension AXElement {
    /// The element and its children moved by (dx, dy).
    func moved(dx: Double, dy: Double) -> AXElement {
        var e = self
        if !e.frame.isEmpty || e.frame.x != 0 || e.frame.y != 0 {
            e.frame = AXFrame(x: frame.x + dx, y: frame.y + dy, width: frame.width, height: frame.height)
        }
        e.children = children.map { $0.moved(dx: dx, dy: dy) }
        return e
    }
}
