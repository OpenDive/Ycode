// An Apple TV's on-screen remote in the Linux device window (b7-tvos;
// docs/beta7/b7-tvos.md §2.2): the shapes the macOS window draws
// (`TVRemoteGeometry.paints`), filled and stroked with the window's own
// primitives, the pressed control in the accent colour; the remote's
// buttons in the capsules and More Actions ▸ Show / Hide Remote.

import Foundation
import YcodeDeviceModel
import YcodeDisplayStream
import YcodeRemoteViewer

extension RemoteDeviceWindow {
    /// Draws the remote beside the TV picture (canvas units).
    func drawTVRemote() {
        guard let g = session.remoteGeometry else { return }
        for p in g.paints(pressed: session.remotePressed, dark: appearance == .dark) {
            switch p {
            case .fill(let pts, let color, let alpha):
                polygon(pts.map { ($0.x, $0.y) }, ViewerColor(color, alpha: Float(alpha)))
            case .stroke(let pts, let width, let closed, let color, let alpha):
                stroke(pts.map { ($0.x, $0.y) }, width, ViewerColor(color, alpha: Float(alpha)), closed: closed)
            }
        }
    }

    /// A capsule's remote button or Show / Hide Remote; false: not one.
    func performTV(_ c: DeviceCommand) -> Bool {
        if c == .toggleRemote {
            session.showsRemote.toggle()
            return true
        }
        guard let control = c.remoteControl, let b = TVRemote.button(named: control.rawValue) else { return false }
        if !session.pressRemote(b) { session.showNotice("This device does not take \(TVRemote.label(of: b))", seconds: 2) }
        return true
    }
}
