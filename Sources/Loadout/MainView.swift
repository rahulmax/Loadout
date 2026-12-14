import SwiftUI
import AppKit

/// Where each popup's button sits, so the popup can hang off it.
struct PopupAnchor: PreferenceKey {
    static var defaultValue: [Popup: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Popup: Anchor<CGRect>], nextValue: () -> [Popup: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func popupAnchor(_ popup: Popup) -> some View {
        anchorPreference(key: PopupAnchor.self, value: .bounds) { [popup: $0] }
    }
}

struct MainView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var ports: PortsStore
    @FocusState private var searching: Bool

    static let sidebarWidth: CGFloat = 208

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            HStack(spacing: 0) {
                Sidebar(store: store, ports: ports)
                    .frame(width: Self.sidebarWidth)
                    .background(Theme.sunken)
                Group {
                    if store.selectedClient != nil && !store.isSearching {
                        ClientPage(store: store)
                    } else {
                        switch store.visibleTab {
                        case .tools: ToolsPage(store: store)
                        case .settings: SettingsPage(store: store)
                        case .instructions: InstructionsPage(store: store)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Hairline()
            Footer(store: store)
        }
        // Three columns don't fit in less. The window takes its smallest size from this, and
        // only a pinned one can be resized: the other fits itself to the screen.
        .frame(minWidth: store.pinned ? 1040 : nil, minHeight: store.pinned ? 520 : nil)
        .background(Theme.panel)
        .disabled(store.dialog != nil)
        .accessibilityHidden(store.dialog != nil)
        .overlayPreferenceValue(PopupAnchor.self) { anchors in
            GeometryReader { space in
                if let popup = store.popup, let anchor = anchors[popup] {
                    // Catches the click that closes it.
                    Color.black.opacity(0.001)
                        .onTapGesture { store.popup = nil }
                        .accessibilityLabel("Close")
                    PopupView(store: store, ports: ports, popup: popup)
                        .modifier(PopupPlacement(anchor: space[anchor], bounds: space.size))
                }
            }
        }
        .overlay {
            if let dialog = store.dialog {
                DialogView(store: store, dialog: dialog)
                    .transition(.opacity)
            }
        }
        .animation(Motion.reveal, value: store.dialog)
        .foregroundStyle(Theme.text)
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in searching = true }
        .onReceive(NotificationCenter.default.publisher(for: .leaveSearch)) { _ in searching = false }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Group {
                BrandMark()
                Text("Loadout").font(.sectionTitle)
            }
            .allowsHitTesting(false)
            SearchField(store: store, focused: $searching)
                .padding(.leading, 2)
            if store.availableHarnesses.count > 1 {
                Segments(
                    options: store.availableHarnesses.map { ($0, $0.shortLabel) },
                    selection: store.tool,
                    pick: store.show
                )
            }
            IconButton(icon: "lucide-rotate-cw", help: "Read every settings file and check logins again") {
                store.reload()
                store.refreshConnectors()
                ports.refresh()
            }
            PinButton(pinned: $store.pinned)
            OptionsMenu(store: store)
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background { if store.pinned { WindowDragArea() } }
    }
}

extension Notification.Name {
    static let focusSearch = Notification.Name("loadout.focusSearch")
    static let leaveSearch = Notification.Name("loadout.leaveSearch")
}

/// Keeps a popup inside the panel: below its button when there's room, above otherwise.
private struct PopupPlacement: ViewModifier {
    let anchor: CGRect
    let bounds: CGSize
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        let below = anchor.maxY + 6
        let fits = below + size.height < bounds.height - 12
        content
            .background(GeometryReader { box in
                Color.clear.onAppear { size = box.size }.onChange(of: box.size) { _, new in size = new }
            })
            .offset(
                x: max(12, min(anchor.minX - 8, bounds.width - size.width - 12)),
                y: fits ? below : max(12, anchor.minY - size.height - 6)
            )
            .opacity(size == .zero ? 0 : 1)
    }
}

struct PopupView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var ports: PortsStore
    let popup: Popup

    var body: some View {
        Group {
            switch popup {
            case .login(let id):
                if let item = store.item(id) { LoginPopup(store: store, item: item) }
            case .port(let number):
                if let entry = ports.ports.first(where: { $0.port == number }) {
                    PortPopup(store: ports, entry: entry, project: portName(entry)) { store.popup = nil }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised)
                .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.borderStrong, lineWidth: 1))
    }

    private func portName(_ entry: PortEntry) -> String {
        PortGroup.make(from: [entry], known: store.allFolders, home: NSHomeDirectory()).first?.name ?? entry.processName
    }
}

