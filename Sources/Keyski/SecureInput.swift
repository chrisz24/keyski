import AppKit
import Carbon.HIToolbox

/// Secure Input: while an app has it on (a password field, Terminal's Secure Keyboard Entry, some password
/// managers), macOS hands keys to no event tap, so every Keyski shortcut stops working until it's off.
enum SecureInput {
    struct Holder: Equatable {
        var pid: pid_t?
        var name: String
    }

    /// Who holds Secure Input now, or nil when it's off.
    static func current() -> Holder? {
        guard IsSecureEventInputEnabled() else { return nil }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let pid = (session?["kCGSSessionSecureInputPID"] as? NSNumber).map { pid_t($0.int32Value) }
        if let pid, pid > 0, let app = NSRunningApplication(processIdentifier: pid) {
            return Holder(pid: pid, name: app.localizedName ?? app.bundleIdentifier ?? "Another app")
        }
        return Holder(pid: pid, name: "Another app")
    }
}
