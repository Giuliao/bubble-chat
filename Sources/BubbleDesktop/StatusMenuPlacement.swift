import AppKit

public enum StatusMenuPlacement {
    @MainActor public static func attach(_ menu: NSMenu, to item: NSStatusItem) {
        // Prime the menu width before the first click. The status item itself owns
        // anchoring and tracking, including when a different app owns the full-screen Space.
        prepare(menu)
        item.menu = menu
    }

    @MainActor static func prepare(_ menu: NSMenu) {
        let font = menu.font ?? NSFont.menuFont(ofSize: 0)
        let widest = menu.items.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        menu.minimumWidth = max(menu.minimumWidth, ceil(widest) + 40, 144)
        menu.update()
    }
}