// MARK: - Header

private struct SearchField: View {
    @ObservedObject var store: AppStore
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            Icon("lucide-search", size: 15).foregroundStyle(Theme.textSecondary)
            TextField("", text: $store.query)
                .textFieldStyle(.plain)
                .font(.body13)
                .foregroundStyle(Theme.text)
                .focused(focused)
                .accessibilityLabel("Search plugins, MCPs and skills")
                // The system's own placeholder is too faint to read here.
                .overlay(alignment: .leading) {
                    if store.query.isEmpty {
                        Text("Search plugins, MCPs and skills").font(.body13).foregroundStyle(Theme.textTertiary).allowsHitTesting(false)
                    }
                }
            if store.isSearching {
                Text(verbatim: "\(store.matchCount) of \(store.totalRows)")
                    .font(.small).monospacedDigit().foregroundStyle(Theme.textSecondary)
                Button { store.query = "" } label: {
                    Icon("lucide-x", size: 14).foregroundStyle(Theme.text).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            } else {
                Text("⌘F").font(.small).foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, store.isSearching ? 5 : 10)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.sunken))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(focused.wrappedValue ? Theme.focus : Theme.borderStrong, lineWidth: focused.wrappedValue ? 2 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = true }
    }
}

private struct PinButton: View {
    @Binding var pinned: Bool
    @State private var hovering = false

    var body: some View {
        Button { pinned.toggle() } label: {
            Icon("lucide-pin", size: 15)
                .foregroundStyle(pinned ? Theme.accentText : hovering ? Theme.text : Theme.textSecondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                        .fill(pinned ? Theme.chip : hovering ? Theme.hover : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .onHover { hovering = $0 }
        .help(pinned ? "Unpin (⌘P). Clicking away closes Loadout again" : "Keep Loadout open (⌘P). You can then drag it by this bar and resize it")
        .accessibilityLabel("Keep open")
        .accessibilityAddTraits(pinned ? [.isToggle, .isSelected] : .isToggle)
    }
}

/// The empty parts of the header move a pinned panel, like a title bar.
private struct WindowDragArea: NSViewRepresentable {
    private final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView, context: Context) {}
}

private struct OptionsMenu: View {
    @ObservedObject var store: AppStore

    private var place: String { store.selectedProject?.name ?? "every project" }

    var body: some View {
        Menu {
            Section("Presets") {
                ForEach(store.state.presets) { preset in
                    Menu(preset.name) {
                        Button("Apply to \(place)") { store.apply(preset) }
                        Button("Delete") { store.deletePreset(preset) }
                    }
                }
                Button("Save what’s on as a preset…") { store.dialog = .presetName }
            }
            if store.selectedProject != nil {
                Section(place) {
                    Button("Turn all skills off") { store.turnOffAllSkills() }
                    Button("Follow Global for everything") { store.resetProject() }
                }
            }
            Section("Every project") {
                Button("Turn almost everything off…") { store.dialog = .globalOff }
                if store.state.globalOffBackup != nil {
                    Button("Put back what was on before…") { store.dialog = .restoreGlobal }
                }
                if store.state.migrationBackup != nil {
                    Button("Restore settings from before per-project control") { store.restoreBeforeMigration() }
                }
                if !store.inventory.deadOverrideKeys.isEmpty {
                    Button("Remove \(store.inventory.deadOverrideKeys.count) skill settings that do nothing") { store.removeDeadOverrides() }
                }
            }
            Section("Open Claude sessions") {
                if store.addonInstalled {
                    Button("Stop reloading changes automatically") { store.removeAddon() }
                } else {
                    Button("Reload changes automatically") { store.installAddon() }
                }
            }
            .disabled(store.addonBusy)
        } label: {
            Icon("lucide-ellipsis", size: 16)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Presets and more")
        .accessibilityLabel("More")
    }
}

// MARK: - Footer

private struct Footer: View {
    @ObservedObject var store: AppStore

    private var idleText: String {
        if store.isSearching { return "" }
        if let client = store.selectedClient { return "Changes to logins reload open \(client.name) sessions." }
        switch store.tool {
        case .claude:
            switch store.visibleTab {
            case .tools: break
            case .settings: return "Open sessions pick up most of these right away. The rest start with the next session."
            case .instructions: return "New sessions read these. An open one reads them again after /compact."
            }
        case .cursor: return "Cursor keeps its own switches. Loadout only shows them."
        default: return "\(store.tool.label) picks up changes in its next session."
        }
        if store.page == .global { return "A project can turn any of these off, or turn others on." }
        return store.expiredLogin == nil ? "" : "Everything else in \(store.selectedProject?.name ?? "") is working."
    }

    var body: some View {
        HStack(spacing: 8) {
            if let error = store.lastError {
                Icon("lucide-triangle-alert").foregroundStyle(Theme.warn)
                Text(verbatim: error).lineLimit(2).help(error)
            } else if store.isSearching && store.note == nil {
                KeyCap(text: "↑ ↓ ← →")
                Text("Move").padding(.trailing, 6)
                KeyCap(text: "Space")
                Text("Turn on or off").padding(.trailing, 6)
                KeyCap(text: "Esc")
                Text("Clear search")
            } else if let note = store.note {
                switch note.kind {
                case .done: Icon("lucide-check").foregroundStyle(Theme.ok)
                case .working: ProgressView().controlSize(.small)
                case .plain: EmptyView()
                }
                Text(verbatim: note.text).lineLimit(1).help(note.text)
            } else {
                Text(verbatim: idleText).lineLimit(1)
            }
            Spacer(minLength: 12)
            if store.canUndo {
                Button("Undo") { store.undo() }
                    .buttonStyle(PushButtonStyle())
                    .keyboardShortcut("z")
            }
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(LinkButtonStyle())
                .keyboardShortcut("q")
        }
        .font(.body13)
        .foregroundStyle(Theme.textSecondary)
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .frame(height: 46)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @ObservedObject var store: AppStore
    @ObservedObject var ports: PortsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    SidebarRow(
                        title: "Global", icon: "lucide-globe", count: store.globalCount, strong: true,
                        selected: store.page == .global
                    ) { store.open(.global) }
                    ForEach(store.groups) { group in
                        if let client = group.client {
                            SidebarRow(
                                title: client.name, icon: "lucide-briefcase", strong: true,
                                selected: store.page == .client(client.id)
                            ) { store.open(.client(client.id)) }
                            .contextMenu {
                                Button("Rename or remove…") { store.dialog = .client(client.id) }
                                Button("Add a project…") { store.chooseFolder(for: client.id) }
                            }
                        } else {
                            Text(store.state.clients.isEmpty ? "Projects" : "No client")
                                .font(.smallMedium)
                                .foregroundStyle(Theme.textTertiary)
                                .padding(.horizontal, 10)
                                .padding(.top, 10)
                                .padding(.bottom, 2)
                        }
                        ForEach(group.projects) { project in projectRow(project) }
                    }
                    SidebarRow(title: "Add client", icon: "lucide-plus") { store.dialog = .client(nil) }
                        .padding(.top, 4)
                    SidebarRow(title: "Add project", icon: "lucide-plus") { store.chooseFolder() }
                }
                .padding(10)
            }
            SidebarPorts(store: ports, known: store.allFolders, popup: $store.popup)
        }
    }

