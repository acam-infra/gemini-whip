import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Sends to an explicitly selected Gemini composer using Accessibility, or uses
/// clipboard paste and Return when the target application has foreground focus.
public enum MessageSender {
    private static let kVKAnsiV: CGKeyCode = 0x09
    private static let kVKReturn: CGKeyCode = 0x24

    public static func send(
        message: String,
        to match: TargetWindowMatch,
        inputElement: AXUIElement?,
        restorePreviousApp: Bool = false,
        inBackground: Bool = false
    ) -> Bool {
        send(
            message: message,
            to: match.app,
            window: match.primaryWindow,
            inputElement: inputElement,
            restorePreviousApp: restorePreviousApp,
            inBackground: inBackground
        )
    }

    public static func send(
        message: String,
        to app: NSRunningApplication,
        window: AXUIElement,
        inputElement: AXUIElement?,
        restorePreviousApp: Bool = false,
        inBackground: Bool = false
    ) -> Bool {
        if inBackground {
            return sendViaAccessibility(message, to: app, window: window, input: inputElement)
        }
        let previousApp = restorePreviousApp ? NSWorkspace.shared.frontmostApplication : nil

        // 1. Activate the app and raise the specific target window.
        if #available(macOS 14.0, *) {
            app.activate()
        } else {
            app.activate(options: .activateIgnoringOtherApps)
        }
        _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        Thread.sleep(forTimeInterval: 0.35)
        guard app.isActive else { return false }

        // 2. Focus the detected composer input element if available.
        if let input = inputElement {
            _ = AXUIElementSetAttributeValue(input, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            Thread.sleep(forTimeInterval: 0.15)
        }

        // 3. Snapshot all current pasteboard items (preserving text, rich text, images, etc.).
        let pasteboard = NSPasteboard.general
        let savedSnapshot = snapshotPasteboard(pasteboard)

        // 4. Write message and paste via Cmd+V (works reliably for all Unicode / CJK / emoji text).
        pasteboard.clearContents()
        pasteboard.setString(message, forType: .string)
        let temporaryChangeCount = pasteboard.changeCount
        Thread.sleep(forTimeInterval: 0.08)

        if app.isActive {
            postKeyPress(keyCode: kVKAnsiV, flags: .maskCommand)
            Thread.sleep(forTimeInterval: 0.18)
        }
        let sent = app.isActive
        if sent {
            postKeyPress(keyCode: kVKReturn)
            Thread.sleep(forTimeInterval: 0.25)
        }

        // 5. Restore the original pasteboard contents.
        if pasteboard.changeCount == temporaryChangeCount {
            restorePasteboard(pasteboard, from: savedSnapshot)
        }

        // 6. Optionally restore focus to the user's previous frontmost application.
        if app.isActive, let prev = previousApp, prev.processIdentifier != app.processIdentifier {
            if #available(macOS 14.0, *) {
                prev.activate()
            } else {
                prev.activate(options: .activateIgnoringOtherApps)
            }
        }
        return sent
    }

    private static func sendViaAccessibility(
        _ message: String,
        to app: NSRunningApplication,
        window: AXUIElement,
        input: AXUIElement?
    ) -> Bool {
        guard let input else { return false }
        let (_, valueError) = AXHelpers.copyAttributeWithError(input, kAXValueAttribute)
        guard valueError == .noValue || AXHelpers.copyString(input, kAXValueAttribute) == "" else { return false }
        guard AXUIElementSetAttributeValue(input, kAXValueAttribute as CFString, message as CFString) == .success else {
            return false
        }

        let snapshot = WindowInspector.inspectWindow(window, in: app)
        if AXHelpers.copyString(input, kAXValueAttribute) == message,
           let button = snapshot.buttons.first(where: {
               $0.descriptor.identifier == "send_button" && $0.descriptor.enabled && $0.descriptor.supportsPress
           }),
           AXUIElementPerformAction(button.element, kAXPressAction as CFString) == .success {
            return true
        }
        if AXHelpers.copyString(input, kAXValueAttribute) == message {
            _ = AXUIElementSetAttributeValue(input, kAXValueAttribute as CFString, "" as CFString)
        }
        return false
    }

    private static func postKeyPress(keyCode: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            return
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.03)
        keyUp.post(tap: .cghidEventTap)
    }

    private struct PasteboardSnapshot {
        let items: [[NSPasteboard.PasteboardType: Data]]
    }

    private static func snapshotPasteboard(_ pasteboard: NSPasteboard) -> PasteboardSnapshot {
        guard let items = pasteboard.pasteboardItems else {
            return PasteboardSnapshot(items: [])
        }
        var captured: [[NSPasteboard.PasteboardType: Data]] = []
        for item in items {
            var map: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    map[type] = data
                }
            }
            if !map.isEmpty {
                captured.append(map)
            }
        }
        return PasteboardSnapshot(items: captured)
    }

    private static func restorePasteboard(_ pasteboard: NSPasteboard, from snapshot: PasteboardSnapshot) {
        pasteboard.clearContents()
        guard !snapshot.items.isEmpty else { return }
        var restoredItems: [NSPasteboardItem] = []
        for entry in snapshot.items {
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            restoredItems.append(item)
        }
        pasteboard.writeObjects(restoredItems)
    }
}
