import AppKit

public enum StatusMenuPlacement {
    @MainActor public static func attach(_ menu: NSMenu, to item: NSStatusItem) {
        // Prime the menu width before the first click. The status item itself owns
        // anchoring and tracking, including when a different app owns the full-screen Space.
        prepare(menu)
        item.menu = menu
    }

    // An expanded-interface callback can arrive without the original NSEvent.
    // Only accept pointer samples in a display's menu bar, never one over its content.
    static func openingPoint(event: CGPoint?, cursor: CGPoint, keyboard: Bool, screens: [CGRect], barHeight: CGFloat) -> CGPoint? {
        guard !keyboard else { return nil }
        return [event, cursor].compactMap { $0 }.first { point in
            screens.contains { screen in
                screen.contains(point) && point.y >= screen.maxY - barHeight
            }
        }
    }

    static func hitFrame(icon: CGRect, click: CGPoint?) -> CGRect {
        guard let click, !icon.insetBy(dx: -2, dy: -2).contains(click) else { return icon }
        return CGRect(x: click.x - icon.width / 2, y: click.y - icon.height / 2, width: icon.width, height: icon.height)
    }

    static func overlayFrame(icon: CGRect, click: CGPoint?, size: CGSize, screen: CGRect, usable: CGRect) -> CGRect {
        let hit = click.flatMap { screen.contains($0) && !icon.insetBy(dx: -2, dy: -2).contains($0) ? $0 : nil }
        let centerX = hit?.x ?? icon.midX
        let top = hit.map { $0.y - max(8, icon.height / 2) } ?? icon.minY
        let left = min(max(centerX - size.width / 2, usable.minX + 4), usable.maxX - size.width - 4)
        // In full screen visibleFrame may include the auto-hidden menu bar, or
        // reserve its height even after it animates away. Stay below the icon in both cases.
        let y = max(usable.minY + 4, min(top - 4, usable.maxY - 4) - size.height)
        return CGRect(origin: CGPoint(x: left, y: y), size: size)
    }

    @MainActor static func prepare(_ menu: NSMenu) {
        let font = menu.font ?? NSFont.menuFont(ofSize: 0)
        let widest = menu.items.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        menu.minimumWidth = max(menu.minimumWidth, ceil(widest) + 40, 144)
        menu.update()
    }
}
