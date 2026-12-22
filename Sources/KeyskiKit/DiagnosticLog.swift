import Foundation

/// A bounded history for support. Only fixed event names and numeric error codes can enter it.
/// In particular, file errors can contain private paths in their localized descriptions.
public struct DiagnosticLog: Sendable {
    public enum Event: String, Sendable {
        case tapStarted = "Event tap started"
        case tapStopped = "Event tap stopped"
        case tapFailed = "Event tap could not start. Check Accessibility and Input Monitoring."
        case tapTimeout = "Event tap disabled by timeout. Requested restart."
        case tapDisabled = "Event tap disabled by user input. Requested restart."
        case paused = "Shortcuts paused"
        case resumed = "Shortcuts resumed"
        case saveFailed = "Local save failed"
        case loadFailed = "Local load failed"
        case cloudReadFailed = "iCloud read failed"
        case cloudWriteFailed = "iCloud write failed"
        case cloudBackupFailed = "Could not move the unreadable iCloud copy aside"
        case mergeBaseFailed = "Could not save the iCloud merge base"
    }

    private struct Entry: Sendable {
        let date: Date
        let event: Event
        let code: Int?
    }

    private var entries: [Entry] = []

    public init() {}

    public mutating func record(_ event: Event, code: Int? = nil, at date: Date = Date()) {
        if entries.count == 50 { entries.removeFirst() }
        entries.append(Entry(date: date, event: event, code: code))
    }

    public var text: String {
        guard !entries.isEmpty else { return "No events recorded this session." }
        return entries.map { entry in
            let suffix = entry.code.map { " (error \($0))" } ?? ""
            return "\(entry.date.ISO8601Format())  \(entry.event.rawValue)\(suffix)"
        }.joined(separator: "\n")
    }
}

public enum IssueReport {
    public static let recipient = "keyski@chrisziko.net"

    public static func body(description: String, diagnostics: String?) -> String {
        [description.trimmingCharacters(in: .whitespacesAndNewlines), diagnostics]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
