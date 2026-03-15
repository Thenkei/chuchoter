import Carbon
import Foundation

enum GlobalHotKeyError: LocalizedError {
    case installEventHandlerFailed(OSStatus)
    case registerEventHotKeyFailed(OSStatus, HotKeyDefinition)

    var errorDescription: String? {
        switch self {
        case let .installEventHandlerFailed(status):
            return "The global hotkey event handler could not be installed (OSStatus \(status))."
        case let .registerEventHotKeyFailed(status, hotKey):
            return "The global hotkey \(hotKey.displayString) could not be registered (OSStatus \(status))."
        }
    }
}

final class GlobalHotKeyController: @unchecked Sendable, HotKeyControlling {
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyIDSequence: UInt32 = 1

    var onPress: (@MainActor () -> Void)?
    var onRelease: (@MainActor () -> Void)?

    func register(hotKey: HotKeyDefinition) throws {
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]

        if eventHandlerRef == nil {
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
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x43485543), id: hotKeyIDSequence) // "CHUC"
        var newHotKeyRef: EventHotKeyRef?
        let registrationStatus = RegisterEventHotKey(
            hotKey.keyCode,
            hotKey.modifiers.carbonFlags,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &newHotKeyRef
        )

        guard registrationStatus == noErr else {
            throw GlobalHotKeyError.registerEventHotKeyFailed(registrationStatus, hotKey)
        }

        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }

        hotKeyRef = newHotKeyRef
        hotKeyIDSequence &+= 1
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
