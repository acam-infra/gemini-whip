import Foundation

/// Supported permission button intents in Gemini.app confirmation prompts.
public enum PermissionAction: String, CaseIterable, Sendable {
    case allow = "allow"
    case allowChat = "allow-chat"
    case allowAlways = "allow-always"
    case deny = "deny"

    public var displayName: String { rawValue }
}

/// A parsed localization format template such as `"%@, keyboard shortcut Command Return"`
/// normalized for language-agnostic prefix/suffix matching.
public struct FormatTemplate: Hashable, Sendable {
    public let raw: String
    public let normalizedPrefix: String
    public let normalizedSuffix: String

    public init?(raw: String) {
        let normalized = TextNormalizer.normalize(raw)
        let placeholder: String
        if normalized.contains("%@") {
            placeholder = "%@"
        } else if normalized.contains("%1$@") {
            placeholder = "%1$@"
        } else {
            return nil
        }

        guard let range = normalized.range(of: placeholder) else { return nil }
        let prefix = String(normalized[..<range.lowerBound])
        let suffix = String(normalized[range.upperBound...])

        // Require at least one non-empty anchor so the template cannot match arbitrary text.
        guard !prefix.trimmingCharacters(in: .whitespaces).isEmpty ||
              !suffix.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }

        self.raw = raw
        self.normalizedPrefix = prefix
        self.normalizedSuffix = suffix
    }

    /// Returns true when the normalized candidate wraps a non-empty button title with this template's prefix and suffix.
    public func matchesNormalized(_ candidate: String) -> Bool {
        guard candidate.hasPrefix(normalizedPrefix), candidate.hasSuffix(normalizedSuffix) else {
            return false
        }
        let minLength = normalizedPrefix.count + normalizedSuffix.count + 1
        guard candidate.count >= minLength else { return false }

        let start = candidate.index(candidate.startIndex, offsetBy: normalizedPrefix.count)
        let end = candidate.index(candidate.endIndex, offsetBy: -normalizedSuffix.count)
        guard start < end else { return false }

        let inner = candidate[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return !inner.isEmpty
    }

    /// Renders this template with a localized title string.
    public func render(with title: String) -> String {
        if raw.contains("%1$@") {
            return raw.replacingOccurrences(of: "%1$@", with: title)
        }
        return raw.replacingOccurrences(of: "%@", with: title)
    }
}

/// Runtime i18n catalog dynamically extracted from Gemini.app's `.lproj` string tables,
/// supplemented with built-in multilingual fallbacks.
public struct LocalizationCatalog: Sendable {
    public let bundlePath: String?
    public let loadedLocales: [String]
    public let stopLabels: Set<String>
    public let excludedStopLabels: Set<String>
    public let permissionLabels: [PermissionAction: Set<String>]
    public let permissionAccessibilityTemplates: [PermissionAction: [FormatTemplate]]
    public let permissionHelpTemplates: [PermissionAction: [FormatTemplate]]
    public let sidebarNeedsAttentionLabels: Set<String>
    public let sidebarInProgressLabels: Set<String>
    public let sidebarUnreadLabels: Set<String>
    public let sidebarFailedLabels: Set<String>

    /// Known Gemini.app `.strings` keys mapped to semantic categories.
    enum Keys {
        static let stopAppKeys: [String] = [
            "CHAT_INPUT_STOP_RESPONSE",
            "AGENT_WORK_PANE_STOP_BUTTON",
            "PROCESSING_TIMELINE_STOP_BUTTON",
            "SPARK_BACKGROUND_TASKS_STOP",
            "STOP",
            "STREAM_TO_CURSOR_STOP",
            "VIRTUAL_DISPLAY_STOP_TASK",
            "YOUR_GEMINI_VEGA_STOP",
            "YOUR_GEMINI_VEGA_STOP_HELP",
            "AGENT_BROWSER_STOP",
        ]

        static let sidebarNeedsAttentionSharedKeys: [String] = [
            "CONVERSATION_STATUS_BADGE_NEEDS_ATTENTION_A11Y_VALUE",
        ]

        static let sidebarNeedsAttentionAppKeys: [String] = [
            "SIDEBAR_TASK_BADGE_NEEDS_ATTENTION",
        ]

        static let sidebarInProgressSharedKeys: [String] = [
            "CONVERSATION_STATUS_BADGE_IN_PROGRESS_A11Y_VALUE",
        ]

