import AppKit
import Carbon
import Foundation

struct HotKeyModifiers: OptionSet, Codable, Hashable, Sendable {
    let rawValue: UInt8

    static let command = HotKeyModifiers(rawValue: 1 << 0)
    static let shift = HotKeyModifiers(rawValue: 1 << 1)
    static let option = HotKeyModifiers(rawValue: 1 << 2)
    static let control = HotKeyModifiers(rawValue: 1 << 3)

    static let allowedFlags: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    init(eventFlags: NSEvent.ModifierFlags) {
        var modifiers: HotKeyModifiers = []
        let filteredFlags = eventFlags.intersection(Self.allowedFlags)

        if filteredFlags.contains(.command) {
            modifiers.insert(.command)
        }

        if filteredFlags.contains(.shift) {
            modifiers.insert(.shift)
        }

        if filteredFlags.contains(.option) {
            modifiers.insert(.option)
        }

        if filteredFlags.contains(.control) {
            modifiers.insert(.control)
        }

        self = modifiers
    }

    var carbonFlags: UInt32 {
        var flags: UInt32 = 0

        if contains(.command) {
            flags |= UInt32(cmdKey)
        }

        if contains(.shift) {
            flags |= UInt32(shiftKey)
        }

        if contains(.option) {
            flags |= UInt32(optionKey)
        }

        if contains(.control) {
            flags |= UInt32(controlKey)
        }

        return flags
    }

    var displayComponents: [String] {
        var components: [String] = []

        if contains(.command) {
            components.append("Command")
        }

        if contains(.shift) {
            components.append("Shift")
        }

        if contains(.option) {
            components.append("Option")
        }

        if contains(.control) {
            components.append("Control")
        }

        return components
    }
}

struct HotKeyDefinition: Codable, Equatable, Hashable, Sendable {
    let keyCode: UInt32
    let modifiers: HotKeyModifiers

    static let `default` = HotKeyDefinition(keyCode: UInt32(kVK_Space), modifiers: [.command, .shift])

    var isValid: Bool {
        !modifiers.isEmpty
    }

    var validationError: String? {
        if modifiers.isEmpty {
            return "Recording shortcuts must include at least one modifier key."
        }

        return nil
    }

    var displayString: String {
        let components = modifiers.displayComponents + [Self.displayName(forKeyCode: keyCode)]
        return components.joined(separator: " + ")
    }

    init(keyCode: UInt32, modifiers: HotKeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init?(event: NSEvent) {
        guard event.type == .keyDown else {
            return nil
        }

        let modifiers = HotKeyModifiers(eventFlags: event.modifierFlags)
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers)
    }

    static func displayName(forKeyCode keyCode: UInt32) -> String {
        if let letter = keyCodeDisplayNames[keyCode] {
            return letter
        }

        return "Key \(keyCode)"
    }

    private static let keyCodeDisplayNames: [UInt32: String] = [
        UInt32(kVK_ANSI_A): "A",
        UInt32(kVK_ANSI_B): "B",
        UInt32(kVK_ANSI_C): "C",
        UInt32(kVK_ANSI_D): "D",
        UInt32(kVK_ANSI_E): "E",
        UInt32(kVK_ANSI_F): "F",
        UInt32(kVK_ANSI_G): "G",
        UInt32(kVK_ANSI_H): "H",
        UInt32(kVK_ANSI_I): "I",
        UInt32(kVK_ANSI_J): "J",
        UInt32(kVK_ANSI_K): "K",
        UInt32(kVK_ANSI_L): "L",
        UInt32(kVK_ANSI_M): "M",
        UInt32(kVK_ANSI_N): "N",
        UInt32(kVK_ANSI_O): "O",
        UInt32(kVK_ANSI_P): "P",
        UInt32(kVK_ANSI_Q): "Q",
        UInt32(kVK_ANSI_R): "R",
        UInt32(kVK_ANSI_S): "S",
        UInt32(kVK_ANSI_T): "T",
        UInt32(kVK_ANSI_U): "U",
        UInt32(kVK_ANSI_V): "V",
        UInt32(kVK_ANSI_W): "W",
        UInt32(kVK_ANSI_X): "X",
        UInt32(kVK_ANSI_Y): "Y",
        UInt32(kVK_ANSI_Z): "Z",
        UInt32(kVK_ANSI_0): "0",
        UInt32(kVK_ANSI_1): "1",
        UInt32(kVK_ANSI_2): "2",
        UInt32(kVK_ANSI_3): "3",
        UInt32(kVK_ANSI_4): "4",
        UInt32(kVK_ANSI_5): "5",
        UInt32(kVK_ANSI_6): "6",
        UInt32(kVK_ANSI_7): "7",
        UInt32(kVK_ANSI_8): "8",
        UInt32(kVK_ANSI_9): "9",
        UInt32(kVK_ANSI_Equal): "=",
        UInt32(kVK_ANSI_Minus): "-",
        UInt32(kVK_ANSI_LeftBracket): "[",
        UInt32(kVK_ANSI_RightBracket): "]",
        UInt32(kVK_ANSI_Quote): "'",
        UInt32(kVK_ANSI_Semicolon): ";",
        UInt32(kVK_ANSI_Backslash): "\\",
        UInt32(kVK_ANSI_Comma): ",",
        UInt32(kVK_ANSI_Slash): "/",
        UInt32(kVK_ANSI_Period): ".",
        UInt32(kVK_ANSI_Grave): "`",
        UInt32(kVK_Return): "Return",
        UInt32(kVK_Tab): "Tab",
        UInt32(kVK_Space): "Space",
        UInt32(kVK_Delete): "Delete",
        UInt32(kVK_Escape): "Escape",
        UInt32(kVK_ForwardDelete): "Forward Delete",
        UInt32(kVK_Home): "Home",
        UInt32(kVK_End): "End",
        UInt32(kVK_PageUp): "Page Up",
        UInt32(kVK_PageDown): "Page Down",
        UInt32(kVK_LeftArrow): "Left Arrow",
        UInt32(kVK_RightArrow): "Right Arrow",
        UInt32(kVK_UpArrow): "Up Arrow",
        UInt32(kVK_DownArrow): "Down Arrow",
        UInt32(kVK_F1): "F1",
        UInt32(kVK_F2): "F2",
        UInt32(kVK_F3): "F3",
        UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5",
        UInt32(kVK_F6): "F6",
        UInt32(kVK_F7): "F7",
        UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9",
        UInt32(kVK_F10): "F10",
        UInt32(kVK_F11): "F11",
        UInt32(kVK_F12): "F12",
        UInt32(kVK_F13): "F13",
        UInt32(kVK_F14): "F14",
        UInt32(kVK_F15): "F15",
        UInt32(kVK_F16): "F16",
        UInt32(kVK_F17): "F17",
        UInt32(kVK_F18): "F18",
        UInt32(kVK_F19): "F19",
        UInt32(kVK_F20): "F20",
    ]
}
