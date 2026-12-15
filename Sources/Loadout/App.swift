import SwiftUI
import AppKit

/// Plain AppKit on purpose. A SwiftUI app needs a scene, and the only one that fits a
/// menu bar app, `Settings`, opens an empty window at launch.
@main
enum LoadoutApp {
    @MainActor private static let delegate = AppDelegate()

    @MainActor static func main() {
        LoadoutCommand.runIfRequested()
        #if DEBUG
        SnapshotRenderer.runIfRequested()
        #endif
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.mainMenu = menu()
        app.delegate = delegate
        app.run()
    }

    /// Never seen, but the keyboard shortcuts in text fields come from here.
    @MainActor private static func menu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
        }
        add("Loadout", [("Quit Loadout", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [
            ("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        return main
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: PanelController?
    private var store: AppStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Tests load the app too, and shouldn't put anything in the menu bar.
        guard NSClassFromString("XCTestCase") == nil else { return }
        let store = AppStore()
        self.store = store
        panel = PanelController(store: store, ports: PortsStore())
        store.setUpReloading()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard store?.hasUnsavedText == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit without saving?"
        alert.informativeText = "You have text in Loadout that isn’t saved yet."
        alert.addButton(withTitle: "Keep editing")
        alert.addButton(withTitle: "Quit anyway")
        NSApp.activate(ignoringOtherApps: true)
        // Above the panel, which floats.
        alert.window.level = .modalPanel
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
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
        // `LOADOUT_SNAPSHOT_SIZE=1320x820` crops the panel for pictures that don't need its full height.
        let size = ProcessInfo.processInfo.environment["LOADOUT_SNAPSHOT_SIZE"]
            .map { $0.split(separator: "x").compactMap { Double($0) } }
            .flatMap { $0.count == 2 ? CGSize(width: $0[0], height: $0[1]) : nil } ?? CGSize(width: 1320, height: 1024)
        var jobs: [(name: String, view: NSView, prepare: () -> Void)] = []
        for (appearanceName, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            for (name, prepare) in shots {
                let store = AppStore(readOnly: true, initialScope: scope)
                // Blur never reaches a snapshot, so something stands in for the desktop.
                let desktop = LinearGradient(colors: [.blue, .orange, .brown], startPoint: .top, endPoint: .bottom).opacity(0.5)
                let host = NSHostingView(rootView: MainView(store: store, ports: ports).frame(width: size.width, height: size.height).background(desktop))
                let window = NSWindow(
                    contentRect: NSRect(x: -6000, y: -4000, width: size.width, height: size.height),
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
            // Fades don't finish in a window nobody sees.
            var still = Transaction()
            still.disablesAnimations = true
            for job in jobs { withTransaction(still) { job.prepare() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                for job in jobs {
                    // The first control takes key focus in a fresh window, and its ring isn't part of the panel.
                    job.view.window?.makeFirstResponder(nil)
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
        func picky(_ store: AppStore) -> ToolItem? { picky(store.loginServices) }
        func picky(_ items: [ToolItem]) -> ToolItem? { items.max { ($0.login?.options.count ?? 0) < ($1.login?.options.count ?? 0) } }
        /// The row on the page with the most logins to choose from, so its menu has something to show.
        func pickyRow(_ store: AppStore) -> ToolItem? {
            picky((store.inventory.items[.claude] ?? []).filter { item in item.login != nil && item.controls.contains { $0.on } })
        }
        return [
            ("main", { _ in }),
            ("global", { $0.open(.global) }),
            ("search", { $0.query = "design"; $0.move(.down) }),
            ("login", { store in if let item = pickyRow(store) { store.popup = .login(item.id) } }),
            ("client", { store in if let id = store.state.clients.first?.id { store.open(.client(id)) } }),
            ("client-login", { store in
                guard let client = store.state.clients.first else { return }
                store.open(.client(client.id))
                if let item = picky(store.shownLogins(client)) { store.popup = .login(item.id) }
            }),
            ("add-login", { store in if let item = picky(store) { store.askForLogin(item, project: store.scope.projectPath) } }),
            ("add-project", { $0.dialog = .addProject("/tmp/new-client-site") }),
            ("global-off", { $0.dialog = .globalOff }),
            ("port", { $0.popup = .port(3000) }),
            ("codex", { $0.show(.codex) }),
            ("settings", { $0.open(.settings) }),
            ("settings-shared", { $0.projectLayer = .shared; $0.open(.settings) }),
            ("settings-global", { $0.open(.global); $0.open(.settings) }),
            ("settings-text", { $0.open(.global); $0.open(.settings); $0.startEditing($0.paths.claudeSettings) }),
            ("claude-md", { $0.open(.instructions) }),
            ("claude-md-global", { store in
                store.open(.global)
                store.open(.instructions)
                if let file = store.instructionFiles.first, let section = file.document.sections.dropFirst().first {
                    store.edit(file.url, section: section, original: section.content, text: section.content)
                }
            }),
        ]
    }
}
#endif
