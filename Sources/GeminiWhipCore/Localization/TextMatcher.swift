import CoreGraphics
import Foundation

/// Normalizes UI strings across locales for resilient comparison.
public enum TextNormalizer {
    /// Applies NFKC compatibility normalization, replaces curly quotes/apostrophes,
    /// collapses all Unicode whitespace (including NBSP U+00A0 and narrow NBSP U+202F)
    /// into single ASCII spaces, trims ends, and lowercases.
    public static func normalize(_ raw: String) -> String {
        let compat = raw.precomposedStringWithCompatibilityMapping
        var result = String()
        result.reserveCapacity(compat.count)

        var previousWasSpace = true // trims leading whitespace
        for scalar in compat.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !previousWasSpace {
                    result.append(" ")
                    previousWasSpace = true
                }
            } else {
                switch scalar.value {
                case 0x2018, 0x2019, 0x02BC: // curly single quotes / modifier apostrophe
                    result.append("'")
                case 0x201C, 0x201D: // curly double quotes
                    result.append("\"")
                default:
                    result.unicodeScalars.append(scalar)
                }
                previousWasSpace = false
            }
        }

        if result.last == " " {
            result.removeLast()
        }
        return result.lowercased()
    }
}

/// Pure, AXUIElement-independent representation of a discovered UI button.
/// Decoupled from Accessibility handles so matching logic is deterministic and unit-testable.
public struct ButtonDescriptor: Sendable, Equatable {
    public let role: String
    public let identifier: String
    public let title: String?
    public let descriptionText: String?
    public let helpText: String?
    public let valueText: String?
    public let childTexts: [String]
    public let enabled: Bool
    public let frame: CGRect?
    public let supportsPress: Bool

    public init(
        role: String = "AXButton",
        identifier: String = "",
        title: String? = nil,
        descriptionText: String? = nil,
        helpText: String? = nil,
        valueText: String? = nil,
        childTexts: [String] = [],
        enabled: Bool = true,
        frame: CGRect? = nil,
        supportsPress: Bool = true
    ) {
        self.role = role
        self.identifier = identifier
        self.title = title
        self.descriptionText = descriptionText
        self.helpText = helpText
        self.valueText = valueText
        self.childTexts = childTexts
        self.enabled = enabled
        self.frame = frame
        self.supportsPress = supportsPress
    }

    /// Unique non-empty primary label candidates (title, description, value, nested static text).
    public var primaryTexts: [String] {
        var result: [String] = []
        var seen = Set<String>()
        func add(_ raw: String?) {
            guard let raw else { return }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            result.append(trimmed)
        }
        add(title)
        add(descriptionText)
        add(valueText)
        for child in childTexts {
            add(child)
        }
        return result
    }

    /// All unique non-empty text candidates including `helpText`.
    public var allTexts: [String] {
        var result = primaryTexts
        if let help = helpText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !help.isEmpty,
           !result.contains(help) {
            result.append(help)
        }
        return result
    }

    public var summary: String {
        let labelStr = allTexts.isEmpty ? "<no text>" : allTexts.joined(separator: " | ")
        let idStr = identifier.isEmpty ? "" : " id=\(identifier)"
        let frameStr: String
        if let f = frame {
            frameStr = String(format: " frame=(%.0f,%.0f %.0fx%.0f)", f.origin.x, f.origin.y, f.size.width, f.size.height)
        } else {
            frameStr = ""
        }
        return "[\(role)] \"\(labelStr)\"\(idStr) enabled=\(enabled)\(frameStr)"
    }
}

/// Confidence tier for a matched permission button.
public enum PermissionMatchTier: Int, Comparable, Sendable {
    /// Matched via exact localized shortcut accessibility label or shortcut help text (highest confidence).
    case shortcutAnnotated = 2
    /// Matched via exact localized button label or user-supplied label.
    case exactLabel = 1

