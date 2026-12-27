import AppKit
import ApplicationServices

/// What the app asks of a text field. The app reads and edits other apps
/// through Accessibility. Tests supply the same answers from inside a test
/// editor, so the tests never touch the active window.
protocol Element {
    var names: [String] { get }
    func get(_ name: String) -> CFTypeRef?
    func ask(_ name: String, _ value: CFTypeRef) -> CFTypeRef?
    func set(_ name: String, _ value: CFTypeRef) -> Bool
    func canSet(_ name: String) -> Bool
    func press(_ event: CGEvent)
    func same(as other: Element) -> Bool
    /// All text of a rich text field, as a range of text markers.
    var everything: AXTextMarkerRange? { get }
}

struct RemoteElement: Element {
    let ref: AXUIElement
    let pid: pid_t

    init(_ ref: AXUIElement, pid: pid_t) {
        self.ref = ref
        self.pid = pid
        AXUIElementSetMessagingTimeout(ref, 0.25)
    }

    var names: [String] {
        var list: CFArray?
        guard AXUIElementCopyAttributeNames(ref, &list) == .success else { return [] }
        return list as? [String] ?? []
    }
    func get(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(ref, name as CFString, &value) == .success ? value : nil
    }
    func ask(_ name: String, _ value: CFTypeRef) -> CFTypeRef? {
        var answer: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(ref, name as CFString, value, &answer) == .success ? answer : nil
    }
    func set(_ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(ref, name as CFString, value) == .success
    }
    func canSet(_ name: String) -> Bool {
        var writable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(ref, name as CFString, &writable) == .success && writable.boolValue
    }
    func press(_ event: CGEvent) { event.postToPid(pid) }
    func same(as other: Element) -> Bool {
        guard let other = other as? RemoteElement else { return false }
        return pid == other.pid && CFEqual(ref, other.ref)
    }
    var everything: AXTextMarkerRange? { ask("AXTextMarkerRangeForUIElement", ref).flatMap(Self.markers) }

    static func markers(_ value: CFTypeRef) -> AXTextMarkerRange? {
        CFGetTypeID(value) == AXTextMarkerRangeGetTypeID() ? unsafeBitCast(value, to: AXTextMarkerRange.self) : nil
    }
}

extension Element {
    func text(_ name: String) -> String? { get(name) as? String }

    var screenFrame: CGRect? {
        guard let origin = get(kAXPositionAttribute), let size = get(kAXSizeAttribute),
              CFGetTypeID(origin) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(origin as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &extent),
              point.x.isFinite, point.y.isFinite, extent.width.isFinite, extent.height.isFinite,
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: point, size: extent)
    }

    var selection: NSRange? {
        guard let value = get(kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0,
              range.location < Int32.max, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    @discardableResult
    func select(_ start: Int, _ length: Int) -> Bool {
        set(kAXSelectedTextRangeAttribute, Self.value(start, length))
    }

    func string(_ start: Int, _ length: Int) -> String? {
        if length == 0 { return "" }
        return ask(kAXStringForRangeParameterizedAttribute, Self.value(start, length)) as? String
    }

    private static func value(_ start: Int, _ length: Int) -> AXValue {
        var range = CFRange(location: start, length: length)
        return AXValueCreate(.cfRange, &range)!
    }

    // MARK: Text markers
    // A marker names a letter inside one paragraph or image chip. Character
    // numbers are ambiguous in browsers: the end of one paragraph and the start
    // of the next share a number, and after a line break Chromium reports 0.

    var caretMarkers: AXTextMarkerRange? {
        self.get("AXSelectedTextMarkerRange").flatMap(RemoteElement.markers)
    }
    func string(_ range: AXTextMarkerRange) -> String? { ask("AXStringForTextMarkerRange", range) as? String }
    func string(_ start: AXTextMarker, _ end: AXTextMarker) -> String? {
        string(AXTextMarkerRangeCreate(kCFAllocatorDefault, start, end))
    }
    func paragraph(_ marker: AXTextMarker) -> AXTextMarkerRange? {
        ask("AXParagraphTextMarkerRangeForTextMarker", marker).flatMap(RemoteElement.markers)
    }
    func select(_ start: AXTextMarker, _ end: AXTextMarker) -> Bool {
        set("AXSelectedTextMarkerRange", AXTextMarkerRangeCreate(kCFAllocatorDefault, start, end))
    }
}

extension AXTextMarkerRange {
    var start: AXTextMarker { AXTextMarkerRangeCopyStartMarker(self) }
    var end: AXTextMarker { AXTextMarkerRangeCopyEndMarker(self) }
}
