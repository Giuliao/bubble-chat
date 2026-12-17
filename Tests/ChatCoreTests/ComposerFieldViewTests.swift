import Foundation
import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import BubbleDesktop

@MainActor
struct ComposerFieldViewTests {
    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for subview in view.subviews {
            if let found = find(type, in: subview) { return found }
        }
        return nil
    }

    private func spin(_ seconds: TimeInterval = 0.12) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func key(_ window: NSWindow, characters: String, modifiers: NSEvent.ModifierFlags) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: 36) else { return }
        window.sendEvent(event)
    }

    @Test func pastePrefersImageOverTextButLeavesPlainLinksToTheEditor() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let image = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aYzQAAAAASUVORK5CYII="))
        let view = ComposerField.makeTextView(text: "已有草稿")
        var received: [Data] = []
        view.addImageData = { received.append($0) }
        let item = NSPasteboardItem()
        let link = "https://example.invalid/image"
        #expect(item.setString(link, forType: .string))
        #expect(item.setData(image, forType: .png))
        #expect(pasteboard.writeObjects([item]))
        #expect(view.pasteAttachment(from: pasteboard))
        #expect(received == [image])
        #expect(view.string == "已有草稿")
        pasteboard.clearContents()
        #expect(pasteboard.setString(link, forType: .string))
        #expect(!view.pasteAttachment(from: pasteboard))
        #expect(received.count == 1)
    }

    @Test func copiedImageRoundTripsThroughAPrivatePasteboard() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 3,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.setColor(.red, atX: 0, y: 0)
        let jpeg = try #require(bitmap.representation(using: .jpeg, properties: [:]))
        let item = NSPasteboardItem()
        #expect(item.setData(jpeg, forType: .init("public.jpeg")))
        #expect(pasteboard.writeObjects([item]))
        let read = try #require(ComposerField.ComposerTextView.imageData(from: pasteboard))
        let readImage = try #require(NSBitmapImageRep(data: read))
        #expect(readImage.pixelsWide == 2 && readImage.pixelsHigh == 3)
        #expect(ImageClipboard.writeImage(read, to: pasteboard))
        let png = try #require(pasteboard.data(forType: .png))
        let decoded = try #require(NSBitmapImageRep(data: png))
        #expect(decoded.pixelsWide == 2 && decoded.pixelsHigh == 3)
        #expect(!ImageClipboard.writeImage(Data(), to: pasteboard))
        #expect(pasteboard.data(forType: .png) == png)
    }

    @Test func hostedComposerGrowsAndReportsMentionTyping() throws {
        _ = NSApplication.shared
        var text = ""
        var mentions: [NSRange] = []
        let binding = Binding(get: { text }, set: { text = $0 })
        let host = NSHostingView(rootView: ComposerField(text: binding,
                                                         focused: .constant(true),
                                                         placeholder: "消息",
                                                         submit: {},
                                                         mention: { mentions.append($0) })
            .frame(width: 280))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        spin()
        host.layoutSubtreeIfNeeded()
        let scroll = try #require(find(NSScrollView.self, in: host))
        let textView = try #require(scroll.documentView as? NSTextView)
        let single = scroll.frame.height
        #expect(single >= ComposerField.minHeight && single <= ComposerField.maxHeight)

        textView.insertText(Array(repeating: "一行", count: 4).joined(separator: "\n"), replacementRange: textView.selectedRange())
        spin(0.08)
        host.layoutSubtreeIfNeeded()
        let grown = scroll.frame.height
        #expect(grown > single)
        #expect(grown <= ComposerField.maxHeight)

        textView.insertText(Array(repeating: "一行", count: 20).joined(separator: "\n"), replacementRange: NSRange(location: 0, length: (textView.string as NSString).length))
        spin(0.08)
        host.layoutSubtreeIfNeeded()
        #expect(scroll.frame.height == ComposerField.maxHeight)

        ComposerField.sync("", to: textView)
        spin(0.05)
        window.makeFirstResponder(textView)
        textView.insertText("看 ", replacementRange: textView.selectedRange())
        textView.insertText("@", replacementRange: textView.selectedRange())
        spin(0.05)
        #expect(mentions == [NSRange(location: 2, length: 1)])
    }

    @Test func hostedComposerUsesShiftReturnForNewlinesAndReturnToSend() throws {
        _ = NSApplication.shared
        var text = ""
        var submits = 0
        let binding = Binding(get: { text }, set: { text = $0 })
        let host = NSHostingView(rootView: ComposerField(text: binding,
                                                         focused: .constant(true),
                                                         placeholder: "消息",
                                                         submit: { submits += 1 })
            .frame(width: 280, height: 40))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        spin()
        host.layoutSubtreeIfNeeded()
        let scroll = try #require(find(NSScrollView.self, in: host))
        let textView = try #require(scroll.documentView as? NSTextView)
        window.makeFirstResponder(textView)
        spin(0.05)

        textView.insertText("第一行", replacementRange: textView.selectedRange())
        spin(0.05)
        #expect(text == "第一行")

        key(window, characters: "\r", modifiers: [.shift])
        spin(0.05)
        #expect(submits == 0)
        #expect(text == "第一行\n")
        #expect(textView.string == "第一行\n")

        textView.insertText("第二行", replacementRange: textView.selectedRange())
        spin(0.05)
        key(window, characters: "\r", modifiers: [])
        spin(0.05)
        #expect(submits == 1)
        #expect(text == "第一行\n第二行")
    }
}
