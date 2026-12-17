import AppKit

/// AppKit composites this cursor independently of the panel's transparent background.
@MainActor enum ChatResizeCursor {
    private static let side: CGFloat = 24
    private static let hotSpot = CGPoint(x: side / 2, y: side / 2)
    private static let horizontal = make(angle: 0)
    private static let vertical = make(angle: .pi / 2)
    private static let rising = make(angle: .pi / 4)
    private static let falling = make(angle: -.pi / 4)

    private static let systemLook: [ChatWindowSizing.ResizeEdge: NSCursor] = {
        guard #available(macOS 15.0, *) else { return [:] }
        return Dictionary(uniqueKeysWithValues: ChatWindowSizing.ResizeEdge.allCases.map { edge in
            let position: NSCursor.FrameResizePosition
            switch edge {
            case .left: position = .left
            case .right: position = .right
            case .top: position = .top
            case .bottom: position = .bottom
            case .topLeft: position = .topLeft
            case .topRight: position = .topRight
            case .bottomLeft: position = .bottomLeft
            case .bottomRight: position = .bottomRight
            }
            let original = NSCursor.frameResize(position: position, directions: .all)
            // Use the original artwork and hotspot, but not the window frame's automatic cursor.
            let cursor = NSCursor(image: original.image, hotSpot: original.hotSpot)
            return (edge, cursor)
        })
    }()

    static func forEdge(_ edge: ChatWindowSizing.ResizeEdge) -> NSCursor {
        if let cursor = systemLook[edge] { return cursor }
        // These macOS releases have no public API for the diagonal window cursor image.
        let direction = edge.direction
        if direction.y == 0 { return horizontal }
        if direction.x == 0 { return vertical }
        return direction.x * direction.y > 0 ? rising : falling
    }

    private static func make(angle: CGFloat) -> NSCursor {
        let image = NSImage(size: CGSize(width: side, height: side))
        image.isTemplate = false
        for scale in [1, 2] {
            if let bitmap = bitmap(angle: angle, scale: scale) { image.addRepresentation(bitmap) }
        }
        return NSCursor(image: image, hotSpot: hotSpot)
    }

    private static func bitmap(angle: CGFloat, scale: Int) -> NSBitmapImageRep? {
        let pixels = Int(side) * scale
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.translateBy(x: hotSpot.x, y: hotSpot.y)
        context.rotate(by: angle)
        let arrow = CGMutablePath()
        arrow.move(to: CGPoint(x: -8, y: 0)); arrow.addLine(to: CGPoint(x: 8, y: 0))
        arrow.move(to: CGPoint(x: -4, y: 4)); arrow.addLine(to: CGPoint(x: -8, y: 0)); arrow.addLine(to: CGPoint(x: -4, y: -4))
        arrow.move(to: CGPoint(x: 4, y: 4)); arrow.addLine(to: CGPoint(x: 8, y: 0)); arrow.addLine(to: CGPoint(x: 4, y: -4))
        context.setLineJoin(.round); context.setLineCap(.round)
        for (width, ink) in [(4.5, CGColor(gray: 1, alpha: 1)), (2.5, CGColor(gray: 0.08, alpha: 1))] {
            context.setStrokeColor(ink)
            context.setLineWidth(width)
            context.addPath(arrow); context.strokePath()
        }
        guard let rendered = context.makeImage() else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: rendered)
        bitmap.size = CGSize(width: side, height: side)
        return bitmap
    }
}
