import Foundation
import Testing
import KeyskiKit

@Suite("Text replacements")
struct TextReplacementTests {
    let date = TextReplacement(trigger: "date", kind: .date)

    @Test func exactMatchOnSpace() {
        let longer = TextReplacement(trigger: "dates", text: "📅")
        var matcher = TextMatcher([date, longer])
        let hits = "update Date date. dates date  ".compactMap { matcher.accept(String($0), at: 1) }
        #expect(hits == [longer, date])
    }

    @Test func interruptedWord() {
        var matcher = TextMatcher([date])
        for c in "da" { _ = matcher.accept(String(c), at: 1) }
        matcher.reset()
        for c in "te date" { #expect(matcher.accept(String(c), at: 2) == nil) }
        #expect(matcher.accept(" ", at: 10) == nil)
        for c in "date" { _ = matcher.accept(String(c), at: 11) }
        #expect(matcher.accept(" ", at: 12) == date)
    }

    @Test func invalidAndDisabled() {
        var disabled = date
        disabled.isEnabled = false
        #expect(!TextMatcher([disabled, .init(trigger: "a b", text: "x"), .init(trigger: "empty"),
                             .init(trigger: String(repeating: "a", count: 33), text: "x")]).active)
    }

    @Test func localCalendar() throws {
        let now = try Date("2027-01-01T01:05:00Z", strategy: .iso8601)
        let zone = try #require(TimeZone(secondsFromGMT: -5 * 3600))
        func value(_ kind: TextReplacement.Kind) -> String {
            TextReplacement(kind: kind).expanded(at: now, zone: zone)
        }
        #expect(value(.date) == "12/31/2026")
        #expect(value(.isoDate) == "2026-12-31")
        #expect(value(.dateTime) == "12/31/2026 20:05")
        #expect(value(.time) == "20:05")
        #expect(value(.tomorrow) == "01/01/2027")
        #expect(value(.yesterday) == "12/30/2026")
        #expect(date.expanded(at: now, zone: .gmt) == "01/01/2027")
    }

    @Test func literalRoundTrip() throws {
        let rule = TextReplacement(trigger: ";hi", text: "Hello, 世界! 👋")
        let saved = try JSONEncoder().encode(rule)
        let loaded = try JSONDecoder().decode(TextReplacement.self, from: saved)
        #expect(loaded == rule)
        #expect(loaded.expanded() == rule.text)
    }
}
