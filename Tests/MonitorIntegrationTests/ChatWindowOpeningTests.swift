import Carbon
import Foundation
import Testing
@testable import BubbleChat

@MainActor struct ChatWindowOpeningTests {
    private final class Registrar: ChatShortcutRegistering {
        var unavailable: ChatShortcut?
        var registered: ChatShortcut?
        func replace(with shortcut: ChatShortcut?) -> Bool {
            guard shortcut == nil || shortcut != unavailable else { return false }
            registered = shortcut
            return true
        }
        func stop() { registered = nil }
    }

    @Test func shortcutIsOptInAndReplacementSurvivesRestartAndConflicts() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = Registrar(), settings = ChatShortcutSettings(root: root, registrar: keys)
        let first = ChatShortcut(), next = ChatShortcut(modifiers: .controlOptionCommand, keyCode: kVK_ANSI_J)
        settings.start()
        #expect(settings.active == nil && keys.registered == nil)
        #expect(settings.apply(first))
        keys.unavailable = next
        #expect(!settings.apply(next))
        #expect(keys.registered == first && settings.problem != nil && settings.saved == first)
        settings.stop()
        let reopened = ChatShortcutSettings(root: root, registrar: keys)
        reopened.start()
        #expect(keys.registered == first && reopened.active == first)
        keys.unavailable = nil
        #expect(reopened.apply(next) && keys.registered == next && reopened.problem == nil)
        #expect(reopened.apply(nil) && keys.registered == nil)
        let disabled = ChatShortcutSettings(root: root, registrar: keys)
        disabled.start()
        #expect(disabled.active == nil && keys.registered == nil)
    }

    @Test func registrationFailureOnLaunchKeepsTheSavedChoiceAvailableForRetry() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = Registrar(), settings = ChatShortcutSettings(root: root, registrar: keys)
        let shortcut = ChatShortcut()
        #expect(settings.apply(shortcut)); settings.stop()
        keys.unavailable = shortcut
        let restored = ChatShortcutSettings(root: root, registrar: keys)
        restored.start()
        #expect(restored.saved == shortcut && restored.active == nil && restored.problem != nil)
        keys.unavailable = nil
        #expect(restored.apply(shortcut) && keys.registered == shortcut)
        #expect(!restored.apply(ChatShortcut(modifiers: .controlOption, keyCode: -1)))
        #expect(keys.registered == shortcut)
    }

    @Test func openingCentersOverVisibleFocusAndKeepsTheWholePanelOnScreen() {
        let screen = CGRect(x: -1440, y: 40, width: 1440, height: 850)
        let size = CGSize(width: 430, height: 320)
        let target = CGRect(x: -1100, y: 120, width: 600, height: 620)
        let result = ChatWindowPlacement.frame(size: size, target: target, visible: screen)
        #expect(result.midX == target.midX && result.midY == target.midY && result.size == size)
        let clipped = CGRect(x: -2000, y: 790, width: 710, height: 650)
        let edge = ChatWindowPlacement.frame(size: size, target: clipped, visible: screen)
        #expect(screen.contains(edge) && edge.intersects(clipped) && edge.size == size)
        for missing in [CGRect?.none, CGRect(x: 400, y: 0, width: 540, height: 490)] {
            let fallback = ChatWindowPlacement.frame(size: size, target: missing, visible: screen)
            #expect(fallback.midX == screen.midX && fallback.midY == screen.midY)
        }
        #expect(ChatWindowPlacement.frame(size: CGSize(width: 2600, height: 1300), target: target, visible: screen) == screen)
    }
}
