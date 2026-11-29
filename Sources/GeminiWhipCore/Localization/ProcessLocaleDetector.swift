import CoreFoundation
import Darwin
import Foundation

/// Detects the active language preferences of a running macOS application process.
public enum ProcessLocaleDetector {
    /// Resolves candidate BCP-47 language identifiers in priority order for a target process.
    public static func detectPreferredLanguages(
        pid: pid_t?,
        bundleID: String?,
        explicitLocales: [String] = []
    ) -> [String] {
        var result: [String] = []
        var seen = Set<String>()

        func append(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.lowercased() != "all" else { return }
            let normalized = normalizeLocaleTag(trimmed)
            if seen.insert(normalized.lowercased()).inserted {
                result.append(normalized)
            }
        }

        // 1. Explicit CLI overrides take highest priority.
        for locale in explicitLocales {
            append(locale)
        }

        // 2. Launch arguments (-AppleLanguages) and environment (LC_ALL / LANG) of the running process.
        if let pid, pid > 0 {
            let procLocales = extractProcessArgLocales(pid: pid)
            for locale in procLocales {
                append(locale)
            }
        }

        // 3. Per-app language preference configured in macOS System Settings -> Language & Region -> Apps.
        if let bundleID, !bundleID.isEmpty {
            if let value = CFPreferencesCopyAppValue("AppleLanguages" as CFString, bundleID as CFString) {
                if let languages = value as? [String] {
                    for language in languages {
                        append(language)
                    }
                } else if let single = value as? String {
                    append(single)
                }
            }
        }

        // 4. System-wide preferred languages.
        for language in Locale.preferredLanguages {
            append(language)
        }

        // 5. Always include English as development-language fallback because some app keys remain untranslated.
        append("en")

        return result
    }

    /// Normalizes locale strings such as "zh_CN.UTF-8" or "en-US" into clean tags.
    public static func normalizeLocaleTag(_ raw: String) -> String {
        var tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dotIdx = tag.firstIndex(of: ".") {
            tag = String(tag[..<dotIdx])
        }
        if let atIdx = tag.firstIndex(of: "@") {
            tag = String(tag[..<atIdx])
        }
        return tag
    }

    /// Parses `-AppleLanguages` CLI arguments and `LC_ALL`/`LANG` env vars from KERN_PROCARGS2.
    static func extractProcessArgLocales(pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: Int = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return []
        }

        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0 else {
            return []
        }

        return parseProcArgs2Buffer(Array(buffer.prefix(size)))
    }

    /// Pure parser for a KERN_PROCARGS2 byte buffer (exposed internally for unit testing).
    static func parseProcArgs2Buffer(_ bytes: [UInt8]) -> [String] {
        let intSize = MemoryLayout<Int32>.size
        guard bytes.count > intSize else { return [] }

        let argc: Int32 = bytes.withUnsafeBytes { raw in
            raw.load(as: Int32.self)
        }
        guard argc > 0 else { return [] }

        var cursor = intSize

        // Skip exec_path (NUL-terminated) and trailing NUL padding.
        while cursor < bytes.count && bytes[cursor] != 0 { cursor += 1 }
        while cursor < bytes.count && bytes[cursor] == 0 { cursor += 1 }

        // Read argv[0..<argc].
        var argv: [String] = []
        argv.reserveCapacity(Int(argc))
        for _ in 0..<argc {
            guard cursor < bytes.count else { break }
            let start = cursor
            while cursor < bytes.count && bytes[cursor] != 0 { cursor += 1 }
            if let str = String(bytes: bytes[start..<cursor], encoding: .utf8) {
                argv.append(str)
            }
            cursor += 1
        }

        // Read envp strings following argv.
        var envp: [String] = []
        while cursor < bytes.count {
            if bytes[cursor] == 0 {
                cursor += 1
                continue
            }
            let start = cursor
            while cursor < bytes.count && bytes[cursor] != 0 { cursor += 1 }
            if let str = String(bytes: bytes[start..<cursor], encoding: .utf8) {
                envp.append(str)
            }
            cursor += 1
        }

        var locales: [String] = []

        // Check `-AppleLanguages "(ja, en)"` or `-AppleLanguages ja`.
        var idx = 0
        while idx + 1 < argv.count {
            if argv[idx] == "-AppleLanguages" {
                let raw = argv[idx + 1]
                locales.append(contentsOf: parseAppleLanguagesValue(raw))
                idx += 2
            } else {
                idx += 1
            }
        }

        // Check LC_ALL and LANG in environment variables.
        for key in ["LC_ALL", "LANG"] {
            let prefix = "\(key)="
            if let entry = envp.first(where: { $0.hasPrefix(prefix) }) {
                let value = String(entry.dropFirst(prefix.count))
                let normalized = normalizeLocaleTag(value)
                if !normalized.isEmpty && normalized != "C" && normalized != "POSIX" {
                    locales.append(normalized)
                }
            }
        }

        return locales
    }

    static func parseAppleLanguagesValue(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: " ()\"'"))
        guard !trimmed.isEmpty else { return [] }
        return trimmed
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r\"'")) }
            .filter { !$0.isEmpty }
    }
}
