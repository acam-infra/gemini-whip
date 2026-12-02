import ApplicationServices
import CoreFoundation
import Foundation

/// Wraps macOS `AXObserver` to receive real-time Accessibility notifications on the current `CFRunLoop`.
///
/// Must be created, attached, and invalidated on the same thread that runs `CFRunLoopRunInMode`.
public final class AXEventMonitor {
    public typealias EventHandler = (AXTriggerEventKind) -> Void

    private static let trackedNotifications: [(String, AXTriggerEventKind)] = [
        (kAXSheetCreatedNotification as String, .sheetCreated),
        (kAXWindowCreatedNotification as String, .windowCreated),
        (kAXUIElementDestroyedNotification as String, .windowDestroyed),
        (kAXFocusedUIElementChangedNotification as String, .focusedChanged),
        (kAXMainWindowChangedNotification as String, .mainWindowChanged),
        (kAXLayoutChangedNotification as String, .layoutChanged),
        (kAXValueChangedNotification as String, .valueChanged),
    ]

    public private(set) var attachedPID: pid_t?
    private var observer: AXObserver?
    private var runLoopSource: CFRunLoopSource?
    private let handler: EventHandler

    public init(handler: @escaping EventHandler) {
        self.handler = handler
    }

    deinit {
        detach()
    }

    /// Attaches an `AXObserver` to `pid` on the current `CFRunLoop`.
    /// Returns the number of notifications successfully subscribed.
    @discardableResult
    public func attach(to pid: pid_t) -> Int {
        if attachedPID == pid, observer != nil {
            return Self.trackedNotifications.count
        }
        detach()

        var createdObserver: AXObserver?
        let createErr = AXObserverCreate(pid, axObserverCallback, &createdObserver)
        guard createErr == .success, let obs = createdObserver else {
            return 0
        }

        let appElement = AXUIElementCreateApplication(pid)
        AXHelpers.enableEnhancedAccessibility(for: appElement)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var subscribedCount = 0
        for (notificationName, _) in Self.trackedNotifications {
            let err = AXObserverAddNotification(obs, appElement, notificationName as CFString, refcon)
            if err == .success || err == .notificationAlreadyRegistered {
                subscribedCount += 1
            }
        }

        guard subscribedCount > 0 else {
            return 0
        }

        let source = AXObserverGetRunLoopSource(obs)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)

        self.observer = obs
        self.runLoopSource = source
        self.attachedPID = pid
        return subscribedCount
    }

    /// Detaches the observer from the current `CFRunLoop`.
    public func detach() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .defaultMode)
        }
        runLoopSource = nil
        observer = nil
        attachedPID = nil
    }

    fileprivate func handleRawNotification(_ notification: CFString) {
        let name = notification as String
        if let kind = AXTriggerEventKind(rawValue: name) {
            handler(kind)
        }
    }
}

private func axObserverCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let monitor = Unmanaged<AXEventMonitor>.fromOpaque(refcon).takeUnretainedValue()
    monitor.handleRawNotification(notification)
}
