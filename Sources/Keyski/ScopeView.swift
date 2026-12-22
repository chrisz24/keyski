import KeyskiKit
import SwiftUI

/// One sidebar entry's shortcuts: All Apps, or a single app.
struct ScopeView: View {
    @Bindable var model: AppModel
    let item: SidebarItem
    @State private var pickingMenu = false
    @State private var selection = Set<UUID>()
    @Environment(\.undoManager) private var undoManager

    private var rules: [Rule] { model.rules(for: item) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if rules.isEmpty && inherited.isEmpty {
                ContentUnavailableView {
                    Label("No Shortcuts Yet", systemImage: "keyboard")
                } description: {
                    Text(emptyText)
                } actions: {
                    VStack(spacing: 12) {
                        Button("Add Shortcut") { model.addRule(to: item) }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut("n", modifiers: .command)
                        // A second Mac starts empty: point it to the shortcuts already in iCloud.
                        if item == .allApps, model.document.rules.isEmpty, !model.sync.isEnabled, model.sync.progress == nil, model.sync.driveAvailable {
                            Button("Have shortcuts on another Mac? Turn On iCloud Sync…") { SyncActions.turnOn(model) }
                                .buttonStyle(.link)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
        }
        .sheet(isPresented: $pickingMenu) {
            if case .app(let id) = item {
                MenuCommandPicker(bundleID: id, appName: title) { path in
                    model.addRule(to: item, menuPath: path)
                }
            }
        }
        .onChange(of: item) { selection = [] }
    }

    private var title: String {
        switch item {
        case .allApps: "All Apps"
        case .windows: "Windows"
        case .app(let id): AppCatalog.name(for: id, in: model.document)
        }
    }

    private var subtitle: String {
        switch item {
        case .allApps: "These shortcuts work in every app."
        case .windows: "Move and resize the window in front."
        case .app: "Only while \(title) is in front. These win over All Apps shortcuts."
        }
    }

    private var emptyText: String {
        switch item {
        case .allApps: "Add a shortcut, press the keys you want to change, then the keys they should become."
        case .windows: "Add a shortcut, press its keys, then pick where the window goes."
        case .app: "Shortcuts added here only work in \(title)."
        }
    }

    private var inherited: [Rule] {
        // Unfinished All Apps shortcuts do nothing yet, so they'd only be noise here.
        if case .app(let id) = item { return model.inheritedRules(for: id).filter { $0.trigger != nil && $0.action != nil } }
        return []
    }

    private var header: some View {
        HStack(spacing: 12) {
            switch item {
            case .allApps, .windows:
                Image(systemName: item == .windows ? "macwindow" : "globe")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
            case .app(let id):
                AppIcon(bundleID: id, size: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            .padding(.trailing, 4)
            if case .app = item {
                Button("Menu Item…", systemImage: "menubar.rectangle") {
                    model.cancelRecording()
                    pickingMenu = true
                }
                .help("Choose a menu command, then record its shortcut")
            }
            Button {
                model.addRule(to: item)
            } label: {
                Label("Add Shortcut", systemImage: "plus")
            }
            .keyboardShortcut("n", modifiers: .command)
            if case .app(let id) = item {
                Menu {
                    Button("Remove \(title) from Keyski…", role: .destructive) { AppRemoval.confirm(id, model: model) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More for \(title)")
                .accessibilityLabel("More for \(title)")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var list: some View {
        ScrollViewReader { proxy in
        List(selection: $selection) {
            Section {
                ForEach(rules) { rule in
                    RuleRow(model: model, rule: rule, item: item)
                        .tag(rule.id)
                        .id(rule.id)
                        .contextMenu { rowMenu(rule) }
                }
                .onMove { model.move(in: item, from: $0, to: $1) }
                .onDelete { offsets in model.delete(Set(offsets.map { rules[$0].id }), undoManager: undoManager) }
                if rules.isEmpty {
                    HStack {
                        Text("Nothing only for \(title) yet.").foregroundStyle(.secondary)
                        Button("Add Shortcut") { model.addRule(to: item) }.buttonStyle(.link)
                    }
                    .font(.callout)
                    .padding(.vertical, 4)
                    .selectionDisabled()
                }
            } header: {
                if !inherited.isEmpty { Text("In \(title)") }
            }
            if case .app(let id) = item, !inherited.isEmpty {
                Section {
                    ForEach(inherited) { rule in
                        InheritedRow(model: model, rule: rule, bundleID: id)
                            .selectionDisabled()
                    }
                } header: {
                    HStack {
                        Text("From All Apps")
                        Spacer()
                        Button("Open All Apps") { model.selection = .allApps }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                } footer: {
                    Text("To change one of these only in \(title), choose Change in \(title) from its ⋯ menu.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .onDeleteCommand { model.delete(selection, undoManager: undoManager) }
        .opacity(model.isPaused ? 0.6 : 1)
        .onChange(of: model.recording) { _, target in
            guard let target, rules.last?.id == target.ruleID else { return }
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(target.ruleID, anchor: .bottom) }
        }
        }
    }

    @ViewBuilder
    private func rowMenu(_ rule: Rule) -> some View {
        Button("Edit…") { model.editingRuleID = rule.id }
        Button("Duplicate") { model.duplicate(rule.id) }
        Button(rule.isEnabled ? "Turn Off" : "Turn On") { model.update(rule.id) { $0.isEnabled.toggle() } }
        Divider()
        Button("Delete", role: .destructive) {
            model.delete(selection.contains(rule.id) ? selection : [rule.id], undoManager: undoManager)
        }
    }
}

struct RuleRow: View {
    let model: AppModel
    let rule: Rule
    let item: SidebarItem
    @State private var pickingMenu = false
    @State private var hovering = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private func recording(_ field: RecordingTarget.Field) -> Bool {
        model.recording == RecordingTarget(ruleID: rule.id, field: field)
    }

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { rule.isEnabled }, set: { on in model.update(rule.id) { $0.isEnabled = on } }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .accessibilityLabel(rule.trigger.map { "\(KeyCaps.spoken($0)) shortcut" } ?? "New shortcut")
                .accessibilityValue(rule.isEnabled ? "On" : "Off")
                .help(rule.isEnabled ? "Turn this shortcut off" : "Turn this shortcut on")

            VStack(alignment: .leading, spacing: 3) {
                // Narrow window: drop the modifier toggles (they're also in the edit sheet) before clipping.
                ViewThatFits(in: .horizontal) {
                    keys(withToggles: true)
                    keys(withToggles: false)
                }
                if let caption {
                    // Orange only on the icon: orange text on white falls below 4.5:1 contrast.
                    Label {
                        Text(caption.text).foregroundStyle(caption.warning ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    } icon: {
                        Image(systemName: caption.symbol).foregroundStyle(caption.warning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    }
                    .font(.caption)
                    .labelStyle(.titleAndIcon)
                }
            }
            .opacity(rule.isEnabled ? 1 : 0.5)

            Spacer(minLength: 8)

            scopeChips
            Menu {
                Button("Edit…") { model.editingRuleID = rule.id }
                Divider()
                // Each page offers only actions that keep the row on it: a window move lives on the Windows
                // page, keys and "nothing" on the app lists.
                if item == .windows {
                    Menu("Move Window") {
                        WindowActionMenuItems { model.setWindowAction(rule.id, $0) }
                    }
                } else {
                    if case .app = item {
                        Button("Choose Menu Item…") { pickMenu() }
                    }
                    Button("Record New Keys") { model.startRecording(RecordingTarget(ruleID: rule.id, field: .action)) }
                    Button("Do Nothing (Turn Shortcut Off)") { model.update(rule.id) { $0.action = .disable } }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            } primaryAction: {
                model.editingRuleID = rule.id
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Click to edit; hold for what the shortcut does")
            .accessibilityLabel("More options")
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .sheet(isPresented: $pickingMenu) {
            if case .app(let id) = item {
                MenuCommandPicker(bundleID: id, appName: AppCatalog.name(for: id, in: model.document)) { path in
                    model.update(rule.id) { $0.action = .menu(path) }
                }
            }
        }
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    /// The ⌘⌥⌃⇧ chips show while the pointer is on the row or a key is being recorded, so a list at rest
    /// reads as plain "keys → keys". With VoiceOver on they always show, so they stay reachable.
    private var showsChips: Bool { hovering || voiceOver || recording(.trigger) || recording(.action) }

    private func pickMenu() {
        model.stopRecordingKeepingRow()
        pickingMenu = true
    }

    private func keys(withToggles: Bool) -> some View {
        HStack(spacing: 8) {
            RecorderField(combo: rule.trigger, placeholder: "Record shortcut", isRecording: recording(.trigger),
                          onStart: { model.startRecording(RecordingTarget(ruleID: rule.id, field: .trigger)) },
                          onCancel: { model.cancelRecording() })
            if withToggles, showsChips {
                ModifierToggles(combo: rule.trigger) { model.toggleModifier($0, field: .trigger, ruleID: rule.id) }
                    .transition(.opacity)
            }
            Image(systemName: "arrow.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityLabel("becomes")
            if let path = rule.action?.menuPath, case .app = item, !recording(.action) {
                let title = path.joined(separator: " › ")
                Button { pickMenu() } label: {
                    Label(title, systemImage: "menubar.rectangle").lineLimit(1).truncationMode(.middle)
                }
                .help(title)
            } else if let windowAction = rule.action?.windowAction {
                WindowActionField(action: windowAction) { model.setWindowAction(rule.id, $0) }
            } else {
                RecorderField(combo: actionCombo, placeholder: "Record new keys", isRecording: recording(.action),
                              disabledText: rule.action == .disable ? "Does nothing" : nil,
                              onStart: { model.startRecording(RecordingTarget(ruleID: rule.id, field: .action)) },
                              onCancel: { model.cancelRecording() })
                if withToggles, showsChips, rule.action != .disable {
                    ModifierToggles(combo: actionCombo) { model.toggleModifier($0, field: .action, ruleID: rule.id) }
                        .transition(.opacity)
                }
            }
        }
    }

    private var actionCombo: KeyCombo? {
        if case .remap(let combo) = rule.action { return combo }
        return nil
    }

    private struct Caption { var text: String; var symbol: String; var warning: Bool }

    /// One line under the row: a problem first, otherwise the note.
    private var caption: Caption? {
        let note = model.notes[rule.id]
        let isRecording = model.recording?.ruleID == rule.id
        if !isRecording, rule.trigger == nil || rule.action == nil {
            return Caption(text: rule.trigger == nil ? "Unfinished: record the keys to change." : "Unfinished: record the keys they become.",
                           symbol: "circle.dashed", warning: true)
        }
        if isRecording {
            return Caption(text: "Press the keys now, or esc to cancel.", symbol: "record.circle", warning: false)
        }
        if note?.shadowedBy != nil {
            return Caption(text: "Never used: a shortcut higher in the list has the same keys.", symbol: "exclamationmark.triangle", warning: true)
        }
        if let trigger = rule.trigger, rule.scope.isAllApps, trigger.isPlainTyping, rule.isEnabled {
            return Caption(text: "Changes normal typing in every app.", symbol: "exclamationmark.triangle", warning: true)
        }
        if let overridden = note?.overriddenIn, !overridden.isEmpty {
            let names = overridden.map { AppCatalog.name(for: $0, in: model.document) }
            return Caption(text: "Replaced in \(ListFormatter.localizedString(byJoining: names))", symbol: "arrow.triangle.branch", warning: false)
        }
        if note?.overrides == true {
            return Caption(text: rule.note.isEmpty ? "Replaces the All Apps shortcut here" : rule.note, symbol: "arrow.triangle.branch", warning: false)
        }
        if !rule.note.isEmpty { return Caption(text: rule.note, symbol: "text.alignleft", warning: false) }
        return nil
    }

    /// Other apps a multi-app rule also covers, or the apps an all-apps rule skips.
    @ViewBuilder private var scopeChips: some View {
        switch rule.scope {
        case .apps(let ids):
            let others = ids.filter { item != .app($0) }
            if !others.isEmpty {
                HStack(spacing: -4) {
                    ForEach(others.prefix(3), id: \.self) { AppIcon(bundleID: $0, size: 16) }
                }
                .help("Also in " + ListFormatter.localizedString(byJoining: others.map { AppCatalog.name(for: $0, in: model.document) }))
            }
        case .allApps(let except):
            if !except.isEmpty {
                Text("Except \(except.count == 1 ? AppCatalog.name(for: except[0], in: model.document) : "\(except.count) apps")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.quaternary))
                    .help("Not used in " + ListFormatter.localizedString(byJoining: except.map { AppCatalog.name(for: $0, in: model.document) }))
            }
        }
    }
}

/// An all-apps rule shown (read-only) under an app.
struct InheritedRow: View {
    let model: AppModel
    let rule: Rule
    let bundleID: String

    private var overridden: Bool { model.notes[rule.id]?.overriddenIn.contains(bundleID) ?? false }

    var body: some View {
        HStack(spacing: 8) {
            if let trigger = rule.trigger { KeyCaps(combo: trigger, dimmed: true) }
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
            switch rule.action {
            case .remap(let combo): KeyCaps(combo: combo, dimmed: true)
            case .menu(let path): Text(path.joined(separator: " › "))
            case .disable: Text("Does nothing").font(.callout).foregroundStyle(.secondary)
            case .window(let action):
                Label { Text(action.title) } icon: { WindowGlyph(action: action, size: 11) }
                    .font(.callout).foregroundStyle(.secondary)
            case nil: Text("Not set").font(.callout).foregroundStyle(.secondary)
            }
            if overridden {
                Text("Replaced here").font(.caption).foregroundStyle(.secondary)
            } else if !rule.isEnabled {
                Text("Off").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("Change in \(AppCatalog.name(for: bundleID, in: model.document))…") { model.override(rule.id, in: bundleID) }
                Button("Turn Off in \(AppCatalog.name(for: bundleID, in: model.document))") { model.exclude(rule.id, from: bundleID) }
                Divider()
                Button("Edit in All Apps…") { model.editingRuleID = rule.id }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More options")
        }
        .padding(.vertical, 3)
        .padding(.leading, 34)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}
