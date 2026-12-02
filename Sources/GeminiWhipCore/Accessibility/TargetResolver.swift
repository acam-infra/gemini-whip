import AppKit
import ApplicationServices
import Foundation

/// A resolved target window and its owning process.
public struct TargetWindowMatch {
    public let app: NSRunningApplication
    public let primaryWindow: AXUIElement
    public let allWindows: [AXUIElement]
    public let windowTitle: String
    public let source: String
    public let isNativeBundle: Bool
}

/// Resolution result including diagnostic lines for debug/inspect modes.
public struct TargetResolution {
    public let match: TargetWindowMatch?
    public let hasRunningApp: Bool
    public let debugNotes: [String]
}


/// One concrete window discovered by `TargetResolver.resolveAll(config:)`.
public struct TargetWindowEntry {
    public let id: TaskTargetID
    public let app: NSRunningApplication
    public let window: AXUIElement
    public let windowTitle: String
    public let source: String
    public let isNativeBundle: Bool
}

/// Multi-window resolution result across all matching Gemini windows.
public struct MultiTargetResolution {
    public let windows: [TargetWindowEntry]
    public let primaryMatch: TargetWindowMatch?
    public let hasRunningApp: Bool
    public let debugNotes: [String]
}

/// Configuration for locating Gemini.app (or a browser PWA / custom target app).
public struct TargetConfig: Sendable {
    public var bundleID: String
    public var appName: String
    public var allowBrowserFallback: Bool
    public var windowID: UInt32?

    public init(
        bundleID: String = "com.google.GeminiMacOS",
        appName: String = "Gemini",
        allowBrowserFallback: Bool = true,
        windowID: UInt32? = nil
    ) {
        self.bundleID = bundleID
        self.appName = appName
        self.allowBrowserFallback = allowBrowserFallback
        self.windowID = windowID
    }
}

/// Resolves the active target application and its Accessibility windows.
public enum TargetResolver {
    private static let browserBundlePrefixes = [
        "com.google.Chrome",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "company.thebrowser.Browser",
        "com.apple.Safari",
        "org.chromium.Chromium",
    ]

