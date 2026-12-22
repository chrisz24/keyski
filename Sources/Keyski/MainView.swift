import KeyskiKit
import SwiftUI

struct MainView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } detail: {
            VStack(spacing: 0) {
                if model.status == .needsPermission {
                    PermissionBanner(model: model)
                } else if let holder = model.secureInputHolder, model.status == .running {
                    SecureInputBanner(holder: holder)
                }
                if let message = model.sync.progress {
                    SyncProgress(sync: model.sync, message: message)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                    Divider()
                }
                if model.selection == .windows {
                    WindowsView(model: model)
                } else if let item = model.selection {
                    ScopeView(model: model, item: item)
                } else {
                    ContentUnavailableView("Select a list", systemImage: "keyboard")
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    model.openSettings()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings, import and export")
            }
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 8) {
                    Text(model.status == .needsPermission ? "Not running" : model.isPaused ? "Paused" : "Active")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Toggle("Active", isOn: Binding(get: { !model.isPaused }, set: { model.isPaused = !$0 }))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                }
                .padding(.horizontal, 6)
                .help(model.isPaused ? "Keyski is paused. Turn on to use your shortcuts." : "Keyski is active. Turn off to pause every shortcut.")
                .accessibilityLabel("Keyski active")
            }
        }
        .sheet(isPresented: $model.showOnboarding) {
            OnboardingView(model: model)
        }
        .sheet(item: Binding(get: { model.editingRuleID.flatMap(model.rule) }, set: { model.editingRuleID = $0?.id })) { rule in
            RuleEditor(model: model, original: rule)
        }
        .alert("Keyski", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Bindable var model: AppModel

    var body: some View {
        List(selection: $model.selection) {
            Section {
                Label {
                    Text("All Apps")
                } icon: {
                    Image(systemName: "globe").foregroundStyle(Color.accentColor)
                }
                .badge(model.rules(for: .allApps).count)
                .tag(SidebarItem.allApps)
                Label {
                    Text("Windows")
                } icon: {
                    Image(systemName: "macwindow").foregroundStyle(Color.accentColor)
                }
                .badge(model.document.windowRules.count)
                .tag(SidebarItem.windows)
            }
            Section("Apps") {
                ForEach(model.sidebarApps, id: \.self) { id in
                    Label {
                        Text(AppCatalog.name(for: id, in: model.document))
                    } icon: {
                        AppIcon(bundleID: id)
                    }
                    .badge(model.document.rules(forApp: id).count)
                    .tag(SidebarItem.app(id))
                    .contextMenu {
                        Button("Remove from Keyski…", role: .destructive) { AppRemoval.confirm(id, model: model) }
                    }
                    .accessibilityAction(named: "Remove from Keyski") { AppRemoval.confirm(id, model: model) }
                }
                if model.sidebarApps.isEmpty {
                    Text("Add an app to give it its own shortcuts.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .selectionDisabled()
                }
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand {
            if case .app(let id) = model.selection { AppRemoval.confirm(id, model: model) }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                AddAppMenu(exclude: Set(model.sidebarApps), onPick: { model.addApp($0) }) {
                    Label("Add App", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
                StatusDot(status: model.status)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}

/// Removing an app from the sidebar deletes its shortcuts, so ask first when it has any.
@MainActor enum AppRemoval {
    static func confirm(_ id: String, model: AppModel) {
        let count = model.document.rules(forApp: id).count
        guard count > 0 else { model.removeApp(id); return }
        let alert = NSAlert()
        alert.messageText = "Remove \(AppCatalog.name(for: id, in: model.document)) from Keyski?"
        alert.informativeText = count == 1 ? "Its shortcut will be deleted." : "Its \(count) shortcuts will be deleted."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { model.removeApp(id) }
    }
}

struct StatusDot: View {
    let status: EngineStatus

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch status {
        case .running: .green
        case .paused: .orange
        case .needsPermission: .red
        }
    }

    private var text: String {
        switch status {
        case .running: "Active"
        case .paused: "Paused"
        case .needsPermission: "Not set up"
        }
    }
}

struct PermissionBanner: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(model.accessibilityGranted
                 ? "Keyski still can't see key presses. Turn on Input Monitoring for Keyski."
                 : "Shortcuts won't work until Keyski has Accessibility permission.")
                .font(.callout)
            Spacer()
            Button("Set Up…") { model.showOnboarding = true }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.yellow.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct SecureInputBanner: View {
    let holder: SecureInput.Holder

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            Text("Shortcuts are paused while \(holder.name) has Secure Input on (a password field or secure typing). They work again once it's off.")
                .font(.callout)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.1))
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .combine)
    }
}
