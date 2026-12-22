import Foundation
import KeyskiKit
import os
import Synchronization

/// Keyski's log in the unified system log. It never contains keystrokes: only engine health (tap started,
/// stopped, timed out), permission changes and file problems. Read it with
/// `log show --last 1h --predicate 'subsystem == "com.zikopoulos.keyski"'`.
enum Log {
    private static let events = Mutex(DiagnosticLog())

    static var recent: DiagnosticLog { events.withLock { $0 } }

    static func record(_ event: DiagnosticLog.Event, error: Error? = nil) {
        let code = error.map { ($0 as NSError).code }
        events.withLock { $0.record(event, code: code) }
    }

    static func failure(_ event: DiagnosticLog.Event, error: Error, logger: Logger) {
        record(event, error: error)
        logger.error("\(event.rawValue, privacy: .public) (error \((error as NSError).code))")
    }

    static let engine = Logger(subsystem: "com.zikopoulos.keyski", category: "engine")
    static let sync = Logger(subsystem: "com.zikopoulos.keyski", category: "sync")
    static let store = Logger(subsystem: "com.zikopoulos.keyski", category: "store")
}

/// Every UserDefaults key Keyski uses (per-Mac settings that don't go in the shortcuts file).
enum DefaultsKey {
    static let resizeWindowsOnMove = "resizeWindowsOnMove"
    static let scaleBetweenDisplays = "scaleBetweenDisplays"
    static let restoreSizeOnDrag = "restoreSizeOnDrag"
    static let syncEnabled = "syncEnabled"
    static let syncSnapping = "syncSnapping"
    static let remoteSettings = "remoteSettings"
    /// The earlier single switch for the Jump Desktop fix; read once to migrate.
    static let fixRemoteKeys = "fixRemoteKeys"
    static let debugLog = "debugLog"
    static let demoLaunchAtLogin = "demoLaunchAtLogin"
}
