import ApplicationServices
import CoreGraphics
import Foundation

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Hashable wrapper around `AXUIElement` using CoreFoundation identity (`CFHash` / `CFEqual`).
public struct AXElementRef: Hashable {
    public let element: AXUIElement

    public init(_ element: AXUIElement) {
        self.element = element
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(CFHash(element))
    }

    public static func == (lhs: AXElementRef, rhs: AXElementRef) -> Bool {
        CFEqual(lhs.element, rhs.element)
    }
}

/// Low-level wrappers over macOS Accessibility (AXUIElement) C APIs.
public enum AXHelpers {
    /// Checks whether this process has macOS Accessibility permission, optionally prompting the user.
    public static func isProcessTrusted(prompt: Bool) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Enables manual and enhanced accessibility trees (needed for Electron/WebView/SwiftUI hybrids).
    public static func enableEnhancedAccessibility(for appElement: AXUIElement) {
        _ = AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        _ = AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    public static func copyAttributeWithError(_ element: AXUIElement, _ attribute: String) -> (CFTypeRef?, AXError) {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return (err == .success ? value : nil, err)
    }

    public static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        copyAttributeWithError(element, attribute).0
    }

    public static func copyString(_ element: AXUIElement, _ attribute: String) -> String? {
        guard let value = copyAttribute(element, attribute) else { return nil }
        if let str = value as? String {
            return str
        }
        if let attrStr = value as? NSAttributedString {
            return attrStr.string
        }
        return nil
    }

    public static func copyBool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        guard let num = copyAttribute(element, attribute) as? NSNumber else { return nil }
        return num.boolValue
    }

    public static func copyElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copyAttribute(element, attribute),
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            return nil
        }
        return (value as! AXUIElement)
    }

    public static func copyElements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        guard let value = copyAttribute(element, attribute) else { return [] }
        return (value as? [AXUIElement]) ?? []
    }

    public static func copyActions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        let err = AXUIElementCopyActionNames(element, &names)
        guard err == .success, let actions = names as? [String] else { return [] }
        return actions
    }

    public static func copyFrame(_ element: AXUIElement) -> CGRect? {
        guard let posVal = copyAttribute(element, kAXPositionAttribute),
              let sizeVal = copyAttribute(element, kAXSizeAttribute),
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID()
        else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
        else {
            return nil
        }

        return CGRect(origin: point, size: size)
    }

    /// Enumerates visible windows for a given PID, prioritizing focused and main windows.
    public static func findWindows(for pid: pid_t) -> (windows: [AXUIElement], axError: AXError) {
        let appElement = AXUIElementCreateApplication(pid)
        enableEnhancedAccessibility(for: appElement)

        var collected: [AXUIElement] = []
        if let focused = copyElement(appElement, kAXFocusedWindowAttribute) {
            collected.append(focused)
        }
        if let main = copyElement(appElement, kAXMainWindowAttribute) {
            collected.append(main)
        }

        let (winsVal, err) = copyAttributeWithError(appElement, kAXWindowsAttribute)
        if let wins = winsVal as? [AXUIElement] {
            collected.append(contentsOf: wins)
        }

        if collected.isEmpty {
            // Fallback for floating panels, popovers, or sheets exposed only via AXChildren.
            let childWins = copyElements(appElement, kAXChildrenAttribute).filter { child in
                let role = copyString(child, kAXRoleAttribute) ?? ""
                return role == (kAXWindowRole as String) || role == "AXPopover" || role == "AXSheet"
            }
            collected.append(contentsOf: childWins)
        }

        var unique: [AXUIElement] = []
        var seen = Set<AXElementRef>()
        for win in collected {
            if seen.insert(AXElementRef(win)).inserted {
                unique.append(win)
            }
        }
        return (unique, err)
    }

    /// Retrieves the stable `CGWindowID` backing an `AXUIElement` window when available.
    public static func windowID(for element: AXUIElement) -> UInt32? {
        var wid: CGWindowID = 0
        let err = _AXUIElementGetWindow(element, &wid)
        return (err == .success && wid != 0) ? wid : nil
    }
}
