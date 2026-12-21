import Carbon
import Combine
import Foundation

struct ChatShortcut: Codable, Equatable {
    enum Modifiers: String, Codable, CaseIterable {
        case controlOption, controlShift, optionShift, controlCommand, optionCommand, shiftCommand
        case controlOptionShift, controlOptionCommand, controlShiftCommand, optionShiftCommand, all
        var mask: UInt32 {
            let bits: Int
            switch self {
            case .controlOption: bits = controlKey | optionKey
            case .controlShift: bits = controlKey | shiftKey
            case .optionShift: bits = optionKey | shiftKey
            case .controlCommand: bits = controlKey | cmdKey
            case .optionCommand: bits = optionKey | cmdKey
            case .shiftCommand: bits = shiftKey | cmdKey
            case .controlOptionShift: bits = controlKey | optionKey | shiftKey
            case .controlOptionCommand: bits = controlKey | optionKey | cmdKey
            case .controlShiftCommand: bits = controlKey | shiftKey | cmdKey
            case .optionShiftCommand: bits = optionKey | shiftKey | cmdKey
            case .all: bits = controlKey | optionKey | shiftKey | cmdKey
            }
            return UInt32(bits)
        }
        var label: String {
            [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")].compactMap {
                mask & UInt32($0.0) != 0 ? $0.1 : nil
            }.joined()
        }
    }
    // Menu choices refer to physical ANSI keys, as does RegisterEventHotKey.
    static let keys: [(String, Int)] = [("空格", kVK_Space),
        ("A", kVK_ANSI_A), ("B", kVK_ANSI_B), ("C", kVK_ANSI_C), ("D", kVK_ANSI_D), ("E", kVK_ANSI_E), ("F", kVK_ANSI_F),
        ("G", kVK_ANSI_G), ("H", kVK_ANSI_H), ("I", kVK_ANSI_I), ("J", kVK_ANSI_J), ("K", kVK_ANSI_K), ("L", kVK_ANSI_L),
        ("M", kVK_ANSI_M), ("N", kVK_ANSI_N), ("O", kVK_ANSI_O), ("P", kVK_ANSI_P), ("Q", kVK_ANSI_Q), ("R", kVK_ANSI_R),
        ("S", kVK_ANSI_S), ("T", kVK_ANSI_T), ("U", kVK_ANSI_U), ("V", kVK_ANSI_V), ("W", kVK_ANSI_W), ("X", kVK_ANSI_X),
        ("Y", kVK_ANSI_Y), ("Z", kVK_ANSI_Z), ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3),
        ("4", kVK_ANSI_4), ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8), ("9", kVK_ANSI_9)]
    var modifiers: Modifiers = .controlOption
    var keyCode = kVK_Space
    var keyName: String? { Self.keys.first { $0.1 == keyCode }?.0 }
    var label: String { modifiers.label + (keyName ?? "?") }
}

@MainActor protocol ChatShortcutRegistering: AnyObject {
    func replace(with shortcut: ChatShortcut?) -> Bool
    func stop()
}

/// Register the replacement before releasing the old shortcut; a conflict must not disable it.
@MainActor final class ChatHotKey: ChatShortcutRegistering {
    private static let signature: OSType = 0x42636874 // Bcht (distinct from voice shortcuts)
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var sequence: UInt32 = 0
    private let summon: () -> Void
    init(summon: @escaping () -> Void) { self.summon = summon }

    func replace(with shortcut: ChatShortcut?) -> Bool {
        guard let shortcut else { stop(); return true }
        let target = GetApplicationEventTarget()
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(target, { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else { return OSStatus(eventNotHandledErr) }
                return MainActor.assumeIsolated {
                    let owner = Unmanaged<ChatHotKey>.fromOpaque(context).takeUnretainedValue()
                    guard id.signature == ChatHotKey.signature, id.id == owner.sequence, owner.registration != nil else { return OSStatus(eventNotHandledErr) }
                    owner.summon(); return noErr
                }
            }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return false }
        }
        var newRef: EventHotKeyRef?
        let next = sequence &+ 1
        guard RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.modifiers.mask, EventHotKeyID(signature: Self.signature, id: next),
                                  target, UInt32(kEventHotKeyExclusive), &newRef) == noErr, let newRef else { return false }
        if let registration { UnregisterEventHotKey(registration) }
        registration = newRef; sequence = next
        return true
    }

    func stop() {
        if let registration { UnregisterEventHotKey(registration) }; registration = nil
        if let handler { RemoveEventHandler(handler) }; handler = nil
    }
}

@MainActor final class ChatShortcutSettings: ObservableObject {
    @Published var draft = ChatShortcut()
    @Published private(set) var saved: ChatShortcut?
    @Published private(set) var active: ChatShortcut?
    @Published private(set) var problem: String?
    private let file: URL, registrar: ChatShortcutRegistering
    init(root: URL, registrar: ChatShortcutRegistering) {
        file = root.appendingPathComponent("chat-shortcut.json"); self.registrar = registrar
    }
    func start() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            saved = try JSONDecoder().decode(ChatShortcut?.self, from: Data(contentsOf: file))
            draft = saved.flatMap { $0.keyName == nil ? nil : $0 } ?? ChatShortcut()
            _ = apply(saved, persist: false)
        } catch { problem = "无法读取聊天快捷键，请重新设置。" }
    }
    @discardableResult func apply(_ value: ChatShortcut?, persist: Bool = true) -> Bool {
        if let value, value.keyName == nil { problem = "不支持这个按键，请重新选择。"; return false }
        guard active == value || registrar.replace(with: value) else {
            problem = active == nil ? "快捷键不可用或已被占用，请换一组。" : "快捷键不可用或已被占用，原快捷键仍然有效。"
            return false
        }
        active = value; problem = nil
        if persist {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try JSONEncoder().encode(value).write(to: file, options: .atomic)
                saved = value
            } catch { problem = "更改已生效，但未能保存到下次启动。"; return false }
        }
        return true
    }
    func stop() { registrar.stop(); active = nil }
}
