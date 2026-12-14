import AppKit
import ApplicationServices
import SwiftUI

/// AX elements stay on the worker that created them. Only titles cross into SwiftUI.
enum AppMenus {
    private static let commands = DispatchQueue(label: "Keyski menu commands", qos: .userInitiated)

    @MainActor static func run(_ path: [String], bundleID: String) {
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundleID else { return }
        let pid = front.processIdentifier
        let deadline = DispatchTime.now() + .seconds(2)
        commands.async {
            guard DispatchTime.now() < deadline else { return }
            if !press(path, pid: pid, canPress: { DispatchTime.now() < deadline && isFrontmost(pid) }) {
                DispatchQueue.main.async { NSSound.beep() }
            }
        }
    }

    private static func value(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key as CFString, &result) == .success else { return nil }
        return result
    }

    private static func isFrontmost(_ pid: pid_t) -> Bool {
        value(AXUIElementCreateApplication(pid), kAXFrontmostAttribute) as? Bool == true
    }

    private static func bar(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let bar = value(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        return (bar as! AXUIElement)
    }

    private static func children(_ item: AXUIElement) -> [AXUIElement] {
        value(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func submenu(_ item: AXUIElement) -> AXUIElement? {
        children(item).first { value($0, kAXRoleAttribute) as? String == kAXMenuRole }
    }

    /// Skip separators, the system Apple menu and indistinguishable siblings.
    private static func entries(_ menu: AXUIElement) -> [(String, AXUIElement)] {
        var seen = Set<String>(), duplicates = Set<String>()
        var items: [(String, AXUIElement)] = []
        for child in children(menu) {
            if Task.isCancelled { return [] }
            guard let name = value(child, kAXTitleAttribute) as? String, !name.isEmpty,
                  !(name == "Apple" && value(menu, kAXRoleAttribute) as? String == kAXMenuBarRole), value(child, "AXHidden") as? Bool != true else { continue }
            if !seen.insert(name).inserted { duplicates.insert(name) }
            items.append((name, child))
        }
        return items.filter { !duplicates.contains($0.0) }
    }

    static func paths(pid: pid_t) -> [[String]] {
        guard let root = bar(pid) else { return [] }
        var result: [[String]] = []
        func visit(_ menu: AXUIElement, _ prefix: [String]) {
            guard prefix.count < 12 else { return }
            for (title, item) in entries(menu) {
                guard !Task.isCancelled, result.count < 3000 else { return }
                let path = prefix + [title]
                if let nested = submenu(item) { visit(nested, path) }
                else if !prefix.isEmpty { result.append(path) }
            }
        }
        visit(root, [])
        return result
    }

    static func press(_ path: [String], pid: pid_t, canPress: () -> Bool) -> Bool {
        guard path.count >= 2, var menu = bar(pid) else { return false }
        for (index, title) in path.enumerated() {
            guard let (_, item) = entries(menu).first(where: { $0.0 == title }) else { return false }
            if index == path.count - 1 {
                guard submenu(item) == nil, value(item, kAXEnabledAttribute) as? Bool == true, canPress() else { return false }
                return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
            }
            guard let nested = submenu(item) else { return false }
            menu = nested
        }
        return false
    }
}

struct MenuCommandPicker: View {
    let bundleID: String
    let appName: String
    let choose: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var paths: [[String]] = []
    @State private var message: String?
    @State private var loading = true
    @State private var refresh = 0
    @State private var selection: [String]?
    @FocusState private var searching: Bool

    private var matches: [[String]] {
        paths.filter { query.isEmpty || $0.joined(separator: " › ").localizedStandardContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Choose a menu item in \(appName)", systemImage: "menubar.rectangle").font(.headline)
            HStack {
                TextField("Search menu items", text: $query).textFieldStyle(.roundedBorder).focused($searching)
                Button("Refresh", systemImage: "arrow.clockwise") { refresh += 1 }.disabled(loading)
            }
            let visible = matches
            List(visible, id: \.self, selection: $selection) { path in
                VStack(alignment: .leading, spacing: 2) {
                    Text(path.last ?? "")
                    Text(path.dropLast().joined(separator: " › ")).font(.caption).foregroundStyle(.secondary)
                }
                .tag(path)
                .accessibilityLabel(path.joined(separator: " › "))
            }
            .listStyle(.bordered)
            .overlay {
                if loading { ProgressView("Reading menus…") }
                else if visible.isEmpty { Text(message ?? "No matching commands").foregroundStyle(.secondary).padding() }
            }
            .onChange(of: query) { selection = matches.first }
            HStack {
                Text("Commands must be available when you press the shortcut.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose") {
                    guard let selection else { return }
                    dismiss()
                    choose(selection)
                }.keyboardShortcut(.defaultAction).disabled(selection == nil || loading)
            }
        }
        .padding(20)
        .frame(width: 520, height: 460)
        .task(id: refresh) {
            searching = true
            paths = []
            selection = nil
            loading = true
            defer { loading = false }
            guard AXIsProcessTrusted() else { message = "Allow Accessibility in System Settings, then refresh."; return }
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
                message = "Open \(appName), then click Refresh."
                return
            }
            let pid = app.processIdentifier
            let worker = Task.detached(priority: .userInitiated) { AppMenus.paths(pid: pid) }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            paths = result
            message = paths.isEmpty ? "No menus found. Open a window in \(appName), then refresh." : nil
            selection = matches.first
        }
    }
}