    public static func resolve(config: TargetConfig) -> TargetResolution {
        var debugNotes: [String] = []
        let candidateApps = findMatchingApps(bundleID: config.bundleID, appName: config.appName)

        if let id = config.windowID {
            let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
            let pid = windows?.first { ($0[kCGWindowNumber as String] as? UInt32) == id }?[kCGWindowOwnerPID as String] as? pid_t
            let match = candidateApps.first { $0.processIdentifier == pid }.flatMap { app -> TargetWindowMatch? in
                let (windows, _) = AXHelpers.findWindows(for: app.processIdentifier)
                guard let window = windows.first(where: { AXHelpers.windowID(for: $0) == id }) else { return nil }
                return TargetWindowMatch(
                    app: app,
                    primaryWindow: window,
                    allWindows: [window],
                    windowTitle: AXHelpers.copyString(window, kAXTitleAttribute) ?? "",
                    source: "window-id",
                    isNativeBundle: true
                )
            }
            return TargetResolution(match: match, hasRunningApp: !candidateApps.isEmpty, debugNotes: [])
        }

        // 1. Direct match against native Gemini.app or named app processes.
        for app in candidateApps {
            let (wins, err) = AXHelpers.findWindows(for: app.processIdentifier)
            let bundle = app.bundleIdentifier ?? "nil"
            let urlName = app.bundleURL?.lastPathComponent ?? "nil"
            debugNotes.append(
                "pid=\(app.processIdentifier) name=\(app.localizedName ?? "nil") app=\(urlName) bundle=\(bundle) policy=\(app.activationPolicy.rawValue) hidden=\(app.isHidden) wins=\(wins.count) axErr=\(err.rawValue)"
            )
            if let first = wins.first {
                let title = AXHelpers.copyString(first, kAXTitleAttribute) ?? ""
                let source = (app.bundleIdentifier == config.bundleID) ? "bundle-id" : "app-name"
                return TargetResolution(
                    match: TargetWindowMatch(
                        app: app,
                        primaryWindow: first,
                        allWindows: wins,
                        windowTitle: title,
                        source: source,
                        isNativeBundle: true
                    ),
                    hasRunningApp: true,
                    debugNotes: debugNotes
                )
            }
        }

        let lowerName = config.appName.lowercased()

        // 2. Browser PWA / web tab fallback (Chrome, Edge, Brave, Arc, Safari, Chromium).
        if config.allowBrowserFallback && !lowerName.isEmpty {
            let browsers = NSWorkspace.shared.runningApplications.filter { app in
                guard let bid = app.bundleIdentifier else { return false }
                return browserBundlePrefixes.contains { bid.hasPrefix($0) } && app.activationPolicy == .regular
            }

            for browser in browsers {
                let (wins, _) = AXHelpers.findWindows(for: browser.processIdentifier)
                for win in wins {
                    let title = AXHelpers.copyString(win, kAXTitleAttribute) ?? ""
                    if title.lowercased().contains(lowerName) {
                        return TargetResolution(
                            match: TargetWindowMatch(
                                app: browser,
                                primaryWindow: win,
                                allWindows: [win],
                                windowTitle: title,
                                source: "browser(\(browser.localizedName ?? "unknown"))",
                                isNativeBundle: false
                            ),
                            hasRunningApp: true,
                            debugNotes: debugNotes
                        )
                    }
                }
            }
        }

        // 3. CGWindowList owner-name fallback for apps whose bundle/localized name differs.
        if !lowerName.isEmpty,
           let cgWindows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        {
            var checkedPids = Set(candidateApps.map(\.processIdentifier))
            for info in cgWindows {
                guard let ownerName = info[kCGWindowOwnerName as String] as? String,
                      let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                      !checkedPids.contains(pid)
                else {
                    continue
                }
                if ownerName.lowercased().contains(lowerName) {
                    checkedPids.insert(pid)
                    let (wins, _) = AXHelpers.findWindows(for: pid)
                    if let first = wins.first, let runningApp = NSRunningApplication(processIdentifier: pid) {
                        let title = AXHelpers.copyString(first, kAXTitleAttribute) ?? ""
                        return TargetResolution(
                            match: TargetWindowMatch(
                                app: runningApp,
                                primaryWindow: first,
                                allWindows: wins,
                                windowTitle: title,
                                source: "cgWindow",
                                isNativeBundle: true
                            ),
                            hasRunningApp: true,
                            debugNotes: debugNotes
                        )
                    }
                }
            }
        }

        return TargetResolution(
            match: nil,
            hasRunningApp: !candidateApps.isEmpty,
            debugNotes: debugNotes
        )
    }


    /// Resolves ALL visible target windows (native Gemini.app windows or matching browser windows)
    /// for concurrent multi-task monitoring.
    public static func resolveAll(config: TargetConfig) -> MultiTargetResolution {
        let primary = resolve(config: config)
        var entries: [TargetWindowEntry] = []
        var seenIDs = Set<TaskTargetID>()

        func appendWindows(
            _ wins: [AXUIElement],
            app: NSRunningApplication,
            source: String,
            isNativeBundle: Bool,
            titleFilter: String? = nil
        ) {
            for (idx, win) in wins.enumerated() {
                let title = AXHelpers.copyString(win, kAXTitleAttribute) ?? ""
                if let filter = titleFilter, !title.lowercased().contains(filter) {
                    continue
                }
                let id: TaskTargetID
                if let wid = AXHelpers.windowID(for: win) {
                    id = .window(pid: app.processIdentifier, windowID: wid)
                } else {
                    id = .fallback(pid: app.processIdentifier, index: idx)
                }
                guard seenIDs.insert(id).inserted else { continue }
                entries.append(TargetWindowEntry(
                    id: id,
                    app: app,
                    window: win,
                    windowTitle: title,
                    source: source,
                    isNativeBundle: isNativeBundle
                ))
            }
        }

        if let match = primary.match, match.isNativeBundle {
            appendWindows(
                match.allWindows,
                app: match.app,
                source: match.source,
                isNativeBundle: true
            )
        } else if config.windowID == nil && config.allowBrowserFallback && !config.appName.isEmpty {
            let lowerName = config.appName.lowercased()
            let browsers = NSWorkspace.shared.runningApplications.filter { app in
                guard let bid = app.bundleIdentifier else { return false }
                return browserBundlePrefixes.contains { bid.hasPrefix($0) } && app.activationPolicy == .regular
            }
            for browser in browsers {
                let (wins, _) = AXHelpers.findWindows(for: browser.processIdentifier)
                appendWindows(
                    wins,
                    app: browser,
                    source: "browser(\(browser.localizedName ?? "unknown"))",
                    isNativeBundle: false,
                    titleFilter: lowerName
                )
            }
        } else if let match = primary.match {
            appendWindows(
                match.allWindows,
                app: match.app,
                source: match.source,
                isNativeBundle: match.isNativeBundle
            )
        }

        return MultiTargetResolution(
            windows: entries,
            primaryMatch: primary.match,
            hasRunningApp: primary.hasRunningApp,
            debugNotes: primary.debugNotes
        )
    }

