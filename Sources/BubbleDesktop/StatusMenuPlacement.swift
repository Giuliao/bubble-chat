import AppKit

public enum StatusMenuPlacement {
    /// Give the native menu a known lower bound *before* its first tracking session.
    @MainActor public static func prepare(_ menu: NSMenu) -> CGFloat {
        let font = menu.font ?? NSFont.menuFont(ofSize: 0)
        let widest = menu.items.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let width = max(ceil(widest) + 40, 144)
        menu.minimumWidth = width
        menu.update()
        return max(width, menu.size.width)
    }

    /// A status item is hosted by the system. Its proxy window may still be at an old
    /// position on the first action. Only correct the proxy when an actual mouse click
    /// disagrees; keyboard/AX actions never anchor to wherever the pointer happens to be.
    public static func resolveButton(reported: CGRect, pointer: CGPoint?, localHit: CGPoint?) -> CGRect {
        guard let p = pointer, !reported.insetBy(dx: -1, dy: -1).contains(p) else { return reported }
        let bounds = CGRect(origin: .zero, size: reported.size)
        let hit = localHit.flatMap { bounds.contains($0) ? $0 : nil } ?? CGPoint(x: reported.width/2, y: reported.height/2)
        return CGRect(x: p.x - hit.x, y: p.y - hit.y, width: reported.width, height: reported.height)
    }

    /// NSMenu.popUp with a nil view consumes a top-leading menu corner in screen points (not pixels).
    public static func anchor(button: CGRect, menuWidth: CGFloat, usable: CGRect, rtl: Bool) -> CGPoint {
        let width = min(max(0, menuWidth), usable.width)
        let left = min(max(button.midX - width / 2, usable.minX), usable.maxX - width)
        return CGPoint(x: rtl ? left + width : left, y: button.minY - 1)
    }
}
