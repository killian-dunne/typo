import Carbon.HIToolbox
import CoreGraphics

/// The key for each character on the current keyboard layout. A few apps read
/// the key instead of the attached character.
enum KeyMap {
    static func current() -> [UniChar: (code: Int, shift: Bool)] {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var map: [UniChar: (code: Int, shift: Bool)] = [:]
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for shift in [false, true] {
                for code in 0..<51 where code != kVK_Return && code != kVK_Tab && code != kVK_ISO_Section {
                    var dead: UInt32 = 0, length = 0, unit: UniChar = 0
                    let state = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), shift ? UInt32(shiftKey >> 8) : 0,
                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 1, &length, &unit)
                    if state == noErr, length == 1, unit >= 32, map[unit] == nil { map[unit] = (code, shift) }
                }
            }
        }
        return map
    }

    /// Press and release events for one character.
    static func events(_ unit: UniChar, on map: [UniChar: (code: Int, shift: Bool)]) -> [CGEvent] {
        let key = map[unit]
        return [true, false].compactMap { down in
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key?.code ?? 0), keyDown: down) else { return nil }
            event.flags = key?.shift == true ? .maskShift : []
            var unit = unit
            event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
            return event
        }
    }
}
