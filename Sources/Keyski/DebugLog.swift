import Foundation
import KeyskiKit
import Synchronization

/// The opt-in shortcut log, for working out why a shortcut didn't fire: `defaults write com.zikopoulos.keyski
/// debugLog -bool YES`, then relaunch. Development builds only (not in `make release`).
///
/// What it keeps, in ~/Library/Logs/Keyski/engine.log (readable only by you): one line per key-down that
/// Keyski acted on, or that was held with ⌘ or ⌃. Never plain typing, and never ⌥/⇧⌥ presses that went
/// through untouched (those type characters such as @, € or é). The file is started afresh once it's a week
/// old or over 1 MB, and writing happens off the event-tap thread.
final class DebugLog: Sendable {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Keyski/engine.log")
    private static let maxSize = 1_000_000
    private static let maxAge: TimeInterval = 7 * 24 * 3600

    private struct File: @unchecked Sendable {  // Touched only on `queue`.
        var handle: FileHandle
        var bytes: Int
        var opened: Date
    }
    private let file: Mutex<File>
    private let queue = DispatchQueue(label: "Keyski debug log", qos: .utility)

    private init(handle: FileHandle, bytes: Int, opened: Date) {
        file = Mutex(File(handle: handle, bytes: bytes, opened: opened))
    }

    static var isEnabled: Bool {
        #if KEYSKI_DEV
        UserDefaults.standard.bool(forKey: DefaultsKey.debugLog)
        #else
        false
        #endif
    }

    static func openIfEnabled() -> DebugLog? {
        guard isEnabled else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let info = try? fm.attributesOfItem(atPath: url.path) {
            let size = (info[.size] as? Int) ?? 0
            let age = Date().timeIntervalSince((info[.creationDate] as? Date) ?? Date())
            if size > maxSize || age > maxAge { try? fm.removeItem(at: url) }
        }
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        let bytes = Int((try? handle.seekToEnd()) ?? 0)
        let opened = ((try? fm.attributesOfItem(atPath: url.path))?[.creationDate] as? Date) ?? Date()
        return DebugLog(handle: handle, bytes: bytes, opened: opened)
    }

    /// Whether a key-down belongs in the log (see the type's comment).
    static func shouldLog(_ event: KeyEvent, decision: RemapDecision) -> Bool {
        guard event.phase == .down else { return false }
        return decision != .passThrough || !event.modifiers.isDisjoint(with: [.command, .control])
    }

    func write(combo: KeyCombo, keyEvent: KeyEvent, app: String?, service: RemoteService?, decision: RemapDecision) {
        guard Self.shouldLog(keyEvent, decision: decision) else { return }
        let line = "\(Date()) \(combo) repeat=\(keyEvent.isRepeat) app=\(app ?? "nil") source=\(service?.name ?? "this Mac") decision=\(decision)\n"
        queue.async { [self] in
            file.withLock { f in
                // The same limits as at launch, kept while running: start afresh past 1 MB or a week, or if
                // the file was deleted (Settings › Delete) so nothing keeps growing out of sight.
                let deleted = !FileManager.default.fileExists(atPath: Self.url.path)
                if deleted || f.bytes > Self.maxSize || Date().timeIntervalSince(f.opened) > Self.maxAge {
                    try? f.handle.close()
                    try? FileManager.default.removeItem(at: Self.url)
                    FileManager.default.createFile(atPath: Self.url.path, contents: nil, attributes: [.posixPermissions: 0o600])
                    guard let fresh = try? FileHandle(forWritingTo: Self.url) else { return }
                    f = File(handle: fresh, bytes: 0, opened: Date())
                }
                let data = Data(line.utf8)
                f.handle.write(data)
                f.bytes += data.count
            }
        }
    }

    static func delete() { try? FileManager.default.removeItem(at: url) }
}
