import Foundation
import KeyskiKit
import Testing

@Suite("Issue reports")
struct DiagnosticLogTests {
    @Test func recentEventsAreBoundedAndChronological() {
        var log = DiagnosticLog()
        for code in 1...55 {
            log.record(.saveFailed, code: code, at: Date(timeIntervalSince1970: Double(code)))
        }
        let lines = log.text.split(separator: "\n")
        #expect(lines.count == 50)
        #expect(lines.first == "1970-01-01T00:00:06Z  Local save failed (error 6)")
        #expect(lines.last == "1970-01-01T00:00:55Z  Local save failed (error 55)")
    }

    @Test func previewIsStableUntilRefreshed() {
        var log = DiagnosticLog()
        #expect(log.text == "No events recorded this session.")
        log.record(.tapStarted, at: Date(timeIntervalSince1970: 0))
        let snapshot = log
        log.record(.tapTimeout)
        #expect(snapshot.text == "1970-01-01T00:00:00Z  Event tap started")
        #expect(log.text.contains("timeout"))
    }

    @Test func descriptionAndOptionalDiagnostics() {
        let description = "  After waking up\n⌘ & ⌥ stopped working.  "
        let text = "After waking up\n⌘ & ⌥ stopped working."
        #expect(IssueReport.body(description: description, diagnostics: nil) == text)
        #expect(IssueReport.body(description: description, diagnostics: "events") == text + "\n\nevents")
        #expect(IssueReport.body(description: "", diagnostics: "events") == "events")
        #expect(IssueReport.body(description: " \n", diagnostics: nil).isEmpty)
    }
}
