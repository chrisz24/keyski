import KeyskiKit
import SwiftUI

/// First-run permission setup. Status updates live (the model polls every second).
struct OnboardingView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var loginItem = false
    /// When "Open System Settings" was last clicked: if access still isn't granted a while later, the entry in
    /// System Settings is probably stale (left from an earlier build with another signature).
    @State private var openedSettingsAt: Date?
    @State private var staleHint = false

    private var done: Bool { model.engineRunning }

    private var looksStale: Bool { staleHint && !model.accessibilityGranted }

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(done ? "Keyski is ready" : "Let Keyski change your shortcuts")
                    .font(.title2.weight(.semibold))
                Text(done
                     ? "Your shortcuts now work. You can close this window; Keyski keeps running in the menu bar."
                     : "macOS asks you to allow apps that change key presses. Keyski only looks at keys to match your shortcuts. Nothing is recorded or sent anywhere.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                PermissionRow(permission: .accessibility, granted: model.accessibilityGranted, required: true) {
                    openedSettingsAt = Date()
                }
                if model.tapFailed || model.accessibilityGranted && !model.inputMonitoringGranted && !model.engineRunning {
                    Divider()
                    PermissionRow(permission: .inputMonitoring, granted: model.inputMonitoringGranted, required: true) {
                        openedSettingsAt = Date()
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))

            if done {
                VStack(spacing: 4) {
                    Toggle("Open Keyski at login", isOn: Binding(get: { loginItem }, set: { on in
                        model.launchAtLogin = on
                        loginItem = model.launchAtLogin
                    }))
                    if model.launchAtLoginNeedsApproval {
                        Text("Allow Keyski in System Settings › General › Login Items.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if model.snapping.isEnabled && model.systemTilingOn {
                        VStack(spacing: 6) {
                            Label("macOS also tiles windows dragged to the screen's edges, so both would act at once.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Button("Turn Off macOS Tiling") { model.turnOffSystemTiling() }
                                Button("Use macOS Tiling Instead") { model.setSnappingEnabled(false) }
                                    .help("Turns off Keyski's drag-to-snap; window shortcuts keep working.")
                            }
                            .controlSize(.small)
                        }
                        .padding(.top, 8)
                    }
                }
            } else if looksStale {
                // Set by the task below, 10 s after "Open System Settings" if access is still off.
                Label {
                    Text("Keyski already switched on, but nothing changes? macOS is remembering an older copy. In System Settings, select Keyski, remove it with −, then click + and add it again.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.callout)
            } else {
                Text("After you switch Keyski on in System Settings, this window updates by itself. If Keyski isn't in the list, click + and choose it from your Applications folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(done ? "Done" : "Later") { dismiss() }
                    .keyboardShortcut(done ? .defaultAction : .cancelAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear { loginItem = model.launchAtLogin; model.refreshSystemTiling() }
        .task(id: openedSettingsAt) {
            guard openedSettingsAt != nil else { return }
            staleHint = false
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            staleHint = !model.accessibilityGranted
        }
    }
}

private struct PermissionRow: View {
    let permission: Permission
    let granted: Bool
    let required: Bool
    var onOpen: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.title2)
                .foregroundStyle(granted ? .green : .secondary)
                .accessibilityLabel(granted ? "Allowed" : "Not allowed yet")
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title).font(.headline)
                Text(permission.explanation).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Open System Settings") {
                    permission.request()
                    permission.openSettings()
                    onOpen()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
    }
}


/// Settings › Remote Desktop Support: one row per service, each with an on/off switch.
struct RemoteDesktopView: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                ForEach(RemoteService.allCases) { service in
                    NavigationLink {
                        RemoteServiceView(model: model, service: service)
                    } label: {
                        HStack(spacing: 10) {
                            RemoteServiceIcon(service: service)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(service.name)
                                Text(status(service)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle(service.name, isOn: Binding(get: { model.remoteSettings.isOn(service) },
                                                               set: { on in model.updateRemoteSettings { $0.set(service, on: on) } }))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                    }
                }
            } header: {
                Text("Remote Desktop Support")
            } footer: {
                Text("Keyski recognizes which service typed a key. Turning a service off makes Keyski treat its keys like this Mac's own keyboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func status(_ service: RemoteService) -> String {
        let settings = model.remoteSettings
        let active = service.changes.filter { settings.isActive($0, for: service) }
        let changes = !settings.isOn(service) ? "Off"
            : active.isEmpty ? "On · keys arrive as typed"
            : "On · " + active.map(\.shortTitle).joined(separator: ", ")
        return model.isInstalled(service) ? changes : "\(changes) · not installed"
    }
}

/// One service: its switch, then each change it can make with what it does.
struct RemoteServiceView: View {
    let model: AppModel
    let service: RemoteService
    @Environment(\.dismiss) private var dismiss

    private func changeAvailable(_ change: RemoteChange) -> Bool {
        model.remoteSettings.isOn(service) && !model.remoteSettings.isOverridden(change, for: service)
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    RemoteServiceIcon(service: service, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(service.name).font(.headline)
                        Text(service.summary).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle("Support \(service.name)", isOn: Binding(get: { model.remoteSettings.isOn(service) },
                                                                set: { on in model.updateRemoteSettings { $0.set(service, on: on) } }))
            } footer: {
                if !model.isInstalled(service) {
                    Text("\(service.name) isn't set up on this Mac. These settings apply once it is.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Changes") {
                ForEach(service.changes) { change in
                    let overridden = model.remoteSettings.isOverridden(change, for: service)
                    VStack(alignment: .leading, spacing: 4) {
                        // An overridden change draws as off: that's what it is while "Don't remap keys" is on.
                        Toggle(change.title, isOn: Binding(get: { !overridden && model.remoteSettings.isOn(change, for: service) },
                                                           set: { on in model.updateRemoteSettings { $0.set(change, for: service, on: on) } }))
                        Text(change.details)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if overridden {
                            Label("Off while \u{201C}\(RemoteChange.leaveKeysAlone.title)\u{201D} is on.", systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    // Faded while the service is off, or while "Don't remap keys" overrides this change.
                    .disabled(!changeAvailable(change))
                    .opacity(changeAvailable(change) ? 1 : 0.6)
                    .animation(.easeInOut(duration: 0.15), value: changeAvailable(change))
                    .accessibilityHint(overridden ? "Off while \(RemoteChange.leaveKeysAlone.title) is on" : "")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(service.name)
        // The window's toolbar doesn't get a back button on its own in a split view's detail.
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { dismiss() } label: { Label("Remote Desktop", systemImage: "chevron.left") }
                    .help("Back to Remote Desktop")
            }
        }
    }
}

private struct RemoteServiceIcon: View {
    let service: RemoteService
    var size: CGFloat = 22

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: service.helperBundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "display")
                .font(.system(size: size * 0.7))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

struct SyncProgress: View {
    let sync: CloudSyncController
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(message).font(.callout)
                ProgressView()
                    .progressViewStyle(.linear)
                    .accessibilityLabel(message)
            }
            if !sync.isEnabled {
                Button("Cancel") { sync.cancelSetup() }
                    .controlSize(.small)
            }
        }
    }
}

struct SyncStatusText: View {
    let status: CloudSyncController.Status

    var body: some View {
        switch status {
        case .off:
            Text("Off").foregroundStyle(.secondary)
        case .synced(let date, let note):
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                VStack(alignment: .trailing, spacing: 2) {
                    Label("Up to date, \(date.formatted(.relative(presentation: .named)))", systemImage: "checkmark.icloud")
                    if let note { Text(note).font(.caption) }
                }
                .foregroundStyle(.secondary)
            }
        case .waiting(let text):
            Label(text, systemImage: "icloud.and.arrow.down").foregroundStyle(.secondary)
        case .problem(let text):
            Label(text, systemImage: "exclamationmark.icloud")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

@MainActor
enum SyncActions {
    /// Turns sync on. Asks which shortcuts to keep when this Mac and iCloud have different ones, and asks
    /// before setting aside an iCloud copy Keyski can't read; never writes over one silently.
    static func turnOn(_ model: AppModel) {
        model.sync.prepareToEnable { decision, copy in
            confirm(model, decision: decision, copy: copy)
        } failed: { model.errorMessage = $0 }
    }

    private static func confirm(_ model: AppModel, decision: CloudSyncController.TurnOn, copy: CloudRead) {
        switch decision {
        case .ready:
            model.enableSync(.useCloud, cloud: copy)
        case .unreadable(let why):
            let alert = NSAlert()
            alert.messageText = "Keyski can't read the shortcuts in iCloud"
            alert.informativeText = "\(why) Replacing them with this Mac's shortcuts keeps the old file in iCloud Drive › Keyski "
                + "as rules.json.unreadable-<date>."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Replace with This Mac's")
            if alert.runModal() == .alertSecondButtonReturn { model.enableSync(.useThisMac, cloud: copy, replaceUnreadable: true) }
        case .choose(let cloud):
            let alert = NSAlert()
            alert.messageText = "iCloud already has Keyski shortcuts"
            alert.informativeText = "iCloud has \(count(cloud)) from another Mac. This Mac has \(count(model.document)). "
                + "Which should every Mac use? This Mac's current shortcuts are backed up first."
            alert.addButton(withTitle: "Combine Both")
            alert.addButton(withTitle: "Use iCloud's Shortcuts")
            alert.addButton(withTitle: "Keep This Mac's Shortcuts")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: model.enableSync(.combine, cloud: copy)
            case .alertSecondButtonReturn: model.enableSync(.useCloud, cloud: copy)
            case .alertThirdButtonReturn: model.enableSync(.useThisMac, cloud: copy)
            default: break
            }
        }
    }

    /// "9 shortcuts and 19 window shortcuts", split the way the sidebar counts them.
    private static func count(_ doc: KeyskiDocument) -> String {
        let windows = doc.windowRules.count
        let keys = doc.rules.count - windows
        let keyText = "\(keys) shortcut\(keys == 1 ? "" : "s")"
        return windows == 0 ? keyText : "\(keyText) and \(windows) window shortcut\(windows == 1 ? "" : "s")"
    }
}

@MainActor
enum FileActions {
    static func exportRules(_ model: AppModel) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Keyski Shortcuts.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportRules(to: url)
    }

    static func importRules(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url, let imported = model.readImport(from: url) else { return }
        guard !model.document.rules.isEmpty else { model.applyImport(imported, replace: true); return }
        let alert = NSAlert()
        alert.messageText = "Import \(imported.rules.count) shortcut\(imported.rules.count == 1 ? "" : "s")?"
        alert.informativeText = "Add them to your current shortcuts, or replace everything you have now."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Replace All")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: model.applyImport(imported, replace: false)
        case .alertSecondButtonReturn: model.applyImport(imported, replace: true)
        default: break
        }
    }
}