        static let sidebarUnreadSharedKeys: [String] = [
            "CONVERSATION_STATUS_BADGE_UNREAD_A11Y_VALUE",
            "GEMINI_SIDEBAR_ROW_UNREAD_ACCESSIBILITY_LABEL",
        ]

        static let sidebarFailedSharedKeys: [String] = [
            "CONVERSATION_STATUS_BADGE_FAILED_A11Y_VALUE",
        ]

        static let stopSharedKeys: [String] = [
            "IMAGE_EDITOR_INPUT_BOX_STOP_BUTTON",
            "VegaTaskStopTaskAction",
        ]

        static let excludedStopAppKeys: [String] = [
            "STOP_VOICE_SAMPLE_ACCESSIBILITY_LABEL",
            "LIVE_IN_WINDOW_STOP_SCREEN_SHARE_ACCESSIBILITY_LABEL",
            "YOUR_GEMINI_VEGA_STOP_VOICE_INPUT",
            "AGENT_BROWSER_ANNOTATION_STOP_SELECTING_HELP",
            "AGENT_BROWSER_STOP_LOADING",
            "AGENT_BROWSER_STOP_LOADING_HELP",
        ]

        static let excludedStopSharedKeys: [String] = [
            "TTS_PLAYBACK_CARD_DISMISS_BUTTON",
        ]

        static let permissionAppKeys: [PermissionAction: [String]] = [
            .allow: [
                "InlineConfirmationAllowButton",
                "InlineConfirmationAllowOnceButton",
                "ComputerUsePermissionAllowOnce",
                "COMPUTER_CONTROL_ALLOW",
                "AGENT_BROWSER_PERMISSION_ALLOW",
                "AGENT_BROWSER_SITE_APPROVAL_ALLOW",
                "AGENT_BROWSER_APPROVAL_PILL_TITLE",
                "CONNECTED_FOLDERS_ALLOW_BUTTON",
                "CUSTOM_MCP_CONSENT_ALLOW_BUTTON",
                "PERSISTENT_COMPUTER_USE_WARNING_ALLOW_BUTTON",
                "IMMERSIVE_ARTIFACT_MEDIA_CAPTURE_PERMISSION_ALLOW",
                "MessagesPermissionAllowButtonTitle",
                "SPARK_TASK_NOTIFICATION_ALLOW_ACTION_TITLE",
                "ALWAYS_ALLOW_NETWORK_ACCESS_DISCLAIMER_CONFIRM_BUTTON",
            ],
            .allowChat: [
                "ComputerUsePermissionAllowForChat",
            ],
            .allowAlways: [
                "ComputerUsePermissionAlwaysAllow",
                "BROWSER_SETTINGS_PERMISSION_ALWAYS_ALLOW",
            ],
            .deny: [
                "ComputerUsePermissionDeny",
                "ComputerUsePermissionDontAllow",
                "AGENT_BROWSER_DENY",
                "AGENT_BROWSER_CARD_DONT_ALLOW",
                "COMPUTER_CONTROL_DONT_ALLOW",
                "PERSISTENT_COMPUTER_USE_WARNING_DENY_BUTTON",
                "IMMERSIVE_ARTIFACT_MEDIA_CAPTURE_PERMISSION_DONT_ALLOW",
                "SPARK_TASK_NOTIFICATION_DENY_ACTION_TITLE",
            ],
        ]

        static let permissionSharedKeys: [PermissionAction: [String]] = [
            .allow: [
                "CANVAS_CODE_PREVIEW_CONSENT_ALLOW_ONCE",
            ],
            .allowChat: [
                "CANVAS_CODE_PREVIEW_CONSENT_ALLOW_FOR_CHAT",
            ],
            .allowAlways: [
                "CUSTOMIZE_ACTION_PERMISSION_ALWAYS_ALLOW",
            ],
            .deny: [
                "CANVAS_CODE_PREVIEW_CONSENT_DONT_ALLOW",
                "CUSTOMIZE_ACTION_PERMISSION_DENY",
                "REMY_WEBVIEW_AUTHORIZATION_CARD_DECLINE",
            ],
        ]

