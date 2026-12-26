import ApplicationServices
import Foundation

enum Accessibility {
    static func value(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func element(_ name: String, of parent: AXUIElement) -> AXUIElement? {
        guard let value = value(name, of: parent), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func elements(_ name: String, of parent: AXUIElement, limit: Int = 24) -> [AXUIElement] {
        var values: CFArray?
        if AXUIElementCopyAttributeValues(parent, name as CFString, 0, limit, &values) == .success,
           let elements = values as? [AXUIElement] {
            return elements
        }
        return Array(((value(name, of: parent) as? [AXUIElement]) ?? []).prefix(limit))
    }

    static func string(_ name: String, of element: AXUIElement) -> String? {
        value(name, of: element) as? String
    }

    static func flag(_ name: String, of element: AXUIElement) -> Bool {
        (value(name, of: element) as? Bool) == true
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        var rect = CGRect.zero
        if let frame = axValue("AXFrame", of: element), AXValueGetValue(frame, .cgRect, &rect), valid(rect) {
            return rect
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let position = axValue(kAXPositionAttribute, of: element), AXValueGetValue(position, .cgPoint, &point),
              let dimensions = axValue(kAXSizeAttribute, of: element), AXValueGetValue(dimensions, .cgSize, &size)
        else { return nil }
        rect = CGRect(origin: point, size: size)
        return valid(rect) ? rect : nil
    }

    static func selectedText(maximumUTF16Length: Int) -> String? {
        guard AXIsProcessTrusted(),
              let focused = element(kAXFocusedUIElementAttribute, of: AXUIElementCreateSystemWide()),
              string(kAXSubroleAttribute, of: focused) != "AXSecureTextField",
              !flag("AXContainsProtectedContent", of: focused) else { return nil }
        var range = CFRange()
        if let selection = axValue(kAXSelectedTextRangeAttribute, of: focused),
           AXValueGetValue(selection, .cfRange, &range),
           range.length == 0 || range.length > maximumUTF16Length { return nil }
        return string(kAXSelectedTextAttribute, of: focused)
    }

    private static func axValue(_ name: String, of element: AXUIElement) -> AXValue? {
        guard let value = value(name, of: element), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite &&
        rect.width.isFinite && rect.height.isFinite && rect.width > 0 && rect.height > 0
    }
}
