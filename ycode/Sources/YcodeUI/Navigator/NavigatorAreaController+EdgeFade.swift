import AppKit
import QuartzCore
import YcodeIDECore

/// B7-F15 (item 2): the rows pass under the bottom bar's glass capsules
/// (`liquid-glass.md` §8.4), but a row's text must not read as text in the
/// filter field: the recheck saw a frame named "_NSEventThread" behind the
/// Debug navigator's capsule, as if typed into it. The rows fade out at the
/// bar instead (the soft scroll edge effect the HIG describes for content
/// under bars): fully hidden behind the field's text, fully shown again
/// just above the capsule, where the last row stops when scrolled to the end
/// (the bottom content inset is the capsule's height plus 2).
extension NavigatorAreaController {
    /// The fade's ends above the scroll view's bottom (the capsule's
    /// bottom), as fractions of the capsule's height: hidden up to
    /// `hiddenTo`, shown from `shownFrom` (plus `shownGap` points).
    static let edgeFadeHiddenTo: CGFloat = 0.8
    static let edgeFadeShownGap: CGFloat = 2

    /// The rows' opacity `y` points above the scroll view's bottom edge
    /// while they pass under the bars (1 otherwise).
    public func bottomEdgeFadeAlpha(atHeight y: CGFloat) -> CGFloat {
        guard let r = bottomEdgeFadeRange else { return 1 }
        if y <= r.lowerBound { return 0 }
        if y >= r.upperBound { return 1 }
        return (y - r.lowerBound) / (r.upperBound - r.lowerBound)
    }

    /// Where the rows fade (points above the scroll view's bottom), nil
    /// while they do not pass under the bars.
    var bottomEdgeFadeRange: ClosedRange<CGFloat>? {
        guard GlassBars.enabled, underBarsScroll.first?.isActive == true else { return nil }
        let h = Self.bottomCapsuleHeight
        return (h * Self.edgeFadeHiddenTo)...(h + Self.edgeFadeShownGap)
    }

    /// Masks the scroll view so rows fade out under the bottom bar.
    func updateBottomEdgeFade() {
        let scroll = scrollView
        guard let range = bottomEdgeFadeRange, scroll.bounds.height > range.upperBound else {
            scroll.layer?.mask = nil
            return
        }
        scroll.wantsLayer = true
        guard let layer = scroll.layer else { return }
        let mask = (layer.mask as? CAGradientLayer) ?? CAGradientLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = layer.bounds
        let h = layer.bounds.height
        // Unit positions from the layer's bottom (start) to its top (end);
        // a flipped layer counts from its top.
        let bottomUp = !layer.isGeometryFlipped && !scroll.isFlipped
        mask.startPoint = CGPoint(x: 0.5, y: bottomUp ? 0 : 1)
        mask.endPoint = CGPoint(x: 0.5, y: bottomUp ? 1 : 0)
        mask.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor]
        mask.locations = [0, range.lowerBound / h, range.upperBound / h, 1].map { NSNumber(value: Double($0)) }
        if layer.mask !== mask { layer.mask = mask }
        CATransaction.commit()
    }
}
