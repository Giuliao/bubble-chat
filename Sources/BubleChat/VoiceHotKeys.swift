import Carbon
import Foundation

/// Routes only the three registered chords. No global key event monitor or event tap.
@MainActor final class VoiceHotKeys {
    enum Action: UInt32 { case record = 1, confirm, cancel }
    enum Preset: String, CaseIterable, Codable, Identifiable {
        case controlOptionShift, commandOptionShift
        var id: Self { self }
        var title: String { self == .controlOptionShift ? "⌃⌥⇧" : "⌘⌥⇧" }
        var modifiers: UInt32 { UInt32((self == .controlOptionShift ? controlKey : cmdKey) | optionKey | shiftKey) }
    }
    private static let signature: OSType = 0x42756256 // BubV
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private let onEvent: (Action, Bool) -> Void
    init(onEvent: @escaping (Action, Bool) -> Void) { self.onEvent = onEvent }

    func register(_ preset: Preset) -> OSStatus {
        stop()
        let target = GetApplicationEventTarget()
        var events = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let installed = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                guard id.signature == VoiceHotKeys.signature, let action = Action(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<VoiceHotKeys>.fromOpaque(context).takeUnretainedValue()
                owner.onEvent(action, GetEventKind(event) == UInt32(kEventHotKeyPressed))
                return noErr
            }
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { stop(); return installed }
        for (action, key) in [(Action.record, kVK_ANSI_R), (.confirm, kVK_Return), (.cancel, kVK_Delete)] {
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(UInt32(key), preset.modifiers, EventHotKeyID(signature: Self.signature, id: action.rawValue), target, 0, &ref)
            guard result == noErr, let ref else { stop(); return result == noErr ? OSStatus(eventInternalErr) : result }
            keys.append(ref)
        }
        return noErr
    }

    func stop() {
        keys.forEach { _ = UnregisterEventHotKey($0) }; keys.removeAll()
        if let handler { RemoveEventHandler(handler) }; handler = nil
    }
}
