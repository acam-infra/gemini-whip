import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// A live Accessibility button paired with its extracted pure `ButtonDescriptor`.
public struct DiscoveredButton {
    public let element: AXUIElement
    public let descriptor: ButtonDescriptor
}

/// Single-pass UI snapshot of a target application window.
public struct WindowSnapshot {
    public let buttons: [DiscoveredButton]
    public let inputElement: AXUIElement?
    public let inputFrame: CGRect?
    public let contentHash: UInt64
    public let visitedNodeCount: Int
}

/// Performs a single-pass breadth-first Accessibility traversal to collect buttons,
/// the best chat input field, and a stable text content hash.
public enum WindowInspector {
    public struct Limits: Sendable {
        public var maxDepth: Int
        public var maxNodes: Int
        public var buttonTextDepth: Int

        public init(maxDepth: Int = 45, maxNodes: Int = 6000, buttonTextDepth: Int = 4) {
            self.maxDepth = maxDepth
            self.maxNodes = maxNodes
            self.buttonTextDepth = buttonTextDepth
        }
    }

    private struct InputCandidate {
        let element: AXUIElement
        let isTextArea: Bool
        let frame: CGRect?
        let order: Int
    }

    public static func inspect(
        match: TargetWindowMatch,
        includeAllAppWindows: Bool = true,
        limits: Limits = Limits()
    ) -> WindowSnapshot {
        let appElement = AXUIElementCreateApplication(match.app.processIdentifier)
        AXHelpers.enableEnhancedAccessibility(for: appElement)

        // Build deduplicated traversal roots, prioritizing focused/main windows and floating sheets.
        var roots: [AXUIElement] = [match.primaryWindow]
        if includeAllAppWindows && match.isNativeBundle {
            roots.append(contentsOf: match.allWindows)
            roots.append(contentsOf: AXHelpers.copyElements(appElement, kAXChildrenAttribute))
        }

        var visited = Set<AXElementRef>()
        var queue: [(AXUIElement, Int)] = []
        for root in roots {
            let ref = AXElementRef(root)
            if visited.insert(ref).inserted {
                queue.append((root, 0))
            }
        }

        var buttons: [DiscoveredButton] = []
        var inputCandidates: [InputCandidate] = []
        var contentHash: UInt64 = 14_695_981_039_346_656_037 // FNV-1a 64-bit offset basis
        var cursor = 0

        while cursor < queue.count && visited.count < limits.maxNodes {
            let (node, depth) = queue[cursor]
            cursor += 1

            let role = AXHelpers.copyString(node, kAXRoleAttribute) ?? ""

            if isButtonRole(role) {
                let descriptor = extractButtonDescriptor(node, role: role, maxTextDepth: limits.buttonTextDepth)
                buttons.append(DiscoveredButton(element: node, descriptor: descriptor))
            } else if role == (kAXTextAreaRole as String) || role == (kAXTextFieldRole as String) {
                let enabled = AXHelpers.copyBool(node, kAXEnabledAttribute) ?? true
                let subrole = AXHelpers.copyString(node, kAXSubroleAttribute) ?? ""
                if enabled && subrole != "AXSearchField" {
                    let frame = AXHelpers.copyFrame(node)
                    inputCandidates.append(InputCandidate(
                        element: node,
                        isTextArea: role == (kAXTextAreaRole as String),
                        frame: frame,
                        order: inputCandidates.count
                    ))
                }
            } else if role == (kAXStaticTextRole as String) || role == "AXHeading" {
                if let value = AXHelpers.copyString(node, kAXValueAttribute), !value.isEmpty {
                    fnv1aUpdate(&contentHash, value)
                } else if let title = AXHelpers.copyString(node, kAXTitleAttribute), !title.isEmpty {
                    fnv1aUpdate(&contentHash, title)
                }
            }

            if depth >= limits.maxDepth { continue }

            // Prioritize AXSheets over regular children so confirmation modals are visited early.
            var nextNodes = AXHelpers.copyElements(node, "AXSheets")
            nextNodes.append(contentsOf: AXHelpers.copyElements(node, kAXChildrenAttribute))

            for child in nextNodes {
                if visited.count >= limits.maxNodes { break }
                if visited.insert(AXElementRef(child)).inserted {
                    queue.append((child, depth + 1))
                }
            }
        }

        let bestInput = selectBestInput(from: inputCandidates)

        return WindowSnapshot(
            buttons: buttons,
            inputElement: bestInput?.element,
            inputFrame: bestInput?.frame,
            contentHash: contentHash,
            visitedNodeCount: visited.count
        )
    }


