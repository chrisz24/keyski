import AppKit
import KeyskiKit
import SwiftUI

/// A key combo drawn as keycaps: ⌘ ⇧ K.
struct KeyCaps: View {
    let combo: KeyCombo
    var dimmed = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(combo.parts().enumerated()), id: \.offset) { _, part in
                Text(part)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .frame(minWidth: 14)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.background))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.separator))
                    .shadow(color: .black.opacity(0.08), radius: 0, y: 1)
            }
        }
        .opacity(dimmed ? 0.55 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(combo))
    }

    static func spoken(_ combo: KeyCombo) -> String {
        var words: [String] = []
        if combo.modifiers.contains(.control) { words.append("Control") }
        if combo.modifiers.contains(.option) { words.append("Option") }
        if combo.modifiers.contains(.shift) { words.append("Shift") }
        if combo.modifiers.contains(.command) { words.append("Command") }
        words.append(KeyNames.current.name(for: combo.keyCode))
        return words.joined(separator: " ")
    }
}

/// A clickable field that shows a combo (or a placeholder) and records a new one when clicked.
struct RecorderField: View {
    let combo: KeyCombo?
    let placeholder: String
    let isRecording: Bool
    var disabledText: String?
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        Button(action: isRecording ? onCancel : onStart) {
            Group {
                if isRecording {
                    Text("Press keys…")
                        .foregroundStyle(Color.accentColor)
                } else if let disabledText {
                    Text(disabledText).foregroundStyle(.secondary)
                } else if let combo {
                    KeyCaps(combo: combo)
                } else {
                    Text(placeholder).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .frame(minWidth: 110, minHeight: 24)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isRecording ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: isRecording ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .help(isRecording ? "Press the shortcut now. Esc cancels." : "Click, then press a shortcut")
        .accessibilityLabel(isRecording ? "Recording. Press the shortcut now, or Escape to cancel."
            : combo.map { KeyCaps.spoken($0) } ?? disabledText ?? placeholder)
        .accessibilityHint("Click to record a new shortcut")
    }
}

/// Four small toggles (⌃ ⌥ ⇧ ⌘) that add or remove a modifier from a recorded combo, for shortcuts that
/// are awkward or impossible to press while recording (for example ones the system grabs first).
struct ModifierToggles: View {
    let combo: KeyCombo?
    let onToggle: (Modifiers) -> Void

    private static let items: [(Modifiers, String, String)] = [
        (.control, "⌃", "Control"), (.option, "⌥", "Option"), (.shift, "⇧", "Shift"), (.command, "⌘", "Command"),
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.items, id: \.1) { modifier, symbol, name in
                let isOn = combo?.modifiers.contains(modifier) ?? false
                Button { onToggle(modifier) } label: {
                    Text(symbol)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .frame(width: 20, height: 20)
                        .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.05)))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOn ? "Remove \(name)" : "Add \(name)")
                .accessibilityLabel(name)
                .accessibilityValue(isOn ? "On" : "Off")
                .accessibilityAddTraits(.isToggle)
            }
        }
        .disabled(combo == nil)
        .opacity(combo == nil ? 0.55 : 1)
        .accessibilityHint(combo == nil ? "Record a key first" : "")
    }
}

struct AppIcon: View {
    let bundleID: String
    var size: CGFloat = 18

    var body: some View {
        Image(nsImage: AppCatalog.icon(for: bundleID))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A menu that adds an app: running apps first, then "Choose…".
struct AddAppMenu<Label: View>: View {
    let exclude: Set<String>
    let onPick: (AppInfo) -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            let running = AppCatalog.runningApps().filter { !exclude.contains($0.bundleID) }
            if !running.isEmpty {
                Section("Running Apps") {
                    ForEach(running) { app in
                        Button {
                            onPick(app)
                        } label: {
                            Image(nsImage: Self.menuIcon(app.bundleID))
                            Text(app.name)
                        }
                    }
                }
            }
            Divider()
            Button("Choose from Applications…") {
                if let app = AppCatalog.chooseApp() { onPick(app) }
            }
        } label: {
            label()
        }
    }

    @MainActor static func menuIcon(_ bundleID: String) -> NSImage {
        let source = AppCatalog.icon(for: bundleID)
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            source.draw(in: rect)
            return true
        }
        return image
    }
}

/// A small drawing of a screen with the area the window will fill, used as the icon of a window action.
struct WindowGlyph: View {
    let action: WindowAction
    var size: CGFloat = 18

    var body: some View {
        let width = size * 1.4, height = size
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
                .strokeBorder(.secondary, lineWidth: 1.2)
            if let unit = action.unitRect {
                let inner = CGSize(width: width - 4, height: height - 4)
                RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                    .fill(Color.accentColor)
                    .frame(width: max(1, unit.width * inner.width - 1), height: max(1, unit.height * inner.height - 1))
                    .offset(x: 2 + unit.minX * inner.width + 0.5, y: 2 + unit.minY * inner.height + 0.5)
            } else {
                Image(systemName: Self.symbol(for: action))
                    .font(.system(size: size * 0.55, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: width, height: height)
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    private static func symbol(for action: WindowAction) -> String {
        switch action {
        case .nextDisplay: "arrow.right"
        case .previousDisplay: "arrow.left"
        default: "arrow.uturn.backward"
        }
    }
}

/// Menu items for every window action, grouped (Halves, Quarters, …).
struct WindowActionMenuItems: View {
    /// Only actions with a fixed layout (no Restore or display moves), for drag-to-snap zones.
    var layoutsOnly = false
    let onPick: (WindowAction) -> Void

    var body: some View {
        ForEach(WindowAction.groups, id: \.0) { title, all in
            let actions = layoutsOnly ? all.filter { $0.unitRect != nil } : all
            if !actions.isEmpty {
                Section(title) {
                    ForEach(actions, id: \.self) { action in
                        Button(action.title) { onPick(action) }
                    }
                }
            }
        }
    }
}

/// Where a window shortcut sends the window, drawn like a recorder field; clicking it picks another place.
struct WindowActionField: View {
    let action: WindowAction
    let onPick: (WindowAction) -> Void

    var body: some View {
        Menu {
            WindowActionMenuItems(onPick: onPick)
        } label: {
            HStack(spacing: 6) {
                WindowGlyph(action: action, size: 12)
                Text(action.title).font(.callout).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 196, height: 24)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose where the window goes")
        .accessibilityLabel("Window: \(action.title)")
    }
}
