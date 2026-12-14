import Carbon
import Foundation

/// Routes only registered shortcuts. Plain Enter/Esc are registered only during a voice turn.
@MainActor final class VoiceHotKeys {
    enum Action: UInt32 { case record = 1, confirm, cancel, enter, escape, keypadEnter }
    enum Preset: String, CaseIterable, Codable, Identifiable {
        case controlOptionShift, commandOptionShift
        var id: Self { self }
        var title: String { self == .controlOptionShift ? "⌃⌥⇧" : "⌘⌥⇧" }
        var modifiers: UInt32 { UInt32((self == .controlOptionShift ? controlKey : cmdKey) | optionKey | shiftKey) }
    }
    private static let signature: OSType = 0x42756256 // BubV
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private var sessionKeys: [EventHotKeyRef] = []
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

    /// These global shortcuts exist only while a voice turn is active. Release them on every exit path.
    func beginSessionKeys() -> Bool {
        endSessionKeys()
        guard handler != nil else { return false }
        for (action, key) in [(Action.enter, kVK_Return), (.escape, kVK_Escape), (.keypadEnter, kVK_ANSI_KeypadEnter)] {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key), 0, EventHotKeyID(signature: Self.signature, id: action.rawValue),
                                             GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
            if status == noErr, let ref { sessionKeys.append(ref) }
            else if action != .keypadEnter { endSessionKeys(); return false }
        }
        return true
    }

    func endSessionKeys() {
        sessionKeys.forEach { _ = UnregisterEventHotKey($0) }; sessionKeys.removeAll()
    }

    func stop() {
        endSessionKeys()
        keys.forEach { _ = UnregisterEventHotKey($0) }; keys.removeAll()
        if let handler { RemoveEventHandler(handler) }; handler = nil
    }
}