        static let shortcutAccessibilityKey: [PermissionAction: String] = [
            .allow: "PERMISSION_BUTTON_SHORTCUT_ALLOW_ONCE_ACCESSIBILITY_LABEL_FORMAT",
            .allowChat: "PERMISSION_BUTTON_SHORTCUT_ALLOW_FOR_THREAD_ACCESSIBILITY_LABEL_FORMAT",
            .allowAlways: "PERMISSION_BUTTON_SHORTCUT_ALLOW_ALWAYS_ACCESSIBILITY_LABEL_FORMAT",
            .deny: "PERMISSION_BUTTON_SHORTCUT_DENY_ACCESSIBILITY_LABEL_FORMAT",
        ]

        static let shortcutHelpKey: [PermissionAction: String] = [
            .allow: "PERMISSION_BUTTON_SHORTCUT_ALLOW_ONCE_HELP_TEXT_FORMAT",
            .allowChat: "PERMISSION_BUTTON_SHORTCUT_ALLOW_FOR_THREAD_HELP_TEXT_FORMAT",
            .allowAlways: "PERMISSION_BUTTON_SHORTCUT_ALLOW_ALWAYS_HELP_TEXT_FORMAT",
            .deny: "PERMISSION_BUTTON_SHORTCUT_DENY_HELP_TEXT_FORMAT",
        ]
    }

    /// Loads a catalog from a native app bundle (if available), resolving the active locales
    /// or all available `.lproj` directories when `loadAllLocales` is true.
    public static func load(
        bundleURL: URL?,
        preferredLanguages: [String],
        loadAllLocales: Bool = false
    ) -> LocalizationCatalog {
        var stopSet = Set(FallbackStrings.stopLabels.map(TextNormalizer.normalize))
        var excludedStopSet = Set(FallbackStrings.excludedStopLabels.map(TextNormalizer.normalize))
        var sidebarNeedsAttentionSet = Set(FallbackStrings.sidebarNeedsAttentionLabels.map(TextNormalizer.normalize))
        var sidebarInProgressSet = Set(FallbackStrings.sidebarInProgressLabels.map(TextNormalizer.normalize))
        var sidebarUnreadSet = Set(FallbackStrings.sidebarUnreadLabels.map(TextNormalizer.normalize))
        var sidebarFailedSet = Set(FallbackStrings.sidebarFailedLabels.map(TextNormalizer.normalize))
        var permLabels: [PermissionAction: Set<String>] = [:]
        var axTemplateSets: [PermissionAction: Set<FormatTemplate>] = [:]
        var helpTemplateSets: [PermissionAction: Set<FormatTemplate>] = [:]

        for action in PermissionAction.allCases {
            permLabels[action] = Set(FallbackStrings.permissionLabels(for: action).map(TextNormalizer.normalize))
            axTemplateSets[action] = Set(FallbackStrings.shortcutAccessibilityTemplates(for: action).compactMap(FormatTemplate.init))
            helpTemplateSets[action] = Set(FallbackStrings.shortcutHelpTemplates(for: action).compactMap(FormatTemplate.init))
        }

        var loadedLocales: [String] = []

        if let bundleURL, let bundle = Bundle(url: bundleURL) {
            let lprojNames = resolveLprojDirectories(
                in: bundle,
                preferredLanguages: preferredLanguages,
                loadAll: loadAllLocales
            )
            loadedLocales = lprojNames

            for lproj in lprojNames {
                let appTable = loadStringsTable(bundle: bundle, table: "App", localization: lproj)
                let sharedTable = loadStringsTable(bundle: bundle, table: "Shared", localization: lproj)

                for key in Keys.stopAppKeys {
                    if let val = appTable[key] { stopSet.insert(TextNormalizer.normalize(val)) }
                }
                for key in Keys.stopSharedKeys {
                    if let val = sharedTable[key] { stopSet.insert(TextNormalizer.normalize(val)) }
                }
                for key in Keys.excludedStopAppKeys {
                    if let val = appTable[key] { excludedStopSet.insert(TextNormalizer.normalize(val)) }
                }
                for key in Keys.excludedStopSharedKeys {
                    if let val = sharedTable[key] { excludedStopSet.insert(TextNormalizer.normalize(val)) }
                }
                for key in Keys.sidebarNeedsAttentionSharedKeys {
                    if let val = sharedTable[key] { sidebarNeedsAttentionSet.insert(TextNormalizer.normalize(val)) }
                }
                for key in Keys.sidebarNeedsAttentionAppKeys {
                    if let val = appTable[key] { sidebarNeedsAttentionSet.insert(TextNormalizer.normalize(val)) }
                }
                for key in Keys.sidebarInProgressSharedKeys {
                    if let val = sharedTable[key] { sidebarInProgressSet.insert(TextNormalizer.normalize(val)) }
                }
                for key in Keys.sidebarUnreadSharedKeys {
                    if let val = sharedTable[key] { sidebarUnreadSet.insert(TextNormalizer.normalize(val)) }
                }
                for key in Keys.sidebarFailedSharedKeys {
                    if let val = sharedTable[key] { sidebarFailedSet.insert(TextNormalizer.normalize(val)) }
                }

                for action in PermissionAction.allCases {
                    var actionRawTitles: [String] = []

                    for key in Keys.permissionAppKeys[action] ?? [] {
                        if let val = appTable[key] {
                            actionRawTitles.append(val)
                            permLabels[action, default: []].insert(TextNormalizer.normalize(val))
                        }
                    }
                    for key in Keys.permissionSharedKeys[action] ?? [] {
                        if let val = sharedTable[key] {
                            actionRawTitles.append(val)
                            permLabels[action, default: []].insert(TextNormalizer.normalize(val))
                        }
                    }

                    if let axKey = Keys.shortcutAccessibilityKey[action], let fmt = sharedTable[axKey] {
                        if let template = FormatTemplate(raw: fmt) {
                            axTemplateSets[action, default: []].insert(template)
                            for rawTitle in actionRawTitles {
                                permLabels[action, default: []].insert(TextNormalizer.normalize(template.render(with: rawTitle)))
                            }
                        }
                    }

                    if let helpKey = Keys.shortcutHelpKey[action], let fmt = sharedTable[helpKey] {
                        if let template = FormatTemplate(raw: fmt) {
                            helpTemplateSets[action, default: []].insert(template)
                        }
                    }
                }
            }
        }

        // Remove any overlap where an excluded label collides with a stop label.
        stopSet.subtract(excludedStopSet)

        var axTemplates: [PermissionAction: [FormatTemplate]] = [:]
        var helpTemplates: [PermissionAction: [FormatTemplate]] = [:]
        for action in PermissionAction.allCases {
            axTemplates[action] = Array(axTemplateSets[action] ?? []).sorted { $0.raw < $1.raw }
            helpTemplates[action] = Array(helpTemplateSets[action] ?? []).sorted { $0.raw < $1.raw }
        }

        return LocalizationCatalog(
            bundlePath: bundleURL?.path,
            loadedLocales: loadedLocales,
            stopLabels: stopSet,
            excludedStopLabels: excludedStopSet,
            permissionLabels: permLabels,
            permissionAccessibilityTemplates: axTemplates,
            permissionHelpTemplates: helpTemplates,
            sidebarNeedsAttentionLabels: sidebarNeedsAttentionSet,
            sidebarInProgressLabels: sidebarInProgressSet,
            sidebarUnreadLabels: sidebarUnreadSet,
            sidebarFailedLabels: sidebarFailedSet
        )
    }

