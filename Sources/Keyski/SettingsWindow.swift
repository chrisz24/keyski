import AppKit
import KeyskiKit
import SwiftUI

/// The sections of the Settings window, listed in its sidebar.
enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general, permissions, replacements, remoteDesktop, iCloud, file, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .permissions: "Permissions"
        case .replacements: "Text Replacements"
        case .remoteDesktop: "Remote Desktop"
        case .iCloud: "iCloud Sync"
        case .file: "Import / Export"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .permissions: "hand.raised"
        case .replacements: "text.cursor"
        case .remoteDesktop: "display"
        case .iCloud: "icloud"
        case .file: "arrow.up.arrow.down"
        case .about: "info.circle"
        }
    }

    /// Sidebar icon tint, the way System Settings colours its rows.
    var tint: Color {
        switch self {
        case .general: .gray
        case .permissions: .blue
        case .replacements: .indigo
        case .remoteDesktop: .teal
        case .iCloud: .cyan
        case .file: .orange
        case .about: .gray
        }
    }
}

/// Settings, laid out like System Settings: a sidebar of sections on the left, one pane on the right.
struct SettingsView: View {
    let model: AppModel
    @State private var section: SettingsSection
    @State private var openService: RemoteService?
    /// A Remote Desktop service to open straight away (used by `--capture`).
    private let initialService: RemoteService?

    init(model: AppModel, section: SettingsSection = .general, service: RemoteService? = nil) {
        self.model = model
        _section = State(initialValue: section)
        initialService = service
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { section }, set: { section = $0 ?? section })) {
                ForEach(SettingsSection.allCases) { item in
                    Label {
                        Text(item.title)
                    } icon: {
                        Image(systemName: item.symbol)
                            .foregroundStyle(.white)
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 20, height: 20)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(item.tint.gradient))
                    }
                    .tag(item)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 196, max: 240)
        } detail: {
            NavigationStack {
                pane
                    .navigationTitle(section.title)
                    .navigationDestination(item: $openService) { service in
                        RemoteServiceView(model: model, service: service)
                    }
                    .task {
                        // Pushed once the stack is on screen; setting it before then doesn't open the page.
                        guard section == .remoteDesktop, let initialService else { return }
                        try? await Task.sleep(for: .milliseconds(150))
                        openService = initialService
                    }
            }
            .id(section)  // Switching sections leaves any drill-down (Remote Desktop › Jump Desktop).
            .frame(minWidth: 440)
        }
        .frame(minWidth: 660, minHeight: 460)
    }

    @ViewBuilder private var pane: some View {
        switch section {
        case .general: GeneralPane(model: model)
        case .permissions: PermissionsPane(model: model)
        case .replacements: TextReplacementsPane(model: model)
        case .remoteDesktop: RemoteDesktopView(model: model)
        case .iCloud: ICloudPane(model: model) { section = .file }
        case .file: FilePane(model: model)
        case .about: AboutPane(reportIssue: model.openIssueReport)
        }
    }
}

private struct GeneralPane: View {
    let model: AppModel
    @State private var loginItem = false

