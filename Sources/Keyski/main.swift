import AppKit
import KeyskiKit

// Command-line modes (development builds only: `make release` compiles without KEYSKI_DEV):
//   --selftest            end-to-end check of the real event tap and window moves, then exit (see SelfTest.swift)
//   --selftest-window     shows one plain window for the self-test to move (started by --selftest)
//   --rules-file PATH     use another rules file (demos, screenshots) instead of Application Support
//   --demo                the app with made-up shortcuts, its own preferences and a temporary iCloud folder, and no
//                         event tap: for trying the UI without touching the real setup (Capture.swift › Demo)
//   --capture DIR         draw every screen in light and dark into DIR with demo shortcuts, then exit (Capture.swift)
let args = CommandLine.arguments

#if KEYSKI_DEV  // Development builds only; `make release` leaves these modes out.
if args.contains("--selftest-window") {
    MainActor.assumeIsolated { SelfTest.showTestWindow() }
}

if let i = args.firstIndex(of: "--capture"), args.count > i + 1 {
    let folder = URL(fileURLWithPath: args[i + 1])
    exit(MainActor.assumeIsolated { Capture.run(into: folder) })
}

if args.contains("--selftest") {
    exit(MainActor.assumeIsolated { SelfTest.run() })
}

#endif

MainActor.assumeIsolated {
    let model: AppModel = {
        #if KEYSKI_DEV
        if args.contains("--demo") { return Demo.model() }
        if let i = args.firstIndex(of: "--rules-file"), args.count > i + 1 {
            return AppModel(store: RuleStore(url: URL(fileURLWithPath: args[i + 1])))
        }
        #endif
        return AppModel(store: RuleStore(url: RuleStore.defaultURL))
    }()
    let app = NSApplication.shared
    let delegate = AppDelegate(model: model)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
