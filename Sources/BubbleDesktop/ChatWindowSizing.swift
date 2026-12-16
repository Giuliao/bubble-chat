import CoreGraphics

public enum ChatWindowSizing {
    public static let minimum = CGSize(width: 386, height: 280)
    public static let titleHeight: CGFloat = 48
    public static let titleActionsWidth: CGFloat = 120
    static let resizeEdge: CGFloat = 5
    public static let resizeGripSide: CGFloat = 24

    enum ResizeEdge: CaseIterable {
        case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight

        var direction: CGPoint {
            switch self {
            case .left: return CGPoint(x: -1, y: 0)
            case .right: return CGPoint(x: 1, y: 0)
            case .top: return CGPoint(x: 0, y: 1)
            case .bottom: return CGPoint(x: 0, y: -1)
            case .topLeft: return CGPoint(x: -1, y: 1)
            case .topRight: return CGPoint(x: 1, y: 1)
            case .bottomLeft: return CGPoint(x: -1, y: -1)
            case .bottomRight: return CGPoint(x: 1, y: -1)
            }
        }

        func rect(in bounds: CGRect) -> CGRect {
            let strip = ChatWindowSizing.resizeEdge
            let corner: CGFloat = 14
            let grip = ChatWindowSizing.resizeGripSide
            let x = bounds.minX, y = bounds.minY, right = bounds.maxX, top = bounds.maxY
            switch self {
            case .left: return CGRect(x: x, y: y + corner, width: strip, height: bounds.height - 2 * corner)
            case .right: return CGRect(x: right - strip, y: y + grip, width: strip, height: bounds.height - grip - corner)
            case .top: return CGRect(x: x + corner, y: top - strip, width: bounds.width - 2 * corner, height: strip)
            case .bottom: return CGRect(x: x + corner, y: y, width: bounds.width - grip - corner, height: strip)
            case .topLeft: return CGRect(x: x, y: top - corner, width: corner, height: corner)
            case .topRight: return CGRect(x: right - corner, y: top - corner, width: corner, height: corner)
            case .bottomLeft: return CGRect(x: x, y: y, width: corner, height: corner)
            case .bottomRight: return CGRect(x: right - grip, y: y, width: grip, height: grip)
            }
        }

        func resized(_ frame: CGRect, by delta: CGPoint) -> CGRect {
            let d = direction
            let size = ChatWindowSizing.clampedSize(CGSize(width: frame.width + d.x * delta.x,
                                                          height: frame.height + d.y * delta.y))
            return CGRect(x: d.x < 0 ? frame.maxX - size.width : frame.minX,
                          y: d.y < 0 ? frame.maxY - size.height : frame.minY,
                          width: size.width, height: size.height)
        }
    }

    static func resizeEdge(at point: CGPoint, in bounds: CGRect) -> ResizeEdge? {
        ResizeEdge.allCases.first { $0.rect(in: bounds).contains(point) }
    }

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
        ResizeEdge.bottomRight.resized(frame, by: delta)
    }

    /// Coordinates are in the borderless window's unflipped content area (origin at bottom-left).
    public static func canDragTitle(at point: CGPoint, in size: CGSize) -> Bool {
        point.x >= resizeEdge && point.x < size.width - titleActionsWidth &&
            point.y >= size.height - titleHeight && point.y < size.height - resizeEdge
    }
}
