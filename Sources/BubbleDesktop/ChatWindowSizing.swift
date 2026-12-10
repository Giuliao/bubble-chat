import CoreGraphics

public enum ChatWindowSizing {
    public static let minimum = CGSize(width: 386, height: 280)

    /// For a bottom-right drag, keep the opposite corner anchored even at the size limit.
    public static func bottomRightFrame(from frame: CGRect, delta: CGPoint) -> CGRect {
        let width = max(minimum.width, frame.width + delta.x)
        let height = max(minimum.height, frame.height - delta.y)
        return CGRect(x: frame.minX, y: frame.maxY - height, width: width, height: height)
    }
}
