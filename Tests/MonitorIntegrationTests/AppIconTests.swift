import AppKit
import SwiftUI
import Foundation
import Testing
import ChatCore
@testable import BubbleChat

@MainActor struct AppIconTests {
    @Test func bothStylesHaveDistinctRuntimeArtwork() throws {
        let cool = try #require(AppIconStyle.cool.artwork?.tiffRepresentation)
        let warm = try #require(AppIconStyle.warm.artwork?.tiffRepresentation)
        #expect(!cool.isEmpty && !warm.isEmpty && cool != warm)
    }

    @Test func selectionHighlightsBothTileAndCaptionWithoutMovingEitherOption() throws {
        func render(_ style: AppIconStyle, selected: Bool) throws -> NSBitmapImageRep {
            let renderer = ImageRenderer(content: AppIconChoiceLabel(style: style, selected: selected)
                .tint(Color(red: 1, green: 0, blue: 1)).environment(\.colorScheme, .light))
            renderer.scale = 2
            return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        }
        func accentPixels(_ bitmap: NSBitmapImageRep, rows: Range<Int>) -> Int {
            rows.reduce(0) { count, y in
                count + (0..<bitmap.pixelsWide).filter { x in
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return color.alphaComponent > 0.8 && color.redComponent > 0.8 && color.blueComponent > 0.8 && color.greenComponent < 0.3
                }.count
            }
        }
        for style in AppIconStyle.allCases {
            let on = try render(style, selected: true), off = try render(style, selected: false)
            #expect(on.pixelsWide == off.pixelsWide && on.pixelsHigh == off.pixelsHigh)
            // The top half intersects the preview border; the bottom fifth contains the caption, not the tile.
            for rows in [0..<(on.pixelsHigh / 2), (on.pixelsHigh * 4 / 5)..<on.pixelsHigh] {
                #expect(accentPixels(on, rows: rows) > accentPixels(off, rows: rows) + 10)
            }
        }
    }

    @Test func savedIconSurvivesRelaunchAndThemeChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = BubblePreferences(root: root)
        #expect(original.value.appIcon == .cool)
        original.value.appIcon = .warm
        original.value.theme = .dark
        let restored = BubblePreferences(root: root)
        #expect(restored.value.appIcon == .warm && restored.value.theme == .dark)
        restored.value.appIcon = .cool
        #expect(BubblePreferences(root: root).value.appIcon == .cool)
    }

    @Test func olderOrUnknownIconDoesNotResetOtherOptions() throws {
        for json in [#"{"theme":"light"}"#, #"{"theme":"light","appIcon":"future"}"#, #"{"theme":"light","appIcon":42}"#] {
            let options = try JSONDecoder().decode(BubbleOptions.self, from: Data(json.utf8))
            #expect(options.appIcon == .cool && options.theme == .light)
        }
    }
}
