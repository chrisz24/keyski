import KeyskiKit
import SwiftUI

/// The details sheet for one rule. Changes apply as they're made (like the rows), so there's only Done.
struct RuleEditor: View {
    @Bindable var model: AppModel
    let original: Rule
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @State private var pickingMenu = false
    @FocusState private var focus: Field?

    private enum Field { case done }

    private var rule: Rule { model.rule(original.id) ?? original }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    LabeledContent("Shortcut") {
                        recorder(.trigger, combo: rule.trigger, placeholder: "Record shortcut")
                    }
                    // Window moves live on the Windows page and keys on the app lists, so the editor doesn't
                    // offer a switch that would move the row to the other page.
                    if rule.action?.windowAction == nil {
                        Picker("Becomes", selection: actionKind) {
                            Text("Other keys").tag(ActionKind.keys)
                            if !rule.scope.isAllApps && !rule.scope.bundleIDs.isEmpty {
                                Text("Menu item").tag(ActionKind.menu)
                            }
                            Text("Nothing").tag(ActionKind.nothing)
                        }
                        .pickerStyle(.segmented)
                    }
                    if actionKind.wrappedValue == .keys {
                        LabeledContent("New keys") {
                            recorder(.action, combo: actionCombo, placeholder: "Record new keys")
                        }
                    }
                    if let path = rule.action?.menuPath {
                        LabeledContent("Menu item") {
                            Button(path.joined(separator: " › ")) { pickMenu() }
                                .lineLimit(2)
                        }
                    }
                    if let windowAction = rule.action?.windowAction {
                        LabeledContent("Window") {
                            WindowActionField(action: windowAction) { model.setWindowAction(rule.id, $0) }
                        }
                    }
                    TextField("Note", text: Binding(get: { rule.note }, set: { text in model.update(rule.id) { $0.note = text } }),
                              prompt: Text("Optional, e.g. “Close tab like Chrome”"))
                    Toggle("On", isOn: Binding(get: { rule.isEnabled }, set: { on in model.update(rule.id) { $0.isEnabled = on } }))
                }

                Section("Works in") {
                    // Leading radio buttons, as macOS draws a radio group (a bare picker in a grouped form
                    // turns into rows with trailing circles).
                    LabeledContent("Works in") {
                        Picker("Works in", selection: scopeKind) {
                            Text("All apps").tag(ScopeKind.all)
                            Text("Only in these apps").tag(ScopeKind.only)
                        }
                        .disabled(rule.action?.menuPath != nil)
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                    }

                    if rule.action?.menuPath != nil {
                        Text("Menu items only run in the apps below. Each app must have the same menu path.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    let ids = rule.scope.bundleIDs
                    if scopeKind.wrappedValue == .all {
                        if !ids.isEmpty { Text("Except in:").font(.callout).foregroundStyle(.secondary) }
                    } else if ids.isEmpty {
                        Label("Add at least one app, or this shortcut never runs.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .font(.callout)
                    }
                    ForEach(ids, id: \.self) { id in
                        HStack {
                            AppIcon(bundleID: id)
                            Text(AppCatalog.name(for: id, in: model.document))
                            Spacer()
                            Button {
                                setScopeIDs(ids.filter { $0 != id })
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                            }
                            .disabled(rule.action?.menuPath != nil && ids.count == 1)
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(AppCatalog.name(for: id, in: model.document))")
                        }
                    }
                    AddAppMenu(exclude: Set(ids), onPick: { app in
                        model.rememberName(of: app)
                        setScopeIDs(ids + [app.bundleID])
                    }) {
                        Label(scopeKind.wrappedValue == .all ? "Add Exception" : "Add App", systemImage: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Delete Shortcut", role: .destructive) {
                    dismiss()
                    model.delete([rule.id], undoManager: undoManager)
                }
                .foregroundStyle(.red)
                Spacer()
                // Esc closes too: changes already apply as they're made, so there's nothing to cancel.
                Button("Done") { close() }
                    .keyboardShortcut(.defaultAction)
                    .focused($focus, equals: .done)
            }
            .padding(16)
        }
        .frame(width: 460, height: sheetHeight)
        .sheet(isPresented: $pickingMenu) {
            if let id = menuApp {
                MenuCommandPicker(bundleID: id, appName: AppCatalog.name(for: id, in: model.document)) { path in
                    model.update(rule.id) { $0.action = .menu(path) }
                }
            }
        }
        .onExitCommand { close() }
        // Start on Done, not in the Note field, so typing doesn't land in the note by accident.
        .onAppear { focus = .done }
    }

    /// Fits the content: the fixed rows plus one row per app in "Works in", up to a point (then the form scrolls).
    private var sheetHeight: CGFloat {
        let base: CGFloat = rule.action?.menuPath != nil ? 560 : (rule.action?.windowAction == nil ? 520 : 470)
        let apps = CGFloat(rule.scope.bundleIDs.count) * 32
        let hint: CGFloat = (!rule.scope.isAllApps && rule.scope.bundleIDs.isEmpty) || (rule.scope.isAllApps && !rule.scope.bundleIDs.isEmpty) ? 30 : 0
        return min(base + apps + hint, 640)
    }

    private var menuApp: String? {
        if case .app(let id) = model.selection, rule.scope.bundleIDs.contains(id) { return id }
        return rule.scope.bundleIDs.first
    }

    private func pickMenu() {
        model.stopRecordingKeepingRow()
        pickingMenu = true
    }

    private func close() {
        model.cancelRecording()
        dismiss()
    }

    private func recorder(_ field: RecordingTarget.Field, combo: KeyCombo?, placeholder: String) -> some View {
        let target = RecordingTarget(ruleID: rule.id, field: field)
        return HStack(spacing: 8) {
            RecorderField(combo: combo, placeholder: placeholder, isRecording: model.recording == target,
                          onStart: { model.startRecording(target) }, onCancel: { model.cancelRecording() })
            ModifierToggles(combo: combo) { model.toggleModifier($0, field: field, ruleID: rule.id) }
        }
    }

    private var actionCombo: KeyCombo? {
        if case .remap(let combo) = rule.action { return combo }
        return nil
    }

    private enum ActionKind { case keys, window, menu, nothing }
    private enum ScopeKind { case all, only }

    private var actionKind: Binding<ActionKind> {
        Binding(get: {
            switch rule.action {
            case .menu: .menu
            case .disable: .nothing
            case .window: .window
            default: .keys
            }
        }, set: { kind in
            if kind == .menu { pickMenu(); return }
            model.stopRecordingKeepingRow()
            model.update(rule.id) { r in
                switch kind {
                case .menu: break
                case .nothing: r.action = .disable
                case .window: if r.action?.windowAction == nil { r.action = .window(.maximize) }
                case .keys: if r.action == .disable || r.action?.windowAction != nil || r.action?.menuPath != nil { r.action = nil }
                }
            }
            if kind == .keys, rule.action == nil { model.startRecording(RecordingTarget(ruleID: rule.id, field: .action)) }
        })
    }

    private var scopeKind: Binding<ScopeKind> {
        Binding(get: { rule.scope.isAllApps ? .all : .only }, set: { kind in
            model.update(rule.id) { r in
                switch kind {
                case .all: r.scope = .everywhere
                case .only:
                    if case .app(let id) = model.selection { r.scope = .apps(bundleIDs: [id]) } else { r.scope = .apps(bundleIDs: []) }
                }
            }
        })
    }

    private func setScopeIDs(_ ids: [String]) {
        model.update(rule.id) { r in
            r.scope = r.scope.isAllApps ? .allApps(except: ids) : .apps(bundleIDs: ids)
        }
    }
}
