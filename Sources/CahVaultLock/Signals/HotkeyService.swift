import AppKit
import Carbon.HIToolbox

/// Global keyboard shortcuts through Carbon `RegisterEventHotKey`, which needs no
/// Accessibility permission. 0.1 registers the emergency recovery key (F-05.1).
@MainActor
final class HotkeyService {
    static let shared = HotkeyService()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private var nextID: UInt32 = 1

    private init() {}

    /// Default emergency recovery shortcut: Control-Option-Shift-Command-U.
    func registerEmergencyRecovery(_ handler: @escaping () -> Void) {
        register(keyCode: UInt32(kVK_ANSI_U), modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey), handler: handler)
    }

    func register(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4356_4C4B), id: id) // "CVLK"
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            NSLog("[CahVaultLock] Failed to register hotkey (status %d)", status)
            return
        }
        refs.append(ref)
        handlers[id] = handler
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        handlers = [:]
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let id = hotKeyID.id
            Task { @MainActor in HotkeyService.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }
}
