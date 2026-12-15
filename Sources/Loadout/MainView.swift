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

    static let sidebarWidth: CGFloat = 232

    private static let shape = RoundedRectangle(cornerRadius: Theme.windowRadius, style: .continuous)

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(store: store, ports: ports)
                .frame(width: Self.sidebarWidth)
                .overlay(alignment: .trailing) { Rectangle().fill(Theme.border).frame(width: 1) }
                .background { Theme.glassTint.clipShape(Self.leading) }
            VStack(spacing: 0) {
                header.background(Theme.chrome)
                tabs
                page.frame(maxWidth: .infinity, maxHeight: .infinity)
                Hairline()
                Footer(store: store)
            }
            .background { Theme.panel.overlay(Theme.sheen) }
            .clipShape(Self.trailing)
        }
        .background { Glass() }
        // Three columns don't fit in less. The window takes its smallest size from this, and
        // only a pinned one can be resized: the other fits itself to the screen.
        .frame(minWidth: store.pinned ? 1064 : nil, minHeight: store.pinned ? 520 : nil)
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
                    .clipShape(Self.shape)
                    .transition(.opacity)
            }
        }
        .overlay(Self.shape.strokeBorder(Theme.rim, lineWidth: 1).allowsHitTesting(false))
        .animation(Motion.reveal, value: store.dialog)
        .foregroundStyle(Theme.text)
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in searching = true }
        .onReceive(NotificationCenter.default.publisher(for: .leaveSearch)) { _ in searching = false }
    }

    // Each side rounds its own corners: one clip around both would flatten the glass.
    private static let leading = UnevenRoundedRectangle(
        topLeadingRadius: Theme.windowRadius, bottomLeadingRadius: Theme.windowRadius, style: .continuous
    )
    private static let trailing = UnevenRoundedRectangle(
        bottomTrailingRadius: Theme.windowRadius, topTrailingRadius: Theme.windowRadius, style: .continuous
    )

    @ViewBuilder private var page: some View {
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

    /// Always one row, so the page doesn't jump when a search starts. Only Claude has more
    /// than one tab; everywhere else the single one says what you're looking at.
    @ViewBuilder private var tabs: some View {
        if store.isSearching {
            PageTabs(options: [(0, "Search", "lucide-search")], selection: 0) { _ in }
        } else if store.selectedClient != nil {
            PageTabs(options: [(0, "Client", "lucide-briefcase")], selection: 0) { _ in }
        } else if store.tool == .claude {
            PageTabs(options: Tab.allCases.map { ($0, $0.rawValue, $0.icon) }, selection: store.visibleTab) { store.open($0) }
        } else {
            PageTabs(options: [(Tab.tools, Tab.tools.rawValue, Tab.tools.icon)], selection: .tools) { _ in }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            SearchField(store: store, focused: $searching)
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

private extension Tab {
    var icon: String {
        switch self {
        case .tools: return "lucide-blocks"
        case .settings: return "lucide-sliders-horizontal"
        case .instructions: return "lucide-file-text"
        }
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
        .floatingSurface(radius: 16)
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
                // Names of tools aren't words, and the suggestions cover the list.
                .autocorrectionDisabled()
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
                    Icon("lucide-x", size: 14).foregroundStyle(Theme.text).frame(width: 22, height: 22).focusRing(radius: 5).contentShape(Rectangle())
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
        .well(radius: 16, focused: focused.wrappedValue)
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
                        .fill(pinned ? Theme.hover : hovering ? Theme.hover : .clear)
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

/// Two left edges for the whole sidebar: icons, then text. A project sits one step in, so
/// its icon starts where its client's name does.
enum SidebarGrid {
    /// From the sidebar's edge to a row's highlight.
    static let margin: CGFloat = 6
    /// From the sidebar's edge to the icons on the left and the numbers on the right.
    static let edge: CGFloat = 12
    static let icon: CGFloat = 14
    static let gap: CGFloat = 8
    static let indent = icon + gap
}

private struct Sidebar: View {
    @ObservedObject var store: AppStore
    @ObservedObject var ports: PortsStore
    /// Group ids, one per line. Only how the list looks, so it stays out of state.json.
    @AppStorage("collapsedGroups") private var collapsed = ""
    /// Groups listing every project. Not kept: the short list is the point.
    @State private var full: Set<String> = []

    private var closed: Set<String> { Set(collapsed.split(separator: "\n").map(String.init)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark()
                Text("Loadout").font(.sectionTitle)
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
            .padding(.horizontal, SidebarGrid.edge)
            .frame(height: 54)
            .background { if store.pinned { WindowDragArea() } }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SidebarRow(title: "Global", icon: "lucide-globe", badge: "\(store.globalCount)", badgeLabel: "\(store.globalCount) on", strong: true, selected: store.page == .global) {
                        store.open(.global)
                    }
                    .padding(.horizontal, SidebarGrid.margin)
                    .padding(.bottom, 8)
                    ForEach(store.groups) { group in section(group) }
                    Hairline()
                    VStack(spacing: 1) {
                        SidebarRow(title: "Add client", icon: "lucide-plus") { store.dialog = .client(nil) }
                        SidebarRow(title: "Add project", icon: "lucide-plus") { store.chooseFolder() }
                    }
                    .padding(.horizontal, SidebarGrid.margin)
                    .padding(.vertical, 8)
                }
            }
            Hairline()
            SidebarPorts(store: ports, known: store.allFolders, popup: $store.popup)
        }
    }

    @ViewBuilder private func section(_ group: SidebarGroup) -> some View {
        let id = group.client?.id ?? "none"
        let open = !closed.contains(id)
        let all = full.contains(id)
        let shown = group.shown(open: open, all: all, selected: store.scope.projectPath)
        SidebarBand(
            title: group.client?.name ?? (store.state.clients.isEmpty ? "Projects" : "No client"),
            count: group.projects.count, open: open, selected: group.client.map { store.page == .client($0.id) } ?? false,
            toggle: { collapsed = (open ? closed.union([id]) : closed.subtracting([id])).sorted().joined(separator: "\n") },
            show: group.client.map { client in { store.open(.client(client.id)) } },
            add: { store.chooseFolder(for: group.client?.id) }
        )
        .contextMenu {
            if let client = group.client {
                Button("Rename or remove…") { store.dialog = .client(client.id) }
                Button("Add a project…") { store.chooseFolder(for: client.id) }
            }
        }
        if !shown.isEmpty {
            VStack(spacing: 1) {
                ForEach(shown) { projectRow($0, group.client) }
                if open && (all ? group.projects.count > SidebarGroup.shortList : shown.count < group.projects.count) {
                    SidebarRow(title: all ? "Show fewer" : "Show all \(group.projects.count)", icon: "lucide-chevron-down", flipped: all, child: true) {
                        if all { full.remove(id) } else { full.insert(id) }
                    }
                }
            }
                .padding(.horizontal, SidebarGrid.margin)
                .padding(.vertical, 6)
        }
    }

    private func projectRow(_ project: KnownProject, _ client: Client?) -> some View {
        let count = store.counts[project.path]
        let base = client.map { $0.usual.isEmpty ? "Global" : "Global and \($0.name)" } ?? "Global"
        var notes: [String] = []
        if let count, count.added(to: client) > 0 { notes.append("On here, on top of \(base): \(count.list(count.addedIDs(to: client)))") }
        if let count, !count.off.isEmpty { notes.append("Off here, though Global has it on: \(count.list(count.off))") }
        return SidebarRow(
            title: project.name, icon: "lucide-folder",
            badge: count?.badge(client), badgeLabel: notes.joined(separator: ". "),
            selected: store.page == .project(project.path), child: true
        ) { store.open(.project(project.path)) }
        .help(([project.displayPath] + notes).joined(separator: "\n"))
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

/// A client's heading: a darker band across the glass. The arrow opens and closes it, the
/// name goes to the client's page.
private struct SidebarBand: View {
    let title: String
    let count: Int
    let open: Bool
    let selected: Bool
    let toggle: () -> Void
    let show: (() -> Void)?
    let add: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                Icon("lucide-chevron-down", size: SidebarGrid.icon)
                    .rotationEffect(.degrees(open ? 0 : -90))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.leading, SidebarGrid.edge)
                    .padding(.trailing, SidebarGrid.gap)
                    .frame(height: 32)
                    .focusRing(radius: 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(open ? "Hide" : "Show") \(title) projects")
            Button(action: show ?? toggle) {
                HStack(spacing: 6) {
                    Text(verbatim: title).font(.body13Medium).lineLimit(1)
                    Spacer(minLength: 4)
                    if !open {
                        Text(verbatim: "\(count)").font(.small).monospacedDigit().foregroundStyle(Theme.textSecondary)
                            .accessibilityLabel("\(count) \(count == 1 ? "project" : "projects")")
                    }
                }
                .frame(height: 32)
                .focusRing(radius: 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            Button(action: add) {
                Icon("lucide-plus", size: 14)
                    .foregroundStyle(hovering ? Theme.text : Theme.textSecondary)
                    // Puts the plus itself, not its box, on the numbers' right edge.
                    .frame(width: 34, height: 32)
                    .focusRing(radius: 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Add a project\(show == nil ? "" : " to \(title)")")
            .accessibilityLabel("Add a project\(show == nil ? "" : " to \(title)")")
        }
        .background(Theme.glassBand)
        .background(selected ? Theme.glassSelected : hovering ? Theme.glassHover : .clear)
        .overlay(alignment: .top) { Hairline() }
        .overlay(alignment: .bottom) { if open { Hairline() } }
        .onHover { hovering = $0 }
    }
}

struct SidebarRow: View {
    let title: String
    let icon: String
    var badge: String?
    var badgeLabel = ""
    /// Turns the icon upside down.
    var flipped = false
    var strong = false
    var selected = false
    /// Belongs to the heading above it.
    var child = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: SidebarGrid.gap) {
                Icon(icon, size: SidebarGrid.icon).rotationEffect(.degrees(flipped ? 180 : 0)).foregroundStyle(selected || strong ? Theme.text : Theme.textSecondary)
                Text(verbatim: title).font(strong || selected ? .body13Medium : .body13).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if let badge {
                    Text(verbatim: badge).font(.small).monospacedDigit()
                        .foregroundStyle(selected ? Theme.text : Theme.textSecondary)
                        .accessibilityLabel(badgeLabel)
                }
            }
            .foregroundStyle(selected || strong ? Theme.text : Theme.textSecondary)
            .padding(.leading, child ? SidebarGrid.indent : 0)
            .padding(.horizontal, SidebarGrid.edge - SidebarGrid.margin)
            .frame(height: 29)
            .background(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(selected ? Theme.glassSelected : hovering ? Theme.glassHover : .clear)
            )
            .focusRing()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
