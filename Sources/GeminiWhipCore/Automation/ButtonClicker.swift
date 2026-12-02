import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Result of attempting to click a UI button.
public struct ClickResult: Sendable {
    public let succeeded: Bool
    public let method: String
    public let detail: String?

    public init(succeeded: Bool, method: String, detail: String? = nil) {
        self.succeeded = succeeded
        self.method = method
        self.detail = detail
    }
}

/// Clicks Accessibility buttons via `AXPress`, with an optional `CGEvent` mouse fallback.
public enum ButtonClicker {
    public static func click(
        _ button: DiscoveredButton,
        in app: NSRunningApplication,
        mouseFallback: Bool,
        confirmAttributeUnsupported: (() -> Bool)? = nil
    ) -> ClickResult {
        let axErr = AXUIElementPerformAction(button.element, kAXPressAction as CFString)
        if axErr == .success {
            return ClickResult(succeeded: true, method: "AXPress")
        }
        if axErr == .attributeUnsupported, confirmAttributeUnsupported?() == true {
            return ClickResult(
                succeeded: true,
                method: "AXPress",
                detail: "AXError=\(axErr.rawValue); target window title confirmed"
            )
        }

        guard mouseFallback,
              let frame = button.descriptor.frame,
              frame.width > 0,
              frame.height > 0
        else {
            return ClickResult(
                succeeded: false,
                method: "AXPress",
                detail: "AXError=\(axErr.rawValue)"
            )
        }

        // Activate the target app and synthesize a left-click at the button center, restoring cursor position afterwards.
        if #available(macOS 14.0, *) {
            app.activate()
        } else {
            app.activate(options: .activateIgnoringOtherApps)
        }
        Thread.sleep(forTimeInterval: 0.08)

        let center = CGPoint(x: frame.midX, y: frame.midY)
        let previousPos = CGEvent(source: nil)?.location

        guard let source = CGEventSource(stateID: .hidSystemState),
              let moveEvent = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: center, mouseButton: .left),
              let downEvent = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: center, mouseButton: .left),
              let upEvent = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: center, mouseButton: .left)
        else {
            return ClickResult(
                succeeded: false,
                method: "CGEvent",
                detail: "AXPress failed (AXError=\(axErr.rawValue)) and CGEvent creation failed"
            )
        }

        moveEvent.post(tap: .cghidEventTap)
        downEvent.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.02)
        upEvent.post(tap: .cghidEventTap)

        if let prev = previousPos,
           let restoreEvent = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: prev, mouseButton: .left)
        {
            Thread.sleep(forTimeInterval: 0.02)
            restoreEvent.post(tap: .cghidEventTap)
        }

        return ClickResult(
            succeeded: true,
            method: "CGEvent",
            detail: "AXPress returned \(axErr.rawValue)"
        )
    }
}
