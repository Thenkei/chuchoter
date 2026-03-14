import Carbon
import Foundation

enum GlobalHotKeyError: LocalizedError {
    case installEventHandlerFailed(OSStatus)
    case registerEventHotKeyFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case let .installEventHandlerFailed(status):
            return "The global hotkey event handler could not be installed (OSStatus \(status))."
        case let .registerEventHotKeyFailed(status):
            return "The global hotkey Cmd + Shift + Space could not be registered (OSStatus \(status))."
        }
    }
}

final class GlobalHotKeyController: @unchecked Sendable, HotKeyControlling {
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?

    var onPress: (@MainActor () -> Void)?
    var onRelease: (@MainActor () -> Void)?

    func registerDefaultHotKey() throws {
        unregister()

        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData, let event else {
                    return noErr
                }

                let kind = GetEventKind(event)
                let controller = Unmanaged<GlobalHotKeyController>.fromOpaque(userData).takeUnretainedValue()

                DispatchQueue.main.async {
                    if kind == UInt32(kEventHotKeyPressed) {
                        controller.onPress?()
                    } else if kind == UInt32(kEventHotKeyReleased) {
                        controller.onRelease?()
                    }
                }

                return noErr
            },
            eventTypes.count,
            &eventTypes,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )

        guard status == noErr else {
            throw GlobalHotKeyError.installEventHandlerFailed(status)
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x43485543), id: 1) // "CHUC"
        let registrationStatus = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard registrationStatus == noErr else {
            unregister()
            throw GlobalHotKeyError.registerEventHotKeyFailed(registrationStatus)
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }

        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    deinit {
        unregister()
    }
}
