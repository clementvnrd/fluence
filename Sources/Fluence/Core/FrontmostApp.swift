import AppKit
import ApplicationServices
import FluenceCore
import Foundation

/// Where a dictation is going: the frontmost app at key release, and its category.
@MainActor
enum FrontmostApp {
    struct Target: Sendable {
        let bundleID: String?
        let category: AppCategory
    }

    static func capture() -> Target {
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return Target(bundleID: bundleID, category: AppCategory.classify(bundleID: bundleID))
    }
}

/// Typed reads of Accessibility attributes. The casts go through `CFGetTypeID` and
/// `unsafeDowncast`, as `TextInjector` does: an attribute can hold any CF type, and a
/// conditional cast to a CF class always "succeeds" whatever the object really is.
enum AXRead {
    /// The app-wide Accessibility timeout `TextInjector` sets (its `axTimeout`), restored
    /// after a shorter one is used for a walk. Kept equal to it by hand: a hung app must
    /// never freeze Fluence for the 6-second default.
    static let appTimeout: Float = 0.5

    static func copy(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = copy(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value as AnyObject, to: AXUIElement.self)
    }

    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        guard let array = copy(element, name) as? [AnyObject] else { return [] }
        return array.compactMap { item in
            CFGetTypeID(item) == AXUIElementGetTypeID() ? unsafeDowncast(item, to: AXUIElement.self) : nil
        }
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        copy(element, name) as? String
    }

    static func range(_ element: AXUIElement, _ name: String) -> CFRange? {
        guard let value = copy(element, name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var range = CFRange()
        return AXValueGetValue(axValue, .cfRange, &range) ? range : nil
    }

    static func focusedElement() -> AXUIElement? {
        element(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute)
    }
}