    private static func findMatchingApps(bundleID: String, appName: String) -> [NSRunningApplication] {
        var matched: [NSRunningApplication] = []
        var seenPids = Set<pid_t>()

        // Exact bundle ID matches come first.
        if !bundleID.isEmpty {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                if seenPids.insert(app.processIdentifier).inserted {
                    matched.append(app)
                }
            }
        }

        // Supplement with name / `.app` filename matches.
        let lower = appName.lowercased()
        if !lower.isEmpty {
            let lowerApp = lower.hasSuffix(".app") ? lower : "\(lower).app"
            for app in NSWorkspace.shared.runningApplications {
                guard !seenPids.contains(app.processIdentifier) else { continue }
                let bundleFile = app.bundleURL?.lastPathComponent.lowercased()
                let matchesBundleFile = bundleFile.map { $0 == lowerApp || $0.contains(lower) } ?? false
                let localized = app.localizedName?.lowercased()
                let matchesLocalized = localized.map { $0 == lower || $0.contains(lower) } ?? false
                if matchesBundleFile || matchesLocalized {
                    seenPids.insert(app.processIdentifier)
                    matched.append(app)
                }
            }
        }

        // Prefer exact bundleID and regular foreground GUI processes.
        return matched.sorted { lhs, rhs in
            let lBundleRank = (lhs.bundleIdentifier == bundleID) ? 0 : 1
            let rBundleRank = (rhs.bundleIdentifier == bundleID) ? 0 : 1
            if lBundleRank != rBundleRank { return lBundleRank < rBundleRank }

            let lPolicyRank = (lhs.activationPolicy == .regular) ? 0 : 1
            let rPolicyRank = (rhs.activationPolicy == .regular) ? 0 : 1
            return lPolicyRank < rPolicyRank
        }
    }
}

/// Caches `LocalizationCatalog` instances keyed by app bundle path and locale selection.
public final class LocalizationCatalogCache {
    private struct CacheKey: Hashable {
        let bundlePath: String
        let pid: pid_t
        let explicitLocales: [String]
        let loadAll: Bool
    }

    private var cachedKey: CacheKey?
    private var cachedCatalog: LocalizationCatalog?

    public init() {}

    public func catalog(
        for match: TargetWindowMatch?,
        explicitLocales: [String],
        loadAllLocales: Bool
    ) -> LocalizationCatalog {
        let bundleURL: URL?
        let pid: pid_t
        let bundleID: String?

        if let match {
            bundleURL = match.isNativeBundle ? match.app.bundleURL : nil
            pid = match.app.processIdentifier
            bundleID = match.app.bundleIdentifier
        } else {
            // Even before Gemini.app is matched, check the default install location for inspect/dry-run.
            let defaultURL = URL(fileURLWithPath: "/Applications/Gemini.app")
            bundleURL = FileManager.default.fileExists(atPath: defaultURL.path) ? defaultURL : nil
            pid = 0
            bundleID = "com.google.GeminiMacOS"
        }

        let key = CacheKey(
            bundlePath: bundleURL?.path ?? "",
            pid: pid,
            explicitLocales: explicitLocales,
            loadAll: loadAllLocales
        )

        if key == cachedKey, let existing = cachedCatalog {
            return existing
        }

        let preferred = ProcessLocaleDetector.detectPreferredLanguages(
            pid: pid > 0 ? pid : nil,
            bundleID: bundleID,
            explicitLocales: explicitLocales
        )
        let catalog = LocalizationCatalog.load(
            bundleURL: bundleURL,
            preferredLanguages: preferred,
            loadAllLocales: loadAllLocales
        )
        cachedKey = key
        cachedCatalog = catalog
        return catalog
    }
}
