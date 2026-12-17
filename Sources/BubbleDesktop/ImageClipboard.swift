import AppKit
import ChatCore

@MainActor public enum ImageClipboard {
    public static func pngData(from data: Data) -> Data? {
        guard !data.isEmpty, data.count <= AttachmentStore.maxBytes else { return nil }
        if let bitmap = NSBitmapImageRep(data: data),
           let png = bitmap.representation(using: .png, properties: [:]) { return png }
        guard let image = NSImage(data: data), let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    public static func copyImage(at url: URL, to pasteboard: NSPasteboard) async -> Bool {
        let changeCount = pasteboard.changeCount
        let data = await Task.detached(priority: .utility) { () -> Data? in
            guard url.isFileURL, (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            return try? handle.read(upToCount: AttachmentStore.maxBytes + 1)
        }.value
        guard let data, pasteboard.changeCount == changeCount else { return false }
        return writeImage(data, to: pasteboard)
    }

    static func writeImage(_ data: Data, to pasteboard: NSPasteboard) -> Bool {
        guard let png = pngData(from: data), png.count <= AttachmentStore.maxBytes else { return false }
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }
}
