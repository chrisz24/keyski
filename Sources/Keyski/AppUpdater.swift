import Combine
import Sparkle
import SwiftUI

@MainActor
final class AppUpdater: NSObject, ObservableObject {
    static let shared = AppUpdater()
    @Published private(set) var canCheck = false
    @Published private(set) var lastChecked: Date?
    @Published private(set) var failure: String?
    @Published private(set) var automaticChecks = false
    @Published private(set) var automaticInstalls = false
    private var controller: SPUStandardUpdaterController?

    func start() {
        guard controller == nil else { return }
        let driver = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        let updater = driver.updater
        do { try updater.start() } catch {
            failure = error.localizedDescription
            return
        }
        controller = driver
        updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main).assign(to: &$canCheck)
        updater.publisher(for: \.lastUpdateCheckDate).receive(on: RunLoop.main).assign(to: &$lastChecked)
        updater.publisher(for: \.automaticallyChecksForUpdates).receive(on: RunLoop.main).assign(to: &$automaticChecks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).receive(on: RunLoop.main).assign(to: &$automaticInstalls)
    }

    func setChecks(_ enabled: Bool) {
        if !enabled { setInstalls(false) }
        controller?.updater.automaticallyChecksForUpdates = enabled
    }

    func setInstalls(_ enabled: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = enabled
    }

    func addCheckItem(to menu: NSMenu) {
        guard let controller else { return }
        menu.addItem(withTitle: "Check for Updates…",
                     action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                     keyEquivalent: "").target = controller
    }

    func check() { controller?.checkForUpdates(nil) }
}

struct UpdateSettings: View {
    @ObservedObject private var updates = AppUpdater.shared

    var body: some View {
        Section {
            Toggle("Check for updates daily", isOn: Binding(get: { updates.automaticChecks }, set: updates.setChecks))
                .disabled(updates.failure != nil)
            Toggle("Download and install updates automatically",
                   isOn: Binding(get: { updates.automaticInstalls }, set: updates.setInstalls))
                .disabled(!updates.automaticChecks)
            HStack {
                Text(updates.lastChecked.map { "Last checked " + $0.formatted() } ?? "No checks yet")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Check Now") { updates.check() }.disabled(!updates.canCheck)
            }
        } header: {
            Text("Software Updates")
        } footer: {
            Text(updates.failure ?? "Keyski checks updates.chrisziko.net for signed updates. Your shortcuts stay private.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
