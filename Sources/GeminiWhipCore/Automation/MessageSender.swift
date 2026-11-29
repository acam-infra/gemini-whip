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
        inputElement: AXUIElement?
    ) {
        // 1. Activate the app and raise the target window.
        if #available(macOS 14.0, *) {
            match.app.activate()
        } else {
            match.app.activate(options: .activateIgnoringOtherApps)
        }
        _ = AXUIElementPerformAction(match.primaryWindow, kAXRaiseAction as CFString)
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
        Thread.sleep(forTimeInterval: 0.08)

        postKeyPress(keyCode: kVKAnsiV, flags: .maskCommand)
        Thread.sleep(forTimeInterval: 0.18)

        postKeyPress(keyCode: kVKReturn)
        Thread.sleep(forTimeInterval: 0.25)

        // 5. Restore the original pasteboard contents.
        restorePasteboard(pasteboard, from: savedSnapshot)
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
        guard !snapshot.items.isEmpty else { return }
        pasteboard.clearContents()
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
