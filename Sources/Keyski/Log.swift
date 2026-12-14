import os

/// Keyski's log in the unified system log. It never contains keystrokes: only engine health (tap started,
/// stopped, timed out), permission changes and file problems. Read it with
/// `log show --last 1h --predicate 'subsystem == "com.zikopoulos.keyski"'`.
enum Log {
    static let engine = Logger(subsystem: "com.zikopoulos.keyski", category: "engine")
    static let sync = Logger(subsystem: "com.zikopoulos.keyski", category: "sync")
    static let store = Logger(subsystem: "com.zikopoulos.keyski", category: "store")
}

/// Every UserDefaults key Keyski uses (per-Mac settings that don't go in the shortcuts file).
enum DefaultsKey {
    static let syncEnabled = "syncEnabled"
    static let syncSnapping = "syncSnapping"
    static let remoteSettings = "remoteSettings"
    /// The earlier single switch for the Jump Desktop fix; read once to migrate.
    static let fixRemoteKeys = "fixRemoteKeys"
    static let debugLog = "debugLog"
    static let demoLaunchAtLogin = "demoLaunchAtLogin"
}
