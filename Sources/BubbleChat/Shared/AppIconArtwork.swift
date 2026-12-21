import AppKit
import ChatCore

extension AppIconStyle {
    var label: String {
        switch self {
        case .cool: return "冷色 · 雾蓝"
        case .warm: return "暖色 · 奶油金"
        }
    }

    @MainActor var artwork: NSImage? { Self.images[self] }

    @MainActor private static let images: [Self: NSImage] = {
        var result: [Self: NSImage] = [:]
        for style in Self.allCases {
            let name = style == .cool ? "BubbleChat" : "BubbleChatWarm"
            var url = Bundle.main.url(forResource: name, withExtension: "icns")
            #if SWIFT_PACKAGE
            // Distributed .apps carry both icons in Contents/Resources; swift run uses a resource bundle.
            if url == nil, Bundle.main.bundleURL.pathExtension != "app" {
                url = Bundle.module.url(forResource: name, withExtension: "icns")
            }
            #endif
            if let url, let image = NSImage(contentsOf: url), image.isValid { result[style] = image }
        }
        return result
    }()
}
