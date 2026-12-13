import SwiftUI
import AppKit

@main
struct LoadoutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        #if DEBUG
        SnapshotRenderer.runIfRequested()
        #endif
    }

    /// The panel is a window of its own. SwiftUI needs a scene, and this one never shows.
    var body: some Scene {
        Settings { EmptyView() }
            .commands { CommandGroup(replacing: .appSettings) {} }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: PanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Tests load the app too, and shouldn't put anything in the menu bar.
        guard NSClassFromString("XCTestCase") == nil else { return }
        panel = PanelController(store: AppStore(), ports: PortsStore())
    }
}

// MARK: - Debug snapshots

#if DEBUG
/// `LOADOUT_SNAPSHOT=/some/dir .build/debug/Loadout` renders the panel in light and dark
/// into PNGs, then exits. Add `LOADOUT_HOME` for a fixture and `LOADOUT_SCOPE` for a
/// project. It never writes to any settings file.
enum SnapshotRenderer {
    @MainActor private static var windows: [NSWindow] = []

    @MainActor static func runIfRequested() {
        guard let dir = ProcessInfo.processInfo.environment["LOADOUT_SNAPSHOT"] else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let outDir = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let scope = ProcessInfo.processInfo.environment["LOADOUT_SCOPE"].map(Scope.project) ?? .allProjects
        let ports = PortsStore()
        ports.refresh()

        let shots = scenes(scope)
        var jobs: [(name: String, view: NSView, prepare: () -> Void)] = []
        for (appearanceName, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            for (name, prepare) in shots {
                let store = AppStore(readOnly: true, initialScope: scope)
                let host = NSHostingView(rootView: MainView(store: store, ports: ports).frame(width: 1320, height: 1024))
                let window = NSWindow(
                    contentRect: NSRect(x: -6000, y: -4000, width: 1320, height: 1024),
                    styleMask: [.borderless], backing: .buffered, defer: false
                )
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.orderFrontRegardless()
                windows.append(window)
                jobs.append(("\(name)-\(appearanceName)", host, { prepare(store) }))
            }
        }

        // Give the async loaders (connectors, ports, health) time to land.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            for job in jobs { job.prepare() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                for job in jobs {
                    job.view.layoutSubtreeIfNeeded()
                    guard let rep = job.view.bitmapImageRepForCachingDisplay(in: job.view.bounds) else { continue }
                    job.view.cacheDisplay(in: job.view.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: outDir.appendingPathComponent("\(job.name).png"))
                    }
                }
                exit(0)
            }
        }
        app.run()
    }

    @MainActor private static func scenes(_ scope: Scope) -> [(String, (AppStore) -> Void)] {
        func picky(_ store: AppStore) -> ToolItem? { store.loginServices.max { ($0.login?.options.count ?? 0) < ($1.login?.options.count ?? 0) } }
        return [
            ("main", { _ in }),
            ("global", { $0.open(.global) }),
            ("search", { $0.query = "design"; $0.move(.down) }),
            ("login", { store in if let item = picky(store) { store.popup = .login(item.id) } }),
            ("client", { store in if let id = store.state.clients.first?.id { store.open(.client(id)) } }),
            ("add-login", { store in if let item = picky(store) { store.askForLogin(item, project: store.scope.projectPath) } }),
            ("add-project", { $0.dialog = .addProject("/tmp/new-client-site") }),
            ("global-off", { $0.dialog = .globalOff }),
            ("codex", { $0.show(.codex) }),
        ]
    }
}
#endif
