import CoreGraphics

/// The marked message is browsed when its end is inside the visible scroll area.
public enum UnreadViewport {
    public static func containsEnd(_ end: CGFloat, height: CGFloat) -> Bool {
        height.isFinite && height > 0 && end.isFinite && end > 0 && end <= height + 0.5
    }
}
