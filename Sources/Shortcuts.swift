import Carbon.HIToolbox

/// macOS reserves only the registered combinations. A hotkey works even
/// while the spelling monitor is off, without a keyboard event tap.
final class Shortcuts {
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private let action: (UInt32) -> Void
    static let toggle: UInt32 = 1, undo: UInt32 = 2, sentence: UInt32 = 3
    private static let signature: OSType = 0x54794678

    init(action: @escaping (UInt32) -> Void) { self.action = action }

    func register() -> String? {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard result == noErr, key.signature == Shortcuts.signature else {
                return OSStatus(eventNotHandledErr)
            }
            Unmanaged<Shortcuts>.fromOpaque(context).takeUnretainedValue().action(key.id)
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return "macOS couldn’t start the shortcuts (\(status))." }
        var conflicts: [String] = []
        for (code, id, label) in [(kVK_ANSI_A, Self.toggle, "Option+A"), (kVK_ANSI_Z, Self.undo, "Option+Z"),
                                  (kVK_ANSI_S, Self.sentence, "Option+S")] {
            var key: EventHotKeyRef?
            let result = RegisterEventHotKey(UInt32(code), UInt32(optionKey),
                EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(), 0, &key)
            if let key, result == noErr { keys.append(key) }
            else { conflicts.append(label) }
        }
        return conflicts.isEmpty ? nil : "macOS couldn’t reserve \(conflicts.joined(separator: " or "))."
    }

    deinit {
        for key in keys { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}
