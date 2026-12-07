import Foundation
import OSLog

enum AppLog {
    nonisolated private static let osLogger = os.Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.whang1234.AutoTranslator",
        category: "AutoTranslator"
    )

    nonisolated static let isDebugEnabled: Bool = {
#if DEBUG_LOG
        return true
#else
        let environment = ProcessInfo.processInfo.environment
        return isEnabled(environment["DEBUG_LOG"])
#endif
    }()

    nonisolated static func debug(_ message: @autoclosure () -> String) {
        guard isDebugEnabled else { return }
        let text = message()
        osLogger.debug("\(text, privacy: .public)")
        writeToStderr(text)
    }

    nonisolated static func error(_ message: @autoclosure () -> String) {
        let text = message()
        osLogger.error("\(text, privacy: .public)")
        writeToStderr(text)
    }

    nonisolated private static func writeToStderr(_ message: String) {
        fputs("[AutoTranslator] \(message)\n", stderr)
    }

    nonisolated private static func isEnabled(_ value: String?) -> Bool {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return value == "1" || value == "true" || value == "yes" || value == "on"
    }
}
