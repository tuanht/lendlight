import Carbon.HIToolbox
import CableCore

/// Control-Option-Command-K in every app, as long as this object lives. macOS reports only this one shortcut, so it needs no
/// permission, and Lendlight sees nothing of what the user types on this Mac.
@MainActor
final class GlobalShortcut {
    private let onPress: () -> Void
    // Only set while this object is made.
    private nonisolated(unsafe) var key: EventHotKeyRef?
    private nonisolated(unsafe) var handler: EventHandlerRef?

    /// `onPress` is called on the main thread, once for each press. Nil if macOS refuses.
    init?(onPress: @escaping () -> Void) {
        self.onPress = onPress
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, shortcut in
            guard let shortcut else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Unmanaged<GlobalShortcut>.fromOpaque(shortcut).takeUnretainedValue().onPress() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let status = RegisterEventHotKey(UInt32(CapturedEvent.shortcutKey), UInt32(controlKey | optionKey | cmdKey),
                                         EventHotKeyID(signature: 0x4C454E44, id: 1), GetApplicationEventTarget(), 0, &key)
        guard status == noErr else {
            log("macOS refused the shortcut for controlling the iMac (\(status))")
            return nil
        }
    }

    deinit {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}
