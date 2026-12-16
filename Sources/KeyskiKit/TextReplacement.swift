import Foundation

public struct TextReplacement: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case text, date, isoDate, time, dateTime, tomorrow, yesterday

        public var title: String {
            switch self {
            case .text: "Custom text"
            case .date: "Today (MM/DD/YYYY)"
            case .isoDate: "Today (YYYY-MM-DD)"
            case .time: "Current time"
            case .dateTime: "Date and time"
            case .tomorrow: "Tomorrow"
            case .yesterday: "Yesterday"
            }
        }
    }

    public var id = UUID()
    public var trigger: String
    public var kind: Kind
    public var text: String
    public var isEnabled: Bool

    public init(trigger: String = "", kind: Kind = .text, text: String = "", isEnabled: Bool = true) {
        self.trigger = trigger
        self.kind = kind
        self.text = text
        self.isEnabled = isEnabled
    }

    public var validTrigger: Bool {
        (1...32).contains(trigger.utf8.count) && trigger.utf8.allSatisfy { (33...126).contains($0) }
    }

    public var validOutput: Bool {
        kind != .text || (!text.isEmpty && text.utf16.count <= 1024)
    }

    public func expanded(at now: Date = Date(), zone: TimeZone = .current) -> String {
        if kind == .text { return text }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let offset = kind == .tomorrow ? 1 : kind == .yesterday ? -1 : 0
        let instant = calendar.date(byAdding: .day, value: offset, to: now) ?? now
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: instant)
        let year = parts.year!, month = parts.month!, day = parts.day!
        let date = String(format: "%02d/%02d/%04d", month, day, year)
        let time = String(format: "%02d:%02d", parts.hour!, parts.minute!)
        switch kind {
        case .isoDate: return String(format: "%04d-%02d-%02d", year, month, day)
        case .time: return time
        case .dateTime: return date + " " + time
        default: return date
        }
    }
}

/// Keep only a position in the configured triggers. A mismatch stays unmatched
/// until a boundary, so "update" can't fire "date".
public struct TextMatcher: Sendable {
    private struct Node: Sendable {
        var next: [UInt8: Int] = [:]
        var rule: TextReplacement?
    }
    private var nodes = [Node()]
    private var position: Int? = 0
    private var lastInput: TimeInterval = 0
    public var active: Bool { nodes.count > 1 }

    public init(_ rules: [TextReplacement] = []) {
        for rule in rules where rule.isEnabled && rule.validTrigger && rule.validOutput {
            var index = 0
            for byte in rule.trigger.utf8 {
                if let next = nodes[index].next[byte] {
                    index = next
                } else {
                    let next = nodes.count
                    nodes[index].next[byte] = next
                    nodes.append(Node())
                    index = next
                }
            }
            nodes[index].rule = rule
        }
    }

    public mutating func reset() { position = 0 }

    public mutating func accept(_ input: String, at time: TimeInterval) -> TextReplacement? {
        if time - lastInput > 5 && position != 0 { position = nil }
        lastInput = time
        if input == " " {
            defer { reset() }
            return position.flatMap { nodes[$0].rule }
        }
        guard let index = position, input.utf8.count == 1, let byte = input.utf8.first else {
            position = nil
            return nil
        }
        position = nodes[index].next[byte]
        return nil
    }
}
