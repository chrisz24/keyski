import AppKit
import ApplicationServices
import CoreGraphics

/// The two privacy permissions an event tap can need, checked live.
///
/// - Accessibility: required. It lets Keyski change and post key events.
/// - Input Monitoring: lets Keyski see key events. macOS usually covers this with Accessibility; it's only
///   requested when the tap still can't be created after Accessibility is on.
enum Permission: String, CaseIterable, Identifiable {
    case accessibility, inputMonitoring

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        }
    }

    var explanation: String {
        switch self {
        case .accessibility: "Lets Keyski swap a shortcut for another one as you type."
        case .inputMonitoring: "Lets Keyski see which keys you press. Only needed if macOS asks for it."
        }
    }

    var isGranted: Bool {
        switch self {
        case .accessibility: AXIsProcessTrusted()
        case .inputMonitoring: CGPreflightListenEventAccess()
        }
    }

    /// Asks macOS to add Keyski to the list (and show its prompt the first time).
    func request() {
        switch self {
        case .accessibility:
            let key = "AXTrustedCheckOptionPrompt" // kAXTrustedCheckOptionPrompt, as a literal: the global isn't concurrency-safe
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
        }
    }

    func openSettings() {
        let pane = switch self {
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