    public static func < (lhs: PermissionMatchTier, rhs: PermissionMatchTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct PermissionMatch: Sendable, Equatable {
    public let action: PermissionAction?
    public let tier: PermissionMatchTier
    public let matchedText: String
    public let reason: String

    public init(action: PermissionAction?, tier: PermissionMatchTier, matchedText: String, reason: String) {
        self.action = action
        self.tier = tier
        self.matchedText = matchedText
        self.reason = reason
    }
}


/// Native status badge exposed on `sidebar.conversation.*` buttons in `Gemini.app`.
public enum SidebarConversationStatus: String, Equatable, Sendable {
    case needsAttention = "needs-attention"
    case inProgress = "in-progress"
    case failed = "failed"
    case unread = "unread"
}

/// Matched sidebar conversation row with its extracted conversation ID and status badge.
public struct SidebarConversationMatch: Equatable, Sendable {
    public let conversationID: String
    public let status: SidebarConversationStatus
    public let rawLabel: String

    public init(conversationID: String, status: SidebarConversationStatus, rawLabel: String) {
        self.conversationID = conversationID
        self.status = status
        self.rawLabel = rawLabel
    }

    public func matchesWindowTitle(_ windowTitle: String) -> Bool {
        let label = TextNormalizer.normalize(rawLabel)
        guard let separator = label.lastIndex(where: { $0 == "," || $0 == "、" }) else { return false }
        var title = label[..<separator].trimmingCharacters(in: .whitespaces)
        if title.count > 1, title.first == "\"", title.last == "\"" {
            title = String(title.dropFirst().dropLast())
        }
        guard !title.isEmpty else { return false }
        let windowTitle = TextNormalizer.normalize(windowTitle)
        return windowTitle == title || windowTitle == "gemini - \(title)"
    }
}

public struct StopMatch: Sendable, Equatable {
    public let matchedText: String
    public let reason: String

    public init(matchedText: String, reason: String) {
        self.matchedText = matchedText
        self.reason = reason
    }
}

/// Language-independent button classifier backed by `LocalizationCatalog`.
public struct ButtonMatcher: Sendable {
    public let catalog: LocalizationCatalog
    public let customStopKeywords: [String]

    public init(catalog: LocalizationCatalog, customStopKeywords: [String] = []) {
        self.catalog = catalog
        self.customStopKeywords = customStopKeywords
            .map(TextNormalizer.normalize)
            .filter { !$0.isEmpty }
    }

    /// Evaluates whether a button indicates that Gemini is currently generating or running a task.
    public func matchStopButton(_ button: ButtonDescriptor) -> StopMatch? {
        guard button.enabled else { return nil }

        let normalizedAll = button.allTexts.map { ($0, TextNormalizer.normalize($0)) }
        guard !normalizedAll.isEmpty else { return nil }

        // Reject known unrelated stop buttons (e.g. "Stop reading aloud", "Stop sharing screen").
        for (_, norm) in normalizedAll {
            if catalog.excludedStopLabels.contains(norm) {
                return nil
            }
        }

        // 1. Exact localized stop labels loaded from Gemini.app's bundle + multilingual fallback.
        for (raw, norm) in normalizedAll {
            if catalog.stopLabels.contains(norm) {
                return StopMatch(matchedText: raw, reason: "localized-stop")
            }
        }

        // 2. Explicit user-provided stop keywords (substring match).
        if !customStopKeywords.isEmpty {
            for (raw, norm) in normalizedAll {
                for kw in customStopKeywords where norm.contains(kw) {
                    return StopMatch(matchedText: raw, reason: "custom-stop-keyword:\(kw)")
                }
            }
        }

        return nil
    }

    /// Evaluates whether a button matches a permission action (or custom user labels).
    public func matchPermissionButton(
        _ button: ButtonDescriptor,
        action: PermissionAction,
        customLabels: [String] = [],
        containsMatch: Bool = false,
        strictShortcutOnly: Bool = false
    ) -> PermissionMatch? {
        guard button.enabled else { return nil }

        // If the user provided explicit `--label` overrides, match strictly against those.
        if !customLabels.isEmpty {
            let normalizedTargets = customLabels.map(TextNormalizer.normalize).filter { !$0.isEmpty }
            for raw in button.allTexts {
                let candidate = TextNormalizer.normalize(raw)
                for target in normalizedTargets {
                    if containsMatch ? candidate.contains(target) : (candidate == target) {
                        return PermissionMatch(
                            action: nil,
                            tier: .exactLabel,
                            matchedText: raw,
                            reason: containsMatch ? "custom-contains" : "custom-exact"
                        )
                    }
                }
            }
            return nil
        }

        // Tier 1A: Shortcut accessibility label template match (e.g. "%@, keyboard shortcut Command Return").
        let axTemplates = catalog.permissionAccessibilityTemplates[action] ?? []
        for raw in button.primaryTexts {
            let candidate = TextNormalizer.normalize(raw)
            if axTemplates.contains(where: { $0.matchesNormalized(candidate) }) {
                return PermissionMatch(
                    action: action,
                    tier: .shortcutAnnotated,
                    matchedText: raw,
                    reason: "i18n-shortcut-axlabel"
                )
            }
        }

        // Tier 1B: Shortcut help text template match (e.g. "%@ (⌘ + Return)") or invariant macOS symbol cues on AXHelp.
        if let rawHelp = button.helpText, !rawHelp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let normalizedHelp = TextNormalizer.normalize(rawHelp)
            let helpTemplates = catalog.permissionHelpTemplates[action] ?? []
            if helpTemplates.contains(where: { $0.matchesNormalized(normalizedHelp) }) {
                return PermissionMatch(
                    action: action,
                    tier: .shortcutAnnotated,
                    matchedText: rawHelp,
                    reason: "i18n-shortcut-help"
                )
            }
            if matchesShortcutHelpSymbolCue(normalizedHelp, action: action, primaryTexts: button.primaryTexts) {
                return PermissionMatch(
                    action: action,
                    tier: .shortcutAnnotated,
                    matchedText: rawHelp,
                    reason: "shortcut-symbol-cue"
                )
            }
        }

        if strictShortcutOnly {
            return nil
        }

        // Tier 2: Exact localized standalone button label (for sheets/cards without shortcut suffix).
        let exactSet = catalog.permissionLabels[action] ?? []
        for raw in button.primaryTexts {
            let candidate = TextNormalizer.normalize(raw)
            if exactSet.contains(candidate) {
                return PermissionMatch(
                    action: action,
                    tier: .exactLabel,
                    matchedText: raw,
                    reason: "i18n-exact-label"
                )
            }
        }

        return nil
    }

    /// Language-invariant fallback on `AXHelp`: verifies both the macOS modifier symbol combination
    /// AND that the button's primary label matches a known permission label (preventing false positives
    /// on unrelated toolbar buttons that also use ⌘+Return).
    private func matchesShortcutHelpSymbolCue(
        _ normalizedHelp: String,
        action: PermissionAction,
        primaryTexts: [String]
    ) -> Bool {
        let exactSet = catalog.permissionLabels[action] ?? []
        let hasKnownLabel = primaryTexts.contains { exactSet.contains(TextNormalizer.normalize($0)) }
        guard hasKnownLabel else { return false }

        let hasCmd = normalizedHelp.contains("⌘")
        let hasOpt = normalizedHelp.contains("⌥")
        let hasShift = normalizedHelp.contains("⇧")

        switch action {
        case .allow:
            return hasCmd && !hasOpt && !hasShift
        case .allowChat:
            return hasCmd && hasOpt && !hasShift
        case .allowAlways:
            return hasCmd && hasShift && !hasOpt
        case .deny:
            return !hasCmd && (normalizedHelp.contains("(esc") || normalizedHelp.contains("escape"))
        }
    }

    /// Inspects a `sidebar.conversation.*` button to detect native status badges
    /// (such as "Needs attention" / "需要注意", "In progress" / "进行中", "Unread" / "未读", "Failed" / "失败").
    public func matchSidebarConversation(_ button: ButtonDescriptor) -> SidebarConversationMatch? {
        guard button.enabled, let convID = sidebarConversationID(button) else { return nil }
        return matchSidebarStatus(button, conversationID: convID)
    }

    func sidebarConversationID(_ button: ButtonDescriptor) -> String? {
        let prefix = "sidebar.conversation."
        guard button.identifier.hasPrefix(prefix) else { return nil }
        let id = String(button.identifier.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    private func matchSidebarStatus(_ button: ButtonDescriptor, conversationID: String) -> SidebarConversationMatch? {
        let candidates = button.allTexts.compactMap { raw -> (raw: String, badge: String)? in
            let label = TextNormalizer.normalize(raw)
            // NFKC folds a full-width comma to an ASCII comma. A bare title is not a badge.
            guard let separator = label.lastIndex(where: { $0 == "," || $0 == "、" }) else { return nil }
            let badge = label[label.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            return badge.isEmpty ? nil : (raw, badge)
        }
        let statuses: [(SidebarConversationStatus, Set<String>)] = [
            (.needsAttention, catalog.sidebarNeedsAttentionLabels),
            (.inProgress, catalog.sidebarInProgressLabels),
            (.failed, catalog.sidebarFailedLabels),
            (.unread, catalog.sidebarUnreadLabels),
        ]
        for (status, labels) in statuses {
            if let candidate = candidates.first(where: { labels.contains($0.badge) }) {
                return SidebarConversationMatch(conversationID: conversationID, status: status, rawLabel: candidate.raw)
            }
        }
        return nil
    }
}
