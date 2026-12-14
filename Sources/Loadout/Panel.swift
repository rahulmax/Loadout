import SwiftUI
import AppKit

/// Borderless panels can't take the keyboard unless they say so.
private final class MainPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The menu bar item and the panel under it.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private let store: AppStore
    private let ports: PortsStore
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel: MainPanel
    private var monitors: [Any] = []
    private var picking = false
    private var closedAt = Date.distantPast
    private var observers: [Any] = []

    private static let size = NSSize(width: 1320, height: 1024)
    /// Narrower than this, three columns no longer fit.
    private static let smallest = NSSize(width: 1040, height: 520)
    private var openedAt = Date.distantPast

    init(store: AppStore, ports: PortsStore) {
        self.store = store
        self.ports = ports
        panel = MainPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        super.init()

        panel.title = "Loadout"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        panel.contentView = NSHostingView(rootView: MainView(store: store, ports: ports)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.borderStrong, lineWidth: 1))
            .ignoresSafeArea())

        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown])
        store.pickFolder = { [weak self] in self?.pickFolder($0) }
        store.startFollowing()
        followStore()
        drawItem()
    }

    /// Redraws whenever the store says it's about to change, once it has.
    private func followStore() {
        observers.append(store.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.storeChanged() }
        })
    }

    private func storeChanged() {
        drawItem()
        // The browser has to be able to come in front while a sign-in waits for it.
        panel.level = isSigningIn ? .normal : .floating
        if panel.isMovable != store.pinned { pinChanged() }
    }

    private func pinChanged() {
        panel.isMovable = store.pinned
        panel.styleMask = store.pinned ? [.borderless, .nonactivatingPanel, .resizable] : [.borderless, .nonactivatingPanel]
        panel.contentMinSize = store.pinned ? Self.smallest : .zero
        item.button?.highlight(panel.isVisible && !store.pinned)
    }

    private var isSigningIn: Bool {
        if case .waiting = store.dialog { return true }
        return false
    }

    // MARK: Menu bar

    private var drawn: (MenuBarInfo, Bool)?

    private func drawItem() {
        let info = store.menuBar
        guard let button = item.button, drawn?.0 != info || drawn?.1 != store.justChanged else { return }
        drawn = (info, store.justChanged)
        let image = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "backpack", accessibilityDescription: nil) ?? NSImage()
        image.size = NSSize(width: 17, height: 17)
        image.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading

        let size = NSFont.systemFontSize
        let color: NSColor = store.justChanged ? .white : .labelColor
        let name = info.name.count > 12 ? info.name.prefix(11).trimmingCharacters(in: .whitespaces) + "…" : info.name
        let title = NSMutableAttributedString(string: " \(name) ", attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color])
        title.append(NSAttributedString(string: "\(info.count)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold), .foregroundColor: color,
        ]))
        if info.needsAttention {
            title.append(NSAttributedString(string: " ●", attributes: [
                .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.systemYellow, .baselineOffset: 1.5,
            ]))
        }
        button.attributedTitle = title
        button.contentTintColor = store.justChanged ? .white : nil
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.layer?.backgroundColor = store.justChanged ? Theme.rgb(0x2D6DF0).cgColor : nil
        button.toolTip = info.needsAttention
            ? "Loadout: a login for \(info.name) expired"
            : "Loadout: \(info.count) plugins, MCPs and skills on in \(info.name)"
        button.setAccessibilityLabel("Loadout, \(info.name), \(info.count) on\(info.needsAttention ? ", a login expired" : "")")
    }

    // MARK: Opening and closing

    @objc private func toggle() {
        // The click that lands here also took the keyboard away, which closes the panel.
        if panel.isVisible || Date().timeIntervalSince(closedAt) < 0.25 { close() } else { open() }
    }

    private func open() {
        store.panelOpened()
        ports.startAutoRefresh()
        openedAt = Date()
        // A pinned panel comes back where it was, unless that screen is gone.
        if !store.pinned || !NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSPoint(x: panel.frame.midX, y: panel.frame.maxY - 27)) }) { place() }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        item.button?.highlight(!store.pinned)
        monitors = [
            // Only sees clicks in other apps, so it's a click away from Loadout.
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.closeUnlessHeld() }
            },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
            },
        ].compactMap { $0 }
    }

    private func place() {
        let button = item.button?.window?.frame ?? .zero
        let screen = item.button?.window?.screen ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let width = min(Self.size.width, area.width - 32)
        let height = min(Self.size.height, area.height - 16)
        let x = max(area.minX + 16, min(button.midX - width / 2, area.maxX - width - 16))
        panel.setFrame(NSRect(x: x, y: area.maxY - height - 6, width: width, height: height), display: true)
    }

    private func close() {
        guard panel.isVisible else { return }
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        store.popup = nil
        ports.stopAutoRefresh()
        panel.orderOut(nil)
        item.button?.highlight(false)
        closedAt = Date()
    }

    /// A folder picker or a sign-in takes the user out of the panel, and they come back to it.
    private var isHeld: Bool { store.pinned || picking || isSigningIn }

    private func closeUnlessHeld() {
        if !isHeld { close() }
    }

    /// A pinned panel can have been open for hours while the files changed.
    func windowDidBecomeKey(_ notification: Notification) {
        guard store.pinned, !picking, Date().timeIntervalSince(openedAt) > 1 else { return }
        store.reload()
    }

    func windowDidResignKey(_ notification: Notification) {
        // A menu or the picker can take the keyboard. Only leaving Loadout closes it.
        DispatchQueue.main.async {
            if NSApp.keyWindow == nil && !self.isHeld { self.close() }
        }
    }

    // MARK: Folder picker

    /// As a sheet it can't end up behind the panel, and the panel stays for what's next.
    private func pickFolder(_ done: @escaping (URL) -> Void) {
        guard !picking else { return }
        picking = true
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.canCreateDirectories = true
        picker.prompt = "Choose"
        picker.message = "Choose a project folder"
        NSApp.activate(ignoringOtherApps: true)
        picker.beginSheetModal(for: panel) { [weak self] response in
            MainActor.assumeIsolated {
                self?.panel.makeKeyAndOrderFront(nil)
                // Closing the sheet moves the keyboard around for a moment.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.picking = false }
                if response == .OK, let url = picker.url { done(url) }
            }
        }
    }

    // MARK: Keyboard

    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === panel, panel.attachedSheet == nil else { return false }
        let command = event.modifierFlags.contains(.command)
        let typing = panel.firstResponder is NSText
        if store.dialog != nil { return escapeDialog(event) }
        let showsTools = store.visibleTab == .tools
        switch event.keyCode {
        case 35 where command: // P
            store.pinned.toggle()
            return true
        case 6 where command && typing && !showsTools: // Z belongs to the text being edited.
            let undo = panel.firstResponder?.undoManager
            if event.modifierFlags.contains(.shift) { undo?.redo() } else { undo?.undo() }
            return true
        case 3 where command: // F
            store.cursor = nil
            NotificationCenter.default.post(name: .focusSearch, object: nil)
            return true
        case 53: // Esc
            if store.popup != nil {
                store.popup = nil
            } else if !store.query.isEmpty {
                store.query = ""
            } else if store.cursor != nil {
                store.cursor = nil
            } else if typing && !showsTools {
                panel.makeFirstResponder(nil)
            } else if !store.pinned {
                close()
            }
            return true
        case 48: // Tab moves the normal focus, so the arrows' row lets go.
            store.cursor = nil
            return false
        case 125, 126, 123, 124:
            let direction: AppStore.Direction = [125: .down, 126: .up, 123: .left][event.keyCode] ?? .right
            if command || !showsTools || store.selectedClient != nil && !store.isSearching { return false }
            // Left and right belong to the text while it's being typed.
            if typing && direction != .down { return false }
            if typing {
                NotificationCenter.default.post(name: .leaveSearch, object: nil)
                panel.makeFirstResponder(nil)
            }
            if !store.move(direction), direction == .up, !typing {
                NotificationCenter.default.post(name: .focusSearch, object: nil)
            }
            return true
        case 49 where !typing && store.cursor != nil: // Space
            store.toggleCursor()
            return true
        default:
            return false
        }
    }

    private func escapeDialog(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53 else { return false }
        if isSigningIn { store.cancelSignIn() } else { store.dialog = nil }
        return true
    }
}
