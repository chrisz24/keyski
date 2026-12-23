import KeyskiKit
import SwiftUI

/// The Windows page: drag-to-snap and the shortcuts that move windows.
struct WindowsView: View {
    @Bindable var model: AppModel
    @State private var selection = Set<UUID>()
    @State private var addedMessage: String?
    @Environment(\.undoManager) private var undoManager

    private var rules: [Rule] { model.rules(for: .windows) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            List(selection: $selection) {
                Section {
                    Toggle("Resize windows with shortcuts on the same display", isOn: $model.resizeWindowsOnMove)
                        .selectionDisabled()
                    Toggle("Scale windows when moving between displays", isOn: $model.scaleBetweenDisplays)
                        .help("Shortcuts and drags keep the same share of the new display’s usable width and height.")
                        .selectionDisabled()
                    Toggle("Restore original size when dragging a snapped window away", isOn: $model.restoreSizeOnDrag)
                        .selectionDisabled()
                } header: {
                    Text("Window Size")
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                Section {
                    snapping
                } header: {
                    Text("Drag to Snap")
                }
                Section {
                    if rules.isEmpty {
                        emptyShortcuts
                    }
                    ForEach(rules) { rule in
                        RuleRow(model: model, rule: rule, item: .windows)
                            .tag(rule.id)
                            .contextMenu {
                                Button("Edit…") { model.editingRuleID = rule.id }
                                Button("Duplicate") { model.duplicate(rule.id) }
                                Divider()
                                Button("Delete", role: .destructive) {
                                    model.delete(selection.contains(rule.id) ? selection : [rule.id], undoManager: undoManager)
                                }
                            }
                    }
                    .onDelete { offsets in model.delete(Set(offsets.map { rules[$0].id }), undoManager: undoManager) }
                } header: {
                    Text("Shortcuts")
                } footer: {
                    if !rules.isEmpty {
                        Text(model.resizeWindowsOnMove
                             ? "Repeat a half shortcut to move to the next display. At the last display, the window wraps to the first. On one display it stays at half size."
                             : "Half shortcuts move to an edge. Repeat to move to the next display, wrapping at the last one. Fill Screen, Almost Fill, Full Height and Restore still resize.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.inset)
            .alternatingRowBackgrounds(.disabled)
            .onDeleteCommand { model.delete(selection, undoManager: undoManager) }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "macwindow")
                .font(.system(size: 22))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("Windows").font(.title3.weight(.semibold))
                Text("Move and resize the window in front with a shortcut, or by dragging it to an edge.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            .padding(.trailing, 4)
            Menu {
                Button("Add Recommended Shortcuts") { addRecommended() }
            } label: {
                Label("Add Shortcut", systemImage: "plus")
            } primaryAction: {
                model.addRule(to: .windows)
            }
            .fixedSize()
            .keyboardShortcut("n", modifiers: .command)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var emptyShortcuts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No window shortcuts yet. Start with the usual set (⌃⌥← and ⌃⌥→ for halves, ⌃⌥U I J K for quarters, ⌃⌥↩ to fill the screen…) and change any of them.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Add Recommended Shortcuts") { addRecommended() }
                    .buttonStyle(.borderedProminent)
                Button("Add One") { model.addRule(to: .windows) }
            }
        }
        .padding(.vertical, 6)
        .selectionDisabled()
    }

    private func addRecommended() {
        let added = model.addRecommendedWindowShortcuts()
        if added < RecommendedWindowShortcuts.all.count {
            let skipped = RecommendedWindowShortcuts.all.count - added
            model.errorMessage = "Added \(added) shortcuts. Skipped \(skipped) whose keys you already use."
        }
    }

    @ViewBuilder private var snapping: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Snap windows dragged to the screen's edges and corners",
                   isOn: Binding(get: { model.snapping.isEnabled }, set: { model.setSnappingEnabled($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
            if model.snapping.isEnabled && model.systemTilingOn {
                VStack(alignment: .leading, spacing: 8) {
                    Label("macOS tiles windows dragged to the edges too, so both will act at once.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Turn Off macOS Tiling") { model.turnOffSystemTiling() }
                            .buttonStyle(.borderedProminent)
                            .help("Turns off “Drag windows to screen edges to tile” in Desktop & Dock")
                        Button("Open Desktop & Dock…") { model.openDesktopSettings() }
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.orange.opacity(0.1)))
            }
            ZoneDiagram(model: model)
                .onAppear { model.refreshSystemTiling() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    model.refreshSystemTiling()
                }
                .disabled(!model.snapping.isEnabled)
                .opacity(model.snapping.isEnabled ? 1 : 0.5)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 6)
        .selectionDisabled()
    }
}

/// A screen with a menu at each edge and corner that picks what dragging a window there does.
private struct ZoneDiagram: View {
    let model: AppModel

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
            VStack(spacing: 4) {
                Text("Drag a window's title bar to an edge or corner")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Reset to Defaults") { model.resetSnapZones() }
                    .buttonStyle(.link)
                    .font(.caption)
                    .disabled(model.snapping.zones == SnapSettings.defaultZones)
            }
            .padding(.horizontal, 110)
            .multilineTextAlignment(.center)
        }
        .frame(width: 440, height: 200)
        .overlay(alignment: .topLeading) { zone(.topLeft) }
        .overlay(alignment: .top) { zone(.top) }
        .overlay(alignment: .topTrailing) { zone(.topRight) }
        .overlay(alignment: .leading) { zone(.left) }
        .overlay(alignment: .trailing) { zone(.right) }
        .overlay(alignment: .bottomLeading) { zone(.bottomLeft) }
        .overlay(alignment: .bottom) { zone(.bottom) }
        .overlay(alignment: .bottomTrailing) { zone(.bottomRight) }
        .padding(.vertical, 4)
    }

    private func zone(_ zone: SnapZone) -> some View {
        let action = model.snapping.zones[zone]
        return Menu {
            Button("Nothing") { model.setSnapZone(zone, to: nil) }
            Divider()
            WindowActionMenuItems(layoutsOnly: true) { model.setSnapZone(zone, to: $0) }
        } label: {
            VStack(spacing: 3) {
                if let action {
                    WindowGlyph(action: action, size: 16)
                } else {
                    Image(systemName: "minus").font(.caption).foregroundStyle(.tertiary).frame(height: 16)
                }
                Text(action?.shortTitle ?? "Nothing")
                    .font(.caption2)
                    .foregroundStyle(action == nil ? .tertiary : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 92, height: 40)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.background.opacity(0.8)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(6)
        .help("\(zone.title): \(action?.title ?? "nothing")")
        .accessibilityLabel("\(zone.title): \(action?.title ?? "nothing")")
    }
}
