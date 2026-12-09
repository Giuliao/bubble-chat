import CoreGraphics

/// NSMenu.popUp with a nil view consumes a top-leading menu corner in screen points (not pixels).
public enum StatusMenuPlacement {
    public static func anchor(button: CGRect, menuWidth: CGFloat, usable: CGRect, rtl: Bool) -> CGPoint {
        let width = min(max(0, menuWidth), usable.width)
        let left = min(max(button.midX - width / 2, usable.minX), usable.maxX - width)
        return CGPoint(x: rtl ? left + width : left, y: button.minY - 1)
    }
}
