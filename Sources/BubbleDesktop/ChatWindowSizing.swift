import CoreGraphics

public enum ChatWindowSizing {
    public static let minimum = CGSize(width: 386, height: 280)
    public static let cornerRadius: CGFloat = 18
    public static let composerInset: CGFloat = 10
    public static let composerCornerRadius: CGFloat = 12
    public static let titleHeight: CGFloat = 48
    public static let titleActionsWidth: CGFloat = 120
    private static let resizeEdge: CGFloat = 5

    public static func clampedSize(_ size: CGSize) -> CGSize {
        CGSize(width: max(minimum.width, size.width), height: max(minimum.height, size.height))
    }

    /// Keep the top-left corner anchored when a proposed frame would be too small.
    public static func clampedFrame(_ frame: CGRect) -> CGRect {
        let size = clampedSize(frame.size)
        return CGRect(x: frame.origin.x, y: frame.origin.y + frame.height - size.height,
                      width: size.width, height: size.height)
    }

    public static func bottomRightFrame(from frame: CGRect, delta: CGPoint) -> CGRect {
        let size = clampedSize(CGSize(width: frame.width + delta.x, height: frame.height - delta.y))
        return CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// Coordinates are in the borderless window's unflipped content area (origin at bottom-left).
    public static func canDragTitle(at point: CGPoint, in size: CGSize) -> Bool {
        point.x >= resizeEdge && point.x < size.width - titleActionsWidth &&
            point.y >= size.height - titleHeight && point.y < size.height - resizeEdge
    }
}
