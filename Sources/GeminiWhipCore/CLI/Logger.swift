import Darwin
import Foundation

/// Lightweight, TTY-aware structured console logger.
public struct Logger: Sendable {
    public let quiet: Bool
    public let debugEnabled: Bool
    public let useColor: Bool

    public init(quiet: Bool, debugEnabled: Bool, noColor: Bool) {
        self.quiet = quiet
        self.debugEnabled = debugEnabled
        let envNoColor = ProcessInfo.processInfo.environment["NO_COLOR"] != nil
        let isTTY = isatty(STDOUT_FILENO) != 0
        self.useColor = !noColor && !envNoColor && isTTY
    }

    public func info(_ message: String) {
        guard !quiet else { return }
        writeStdout("\(dimTimestamp()) \(message)")
    }

    public func success(_ message: String) {
        guard !quiet else { return }
        writeStdout("\(dimTimestamp()) \(colorize("32", message))")
    }

    public func warn(_ message: String) {
        guard !quiet else { return }
        writeStdout("\(dimTimestamp()) \(colorize("33", message))")
    }

    public func debug(_ message: String) {
        guard debugEnabled, !quiet else { return }
        writeStdout("\(dimTimestamp()) \(colorize("36", "[debug] \(message)"))")
    }

    public func error(_ message: String) {
        let prefix = useColor ? "\u{001B}[31merror:\u{001B}[0m " : "error: "
        fputs("\(prefix)\(message)\n", stderr)
        fflush(stderr)
    }

    public func plain(_ message: String) {
        print(message)
        fflush(stdout)
    }

    private func dimTimestamp() -> String {
        let ts = "[\(Self.formatNow())]"
        return colorize("90", ts)
    }

    private func colorize(_ code: String, _ text: String) -> String {
        guard useColor else { return text }
        return "\u{001B}[\(code)m\(text)\u{001B}[0m"
    }

    private func writeStdout(_ line: String) {
        print(line)
        fflush(stdout)
    }

    private static func formatNow() -> String {
        let now = Date()
        var timeValue = time_t(now.timeIntervalSince1970)
        var tmValue = tm()
        localtime_r(&timeValue, &tmValue)
        return String(format: "%02d:%02d:%02d", tmValue.tm_hour, tmValue.tm_min, tmValue.tm_sec)
    }
}