    /// Resolves which `.lproj` directories inside `bundle` should be read.
    static func resolveLprojDirectories(
        in bundle: Bundle,
        preferredLanguages: [String],
        loadAll: Bool
    ) -> [String] {
        let available = bundle.localizations.filter { $0 != "Base" }
        if loadAll {
            return available.sorted()
        }

        var resolved: [String] = []
        var seen = Set<String>()

        func append(_ loc: String) {
            if available.contains(loc), seen.insert(loc).inserted {
                resolved.append(loc)
            }
        }

        // Use Foundation's own localization matching algorithm for each preferred language.
        for lang in preferredLanguages {
            let matched = Bundle.preferredLocalizations(from: available, forPreferences: [lang])
            if let first = matched.first {
                append(first)
            }
            // Also check direct underscore/hyphen variants (e.g. zh-CN -> zh_CN).
            let underscored = lang.replacingOccurrences(of: "-", with: "_")
            if available.contains(underscored) {
                append(underscored)
            }
        }

        // Always include English as fallback.
        append("en")

        return resolved
    }

    /// Reads a `.strings` file (binary plist, XML plist, or OpenStep strings format) from a specific `.lproj`.
    static func loadStringsTable(bundle: Bundle, table: String, localization: String) -> [String: String] {
        guard let url = bundle.url(forResource: table, withExtension: "strings", subdirectory: nil, localization: localization),
              let data = try? Data(contentsOf: url)
        else {
            return [:]
        }

        if let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String] {
            return dict
        }
        return [:]
    }
}
