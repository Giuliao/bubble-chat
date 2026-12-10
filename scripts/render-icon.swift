// swift scripts/render-icon.swift Assets/BubbleArtwork.png <temporary .iconset directory>
import AppKit
import ImageIO
import UniformTypeIdentifiers

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let source = CGImageSourceCreateWithURL(input as CFURL, nil)!
let art = CGImageSourceCreateImageAtIndex(source, 0, nil)!
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
for pts in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = pts * scale, side = CGFloat(pixels)
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
                            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let tile = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 0.085, dy: side * 0.085)
        let radius = tile.width * 0.222
        ctx.interpolationQuality = .high
        ctx.addPath(CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)); ctx.clip()
        ctx.draw(art, in: tile)
        let url = output.appendingPathComponent("icon_\(pts)x\(pts)\(scale == 2 ? "@2x" : "").png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(dest), "无法写入图标尺寸资源")
    }
}