    private func projectRow(_ project: KnownProject) -> some View {
        SidebarRow(
            title: project.name, count: store.counts[project.path],
            selected: store.page == .project(project.path)
        ) { store.open(.project(project.path)) }
        .help(project.displayPath)
        .contextMenu {
            Menu("Client") {
                ForEach(store.state.clients) { client in
                    Toggle(client.name, isOn: Binding(
                        get: { store.state.projectClients[project.path] == client.id },
                        set: { _ in store.assign(project.path, to: client) }
                    ))
                }
                Divider()
                Button("No client") { store.assign(project.path, to: nil) }
                    .disabled(store.state.client(of: project.path) == nil)
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)]) }
            if store.state.client(of: project.path) == nil {
                Button("Remove from this list") { store.hideProject(project.path) }
            }
        }
    }
}

struct SidebarRow: View {
    let title: String
    var icon: String?
    var count: Int?
    var strong = false
    var selected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Icon(icon, size: 14) } else { Color.clear.frame(width: 14, height: 1) }
                Text(verbatim: title).font(strong ? .body13Medium : .body13).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if let count {
                    Text(verbatim: "\(count)").font(.small).monospacedDigit()
                        .foregroundStyle(selected ? Theme.accentText : Theme.textTertiary)
                        .accessibilityLabel("\(count) on")
                }
            }
            .foregroundStyle(selected ? Theme.accentText : strong || icon != nil ? Theme.text : Theme.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(selected ? Theme.chip : hovering ? Theme.hover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
