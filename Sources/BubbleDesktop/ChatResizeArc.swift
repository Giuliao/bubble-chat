import SwiftUI

/// The visible stroke is inset from the rounded panel edge; the hit area is not.
public struct ChatResizeArc: Shape {
    public static let hitSide: CGFloat = 24
    public static let strokeStyle = StrokeStyle(lineWidth: 2.8, lineCap: .round)

    public init() {}

    public func path(in rect: CGRect) -> Path {
        let corner = ChatWindowSizing.cornerRadius
        let center = CGPoint(x: rect.maxX - corner, y: rect.maxY - corner)
        var path = Path()
        path.addArc(center: center, radius: corner - 6.5,
                    startAngle: .degrees(15), endAngle: .degrees(75), clockwise: false)
        return path
    }
}
