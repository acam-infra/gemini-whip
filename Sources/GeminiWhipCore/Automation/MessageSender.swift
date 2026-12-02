import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Sends text messages into the target Gemini window via clipboard paste (`Cmd+V`) + `Return`,
/// preserving and restoring the user's previous pasteboard items.
public enum MessageSender {
    private static let kVKAnsiV: CGKeyCode = 0x09
    private static let kVKReturn: CGKeyCode = 0x24

    public static func send(
        message: String,
        to match: TargetWindowMatch,
        inputElement: AXUIElement?,
        restorePreviousApp: Bool = false
    ) {
        send(
            message: message,
            to: match.app,
            window: match.primaryWindow,
            inputElement: inputElement,
            restorePreviousApp: restorePreviousApp
        )
    }

    public static func send(
        message: String,
        to app: NSRunningApplication,
        window: AXUIElement,
        inputElement: AXUIElement?,
        restorePreviousApp: Bool = false
    ) {
        let previousApp = restorePreviousApp ? NSWorkspace.shared.frontmostApplication : nil

        // 1. Activate the app and raise the specific target window.
        if #available(macOS 14.0, *) {
            app.activate()
        } else {
            app.activate(options: .activateIgnoringOtherApps)
        }
        _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        Thread.sleep(forTimeInterval: 0.35)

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

        postKeyPress(keyCode: kVKAnsiV, flags: .maskCommand)
        Thread.sleep(forTimeInterval: 0.18)

        postKeyPress(keyCode: kVKReturn)
        Thread.sleep(forTimeInterval: 0.25)

        // 5. Restore the original pasteboard contents.
        if pasteboard.changeCount == temporaryChangeCount {
            restorePasteboard(pasteboard, from: savedSnapshot)
        }

        // 6. Optionally restore focus to the user's previous frontmost application.
        if let prev = previousApp, prev.processIdentifier != app.processIdentifier {
            if #available(macOS 14.0, *) {
                prev.activate()
            } else {
                prev.activate(options: .activateIgnoringOtherApps)
            }
        }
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
