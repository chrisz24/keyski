import AppKit
import KeyskiKit
import SwiftUI
import UniformTypeIdentifiers

struct IssueReportView: View {
    let model: AppModel
    @State private var details = ""
    @State private var includeDiagnostics = true
    @State private var snapshot: String
    @State private var feedback = ""
    @StateObject private var mail = ReportMail()

    init(model: AppModel) {
        self.model = model
        _snapshot = State(initialValue: Self.diagnostics(model))
    }

    private var report: String {
        IssueReport.body(description: details, diagnostics: includeDiagnostics ? snapshot : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What do you need help with?").font(.headline)
            Text("Ask a question or describe the problem. Leave out sensitive details.")
                .foregroundStyle(.secondary)
            TextEditor(text: $details)
                .font(.body)
                .padding(6)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                .accessibilityLabel("Support request")
                .frame(minHeight: 90)

            HStack {
                Toggle("Include diagnostics", isOn: $includeDiagnostics)
                Spacer()
                if includeDiagnostics {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        snapshot = Self.diagnostics(model)
                    }
                    .controlSize(.small)
                }
            }
            if includeDiagnostics {
                ScrollView {
                    Text(verbatim: snapshot)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(minHeight: 142, idealHeight: 176, maxHeight: 220)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                Text("Diagnostics exclude keystrokes, shortcuts, text replacements and file paths.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            Text("Review the draft in your mail app before sending to \(IssueReport.recipient).")
                .foregroundStyle(.secondary).textSelection(.enabled)
            if let problem = mail.problem {
                Text(problem).foregroundStyle(.red)
            } else if !feedback.isEmpty {
                Text(feedback).foregroundStyle(.secondary)
            }
            HStack {
                Button("Copy Report") {
                    mail.problem = nil
                    NSPasteboard.general.clearContents()
                    feedback = NSPasteboard.general.setString(report, forType: .string)
                        ? "Copied to the clipboard." : "Couldn’t copy the report."
                }
                Button("Save…") { save() }
                Spacer()
                Button("Create Email Draft…", systemImage: "envelope") {
                    feedback = ""
                    mail.compose(report)
                }
                    .buttonStyle(.borderedProminent)
            }
            .disabled(report.isEmpty)
        }
        .padding(20)
        .frame(minWidth: 510, minHeight: 530)
        .onChange(of: report) {
            feedback = ""
            mail.problem = nil
        }
    }

    private func save() {
        mail.problem = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Keyski Report.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try report.write(to: url, atomically: true, encoding: .utf8)
            feedback = "Report saved."
        } catch {
            feedback = "Couldn’t save the report. Try a different folder."
        }
    }

    /// Freeze the preview until Refresh so the draft includes exactly what was reviewed.
    static func diagnostics(_ model: AppModel) -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "development"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        let sync = switch model.syncStatus {
        case .off: "off"
        case .synced: "synced"
        case .waiting: "waiting"
        case .problem: "error"
        }
        return """
        Keyski \(version) (build \(build))
        macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        Engine: \(model.engineRunning ? "running" : "stopped") · Paused: \(model.isPaused)
        Accessibility: \(model.accessibilityGranted) · Input Monitoring: \(model.inputMonitoringGranted)
        Secure Input: \(model.secureInputHolder != nil) · iCloud sync: \(sync)

        Recent events this session (UTC)
        \(Log.recent.text)
        """
    }
}

@MainActor
private final class ReportMail: NSObject, ObservableObject, NSSharingServiceDelegate {
    @Published var problem: String?
    private var service: NSSharingService?
    private let unavailable = "Couldn’t open a draft. Copy or save the report and email it manually."

    func compose(_ report: String) {
        problem = nil
        guard let mail = NSSharingService(named: .composeEmail), mail.canPerform(withItems: [report]) else {
            problem = unavailable
            return
        }
        service = mail
        mail.delegate = self
        mail.recipients = [IssueReport.recipient]
        mail.subject = "Keyski support request"
        mail.perform(withItems: [report])
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        if (error as NSError).code != NSUserCancelledError { problem = unavailable }
    }
}