    /// Performs a single-pass breadth-first traversal scoped strictly to a single window
    /// (plus any sheets attached to that window) for isolated multi-window monitoring.
    public static func inspectWindow(
        _ window: AXUIElement,
        in app: NSRunningApplication,
        limits: Limits = Limits()
    ) -> WindowSnapshot {
        let singleMatch = TargetWindowMatch(
            app: app,
            primaryWindow: window,
            allWindows: [window],
            windowTitle: AXHelpers.copyString(window, kAXTitleAttribute) ?? "",
            source: "window",
            isNativeBundle: false
        )
        return inspect(match: singleMatch, includeAllAppWindows: false, limits: limits)
    }

    private static func isButtonRole(_ role: String) -> Bool {
        role == (kAXButtonRole as String) || role == "AXPopUpButton" || role == "AXMenuButton"
    }

    private static func extractButtonDescriptor(
        _ element: AXUIElement,
        role: String,
        maxTextDepth: Int
    ) -> ButtonDescriptor {
        let title = AXHelpers.copyString(element, kAXTitleAttribute)
        let desc = AXHelpers.copyString(element, kAXDescriptionAttribute)
        let help = AXHelpers.copyString(element, kAXHelpAttribute)
        let value = AXHelpers.copyString(element, kAXValueAttribute)
        let identifier = AXHelpers.copyString(element, kAXIdentifierAttribute) ?? ""
        let enabled = AXHelpers.copyBool(element, kAXEnabledAttribute) ?? true
        let frame = AXHelpers.copyFrame(element)
        let actions = AXHelpers.copyActions(element)
        let supportsPress = actions.contains(kAXPressAction as String)

        // SwiftUI buttons often store visible labels inside nested AXStaticText children.
        var childTexts: [String] = []
        var seen = Set<String>()
        func walkText(_ node: AXUIElement, depth: Int) {
            guard depth <= maxTextDepth else { return }
            for child in AXHelpers.copyElements(node, kAXChildrenAttribute) {
                let childRole = AXHelpers.copyString(child, kAXRoleAttribute) ?? ""
                if childRole == (kAXStaticTextRole as String) || childRole == (kAXTextFieldRole as String) {
                    for attr in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                        if let text = AXHelpers.copyString(child, attr)?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                           !text.isEmpty,
                           seen.insert(text).inserted
                        {
                            childTexts.append(text)
                        }
                    }
                }
                walkText(child, depth: depth + 1)
            }
        }
        walkText(element, depth: 0)

        return ButtonDescriptor(
            role: role,
            identifier: identifier,
            title: title,
            descriptionText: desc,
            helpText: help,
            valueText: value,
            childTexts: childTexts,
            enabled: enabled,
            frame: frame,
            supportsPress: supportsPress
        )
    }

    /// Selects the most likely chat composer input:
    /// prefers `AXTextArea` over `AXTextField`, and among equals prefers the lower-on-screen / wider field.
    private static func selectBestInput(from candidates: [InputCandidate]) -> InputCandidate? {
        candidates.max { lhs, rhs in
            if lhs.isTextArea != rhs.isTextArea {
                return !lhs.isTextArea && rhs.isTextArea
            }
            if let lf = lhs.frame, let rf = rhs.frame {
                // In macOS Accessibility coordinates, larger midY is closer to the bottom of the screen.
                if abs(lf.midY - rf.midY) > 20 {
                    return lf.midY < rf.midY
                }
                let lArea = lf.width * lf.height
                let rArea = rf.width * rf.height
                if abs(lArea - rArea) > 100 {
                    return lArea < rArea
                }
            }
            return lhs.order < rhs.order
        }
    }

    /// Deterministic FNV-1a 64-bit hash update so content change detection is stable across runs.
    private static func fnv1aUpdate(_ hash: inout UInt64, _ string: String) {
        let prime: UInt64 = 1_099_511_628_211
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= prime
        }
        // Null separator between distinct text nodes.
        hash ^= 0xFF
        hash &*= prime
    }
}