    var body: some View {
        Form {
            Section {
                Toggle("Open Keyski at login", isOn: Binding(get: { loginItem }, set: { on in
                    model.launchAtLogin = on
                    loginItem = model.launchAtLogin
                }))
            } header: {
                Text("Startup")
            } footer: {
                Text(model.launchAtLoginNeedsApproval
                     ? "Allow Keyski in System Settings › General › Login Items."
                     : "Keyski starts quietly in the menu bar, so your shortcuts work from the moment you log in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !model.environment.isDemo { UpdateSettings() }
            if DebugLog.isEnabled {
                Section {
                    LabeledContent("Shortcut log") {
                        HStack {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([DebugLog.url]) }
                            Button("Delete", role: .destructive) { DebugLog.delete() }
                        }
                    }
                } header: {
                    Text("Troubleshooting")
                } footer: {
                    Text("The debug log is on. It keeps shortcuts Keyski acted on (never plain typing) for up to a week. Turn it off with: defaults delete com.zikopoulos.keyski debugLog")
                        .font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { loginItem = model.launchAtLogin }
    }
}

private struct PermissionsPane: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Accessibility") { status(model.accessibilityGranted) }
                LabeledContent("Input Monitoring") {
                    if model.inputMonitoringGranted {
                        status(true)
                    } else if model.tapFailed {
                        HStack {
                            status(false)
                            Button("Open…") { Permission.inputMonitoring.request(); Permission.inputMonitoring.openSettings() }
                        }
                    } else {
                        Text("Not needed").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Access")
            } footer: {
                Text("Accessibility lets Keyski see and change key presses and move windows. Input Monitoring is only needed if macOS refuses Keyski without it. Keyski makes no network connections and keeps nothing you type.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Privacy & Security") {
                    Button("Open…") { Permission.accessibility.openSettings() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func status(_ granted: Bool) -> some View {
        Label {
            Text(granted ? "Allowed" : "Not allowed")
        } icon: {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
        }
    }
}

private struct ICloudPane: View {
    let model: AppModel
    let openTransfer: () -> Void

    var body: some View {
        Form {
            Section {
                Toggle("Sync with iCloud", isOn: Binding(get: { model.syncEnabled }, set: { on in
                    if on { SyncActions.turnOn(model) } else { model.disableSync() }
                }))
                .disabled(!model.syncEnabled && model.sync.progress != nil)
                // Drawn off while sync is off (it can't apply then), with the reason as its caption.
                Toggle(isOn: Binding(get: { model.syncEnabled && model.syncSnapping }, set: { model.setSyncSnapping($0) })) {
                    Text("Include drag-to-snap settings")
                    if !model.syncEnabled {
                        Text("Available once sync is on.")
                    }
                }
                .disabled(!model.syncEnabled)
            } header: {
                Text("Sync")
            } footer: {
                Text(model.iCloudDriveAvailable
                     ? "Keeps your shortcuts the same on every Mac signed in to your iCloud account, through iCloud Drive › Keyski. Pausing and remote desktop settings stay separate on each Mac."
                     : "iCloud Drive is off on this Mac. Turn it on in System Settings › your name › iCloud.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.syncEnabled || model.sync.progress != nil {
                Section("Status") {
                    if let message = model.sync.progress {
                        SyncProgress(sync: model.sync, message: message)
                    } else {
                        LabeledContent("Status") { SyncStatusText(status: model.syncStatus) }
                    }
                    if model.syncEnabled {
                        HStack {
                            Button("Sync Now") { model.syncNow() }
                                .disabled(model.sync.progress != nil)
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.cloudURL]) }
                        }
                    }
                }
            }
            Section {
                LabeledContent("Transfer shortcuts manually") {
                    Button("Import / Export…", action: openTransfer)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct FilePane: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Save shortcuts to a JSON file") {
                    Button("Export…") { FileActions.exportRules(model) }
                }
                LabeledContent("Load shortcuts from a JSON file") {
                    Button("Import…") { FileActions.importRules(model) }
                }
            } header: {
                Text("Transfer shortcuts between Macs")
            } footer: {
                Text("Export on one Mac, then import the file on the other. Add keeps existing shortcuts and skips duplicates. Replace All also replaces drag-to-snap settings. Text replacements stay on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.url]) }
                } label: {
                    Text("Saved in")
                    Text(model.store.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(model.store.url.path)
                }
            } header: {
                Text("Location")
            } footer: {
                Text("A readable JSON file. If it ever can't be read, Keyski sets it aside instead of overwriting it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutPane: View {
    let reportIssue: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            Text("Keyski").font(.title2.weight(.semibold))
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–") "
                + "(\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"), "
                + "\(Bundle.main.object(forInfoDictionaryKey: "KeyskiCommit") as? String ?? "–"))")
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text("Remap keys and shortcuts, everywhere or per app, and move windows.")
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Request Support…", action: reportIssue)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
