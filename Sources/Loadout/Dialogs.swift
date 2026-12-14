import SwiftUI

struct DialogView: View {
    @ObservedObject var store: AppStore
    let dialog: Dialog

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .contentShape(Rectangle())
                .onTapGesture { if canDismiss { store.dialog = nil } }
                .accessibilityHidden(true)
            content
                .padding(22)
                .frame(width: width)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.floating)
                        .shadow(color: Theme.lift, radius: 1, y: 1)
                        .shadow(color: .black.opacity(0.3), radius: 24, y: 12)
                )
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.borderStrong, lineWidth: 1))
                .accessibilityAddTraits(.isModal)
        }
    }

    /// A sign-in has a process behind it, so only its own Cancel closes it.
    private var canDismiss: Bool {
        if case .waiting = dialog { return false }
        return true
    }

    private var width: CGFloat {
        switch dialog {
        case .usualTools, .globalOff: return 780
        default: return 500
        }
    }

    @ViewBuilder private var content: some View {
        switch dialog {
        case .addLogin(let request): AddLoginDialog(store: store, request: request)
        case .waiting(let request): WaitingDialog(store: store, request: request)
        case .loginFailed(let request, let problem): LoginFailedDialog(store: store, request: request, problem: problem)
        case .addProject(let path): AddProjectDialog(store: store, path: path)
        case .client(let id): ClientDialog(store: store, client: store.state.clients.first { $0.id == id })
        case .usualTools(let id): UsualToolsDialog(store: store, clientID: id)
        case .globalOff: GlobalOffDialog(store: store)
        case .restoreGlobal: RestoreDialog(store: store)
        case .presetName: PresetDialog(store: store)
        }
    }
}

// MARK: - Parts

private struct DialogButtons: View {
    @ObservedObject var store: AppStore
    let confirm: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel") { store.dialog = nil }
                .buttonStyle(PushButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(confirm, action: action)
                .buttonStyle(PushButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(!enabled)
        }
        .padding(.top, 4)
    }
}

private struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(verbatim: text).font(.body13Medium) }
}

private struct DialogField: View {
    let label: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(.body13)
            .focused($focused)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .well(focused: focused)
            .accessibilityLabel(label)
            .onAppear { focused = true }
    }
}

private struct ChoiceBox: View {
    let title: String
    var detail: String?
    let selected: Bool
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 10) {
                RadioDot(selected: selected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.body13Medium).foregroundStyle(Theme.text).lineLimit(1)
                    if let detail { Text(verbatim: detail).font(.small).foregroundStyle(Theme.textSecondary).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: detail == nil ? 36 : 50, alignment: .leading)
            // Raised like a button: it's pressed to choose, not typed into.
            .raisedSurface(selected ? Theme.chip : hovering ? Theme.hover : Theme.raised, radius: 8, line: selected ? Theme.accentLine : Theme.borderStrong)
            .focusRing(radius: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Clients as radio boxes, with a way to pick none.
private struct ClientChoice: View {
    @ObservedObject var store: AppStore
    let none: String
    @Binding var client: String?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 6)], spacing: 6) {
            ForEach(store.state.clients) { item in
                ChoiceBox(title: item.name, selected: client == item.id) { client = item.id }
            }
            ChoiceBox(title: none, selected: client == nil) { client = nil }
        }
    }
}

// MARK: - Logins

private struct AddLoginDialog: View {
    @ObservedObject var store: AppStore
    let request: LoginRequest
    @State private var label: String
    @State private var client: String?

    init(store: AppStore, request: LoginRequest) {
        self.store = store
        self.request = request
        _label = State(initialValue: request.label)
        _client = State(initialValue: request.client)
    }

    /// A client's login reaches further than the project the user is looking at.
    private var reach: String? {
        guard let client, let name = store.state.clients.first(where: { $0.id == client })?.name else { return nil }
        let count = store.groups.first { $0.client?.id == client }?.projects.count ?? 0
        return "Used by every project under \(name) (\(count) now), unless one has a login of its own."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "Add a \(request.service) login").font(.pageTitle)
            if !store.state.clients.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel("Who it’s for")
                    ClientChoice(store: store, none: store.selectedProject.map { "Only \($0.name)" } ?? "No client", client: $client)
                        .onChange(of: client) { old, new in
                            let names = Dictionary(store.state.clients.map { ($0.id, $0.name) }, uniquingKeysWith: { $1 })
                            if label.isEmpty || label == old.flatMap({ names[$0] }) { label = new.flatMap { names[$0] } ?? "" }
                        }
                    if let reach {
                        Text(verbatim: reach).font(.small).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("Name")
                DialogField(label: "Name", text: $label)
                Text(verbatim: "Only you see this. It’s the label next to \(request.service).").font(.small).foregroundStyle(Theme.textSecondary)
            }
            Text(verbatim: "Your browser opens next. Check you’re in the right \(request.service) account before you approve.")
                .font(.body13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            DialogButtons(store: store, confirm: "Sign in with browser", enabled: !label.trimmingCharacters(in: .whitespaces).isEmpty) {
                var next = request
                next.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
                next.client = client
                next.project = client == nil ? store.selectedProject?.path : nil
                next.profile = store.profile(client: client, project: next.project)
                store.startSignIn(next)
            }
        }
    }
}

private struct WaitingDialog: View {
    @ObservedObject var store: AppStore
    let request: LoginRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "Finish signing in to \(request.service)").font(.pageTitle)
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Waiting for your browser").font(.body13Medium)
                    Text("Loadout stays open behind the browser and updates when you’re done.").font(.small).foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .well(radius: 9, line: Theme.border)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { store.cancelSignIn() }.buttonStyle(PushButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Open browser again") { store.openBrowserAgain() }.buttonStyle(PushButtonStyle())
            }
        }
    }
}

private struct LoginFailedDialog: View {
    @ObservedObject var store: AppStore
    let request: LoginRequest
    let problem: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "Couldn’t sign in to \(request.service)").font(.pageTitle)
            Text(verbatim: problem).font(.body13).foregroundStyle(Theme.textSecondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text("Nothing was changed.").font(.body13).foregroundStyle(Theme.textSecondary)
            DialogButtons(store: store, confirm: "Try again") { store.startSignIn(request) }
        }
    }
}

// MARK: - Projects and clients

private struct AddProjectDialog: View {
    @ObservedObject var store: AppStore
    let path: String
    @State private var client: String?
    @State private var start: Start = .nothing
    @State private var source: String?

    private enum Start { case usual, nothing, copy }

    init(store: AppStore, path: String) {
        self.store = store
        self.path = path
        let client = store.addingFor ?? store.state.projectClients[path]
        _client = State(initialValue: client)
        let usual = store.state.clients.first { $0.id == client }?.usual ?? []
        _start = State(initialValue: usual.isEmpty ? .nothing : .usual)
    }

    private var chosen: Client? { store.state.clients.first { $0.id == client } }
    private var others: [KnownProject] { store.groups.flatMap(\.projects).filter { $0.path != path } }
    private var everywhere: String { "the \(store.globalCount) that \(store.globalCount == 1 ? "is" : "are") on everywhere" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "Add \((path as NSString).lastPathComponent)").font(.pageTitle)
                Text(verbatim: (path as NSString).abbreviatingWithTildeInPath).font(.small).foregroundStyle(Theme.textSecondary)
            }
            if !store.state.clients.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel("Client")
                    ClientChoice(store: store, none: "No client", client: $client)
                        .onChange(of: client) { start = chosen?.usual.isEmpty == false ? .usual : start == .usual ? .nothing : start }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("Start with")
                if let chosen, !chosen.usual.isEmpty {
                    ChoiceBox(
                        title: "\(chosen.name) usual tools",
                        detail: "\(chosen.usual.count) \(chosen.usual.count == 1 ? "tool" : "tools"), plus \(everywhere)",
                        selected: start == .usual
                    ) { start = .usual }
                }
                ChoiceBox(title: "Almost nothing", detail: "Only \(everywhere)", selected: start == .nothing) { start = .nothing }
                ChoiceBox(title: "Same as another project", detail: "Turns on what’s on there", selected: start == .copy) {
                    start = .copy
                    if source == nil { source = others.first?.path }
                }
                if start == .copy {
                    Picker("Project", selection: $source) {
                        ForEach(others) { Text(verbatim: $0.name).tag(Optional($0.path)) }
                    }
                    .font(.body13)
                }
            }
            DialogButtons(store: store, confirm: "Add project", enabled: start != .copy || source != nil) {
                store.addProject(path, client: client, start: start == .usual ? .usual : start == .copy ? .copy(source ?? "") : .nothing)
            }
        }
    }
}

private struct ClientDialog: View {
    @ObservedObject var store: AppStore
    let client: Client?
    @State private var name: String
    @State private var removing = false

    init(store: AppStore, client: Client?) {
        self.store = store
        self.client = client
        _name = State(initialValue: client?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(client == nil ? "Add a client" : "Edit client").font(.pageTitle)
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("Name")
                DialogField(label: "Client name", text: $name)
                if client == nil {
                    Text("Use one for your own projects too, like Personal.").font(.small).foregroundStyle(Theme.textSecondary)
                }
            }
            if let client {
                HStack(spacing: 10) {
                    Button(removing ? "Click again to remove" : "Remove client") {
                        if removing { store.deleteClient(client.id) } else { removing = true }
                    }
                    .buttonStyle(PushButtonStyle(kind: .danger))
                    Text("Its projects stay, and so do its logins.").font(.small).foregroundStyle(Theme.textSecondary)
                }
            }
            DialogButtons(store: store, confirm: client == nil ? "Add client" : "Save", enabled: !name.trimmingCharacters(in: .whitespaces).isEmpty) {
                store.saveClient(client?.id, name: name)
            }
        }
    }
}

private struct PresetDialog: View {
    @ObservedObject var store: AppStore
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save a preset").font(.pageTitle)
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("Name")
                DialogField(label: "Preset name", text: $name)
                Text(verbatim: "Saves what’s on in \(store.selectedProject?.name ?? "Global"), so you can apply it elsewhere.").font(.small).foregroundStyle(Theme.textSecondary)
            }
            DialogButtons(store: store, confirm: "Save", enabled: !name.trimmingCharacters(in: .whitespaces).isEmpty) {
                store.savePreset(named: name)
            }
        }
    }
}

// MARK: - Ticking tools

/// Every plugin, MCP and skill as a checklist.
private struct ToolChecklist: View {
    @ObservedObject var store: AppStore
    @Binding var ticked: Set<String>
    @State private var query = ""

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let icon: String
    }

    private var groups: [(String, [Entry])] {
        let items = (store.inventory.items[.claude] ?? []).filter { !$0.dormant || $0.on }
        func entries(_ kind: ToolItem.Kind, _ fallback: String) -> [Entry] {
            items.filter { $0.kind == kind }.map { Entry(id: $0.id, name: $0.name, icon: Icon.name(for: $0.name, fallback: fallback)) }
        }
        let skills = store.inventory.skills.filter { $0.source == .user }
            .map { Entry(id: "skill.\($0.key)", name: $0.key, icon: Icon.name(for: $0.key, fallback: "lucide-sparkles")) }
        let all = [("Plugins", entries(.plugin, "lucide-puzzle")), ("MCPs and connectors", entries(.mcp, "lucide-plug")), ("Skills", skills)]
        let term = query.trimmingCharacters(in: .whitespaces).lowercased()
        return all.map { title, list in (title, term.isEmpty ? list : list.filter { $0.name.lowercased().contains(term) }) }.filter { !$0.1.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DialogField(label: "Filter", text: $query)
                .overlay(alignment: .leading) {
                    if query.isEmpty {
                        Text("Filter").font(.body13).foregroundStyle(Theme.textTertiary).padding(.leading, 10).allowsHitTesting(false)
                    }
                }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(groups, id: \.0) { title, entries in
                        VStack(alignment: .leading, spacing: 4) {
                            FieldLabel(title)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 2) {
                                ForEach(entries) { entry in row(entry) }
                            }
                        }
                    }
                }
                .padding(.bottom, 4)
            }
            .frame(height: 380)
        }
    }

    private func row(_ entry: Entry) -> some View {
        let on = ticked.contains(entry.id)
        return Button { if on { ticked.remove(entry.id) } else { ticked.insert(entry.id) } } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(on ? Theme.accent : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(on ? Theme.accent : Theme.textTertiary, lineWidth: 1.5))
                    .overlay { if on { Icon("lucide-check", size: 12, stroke: 2).foregroundStyle(.white) } }
                    .frame(width: 16, height: 16)
                Icon(entry.icon, size: 14)
                Text(verbatim: entry.name).font(.body13).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Theme.text : Theme.textSecondary)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Theme.rowOn : .clear))
            .focusRing(radius: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

private struct UsualToolsDialog: View {
    @ObservedObject var store: AppStore
    let clientID: String
    @State private var ticked: Set<String>

    init(store: AppStore, clientID: String) {
        self.store = store
        self.clientID = clientID
        _ticked = State(initialValue: Set(store.state.clients.first { $0.id == clientID }?.usual ?? []))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "Usual tools for \(store.state.clients.first { $0.id == clientID }?.name ?? "this client")").font(.pageTitle)
            Text("New projects start with these. Projects you already have don’t change.").font(.body13).foregroundStyle(Theme.textSecondary)
            ToolChecklist(store: store, ticked: $ticked)
            DialogButtons(store: store, confirm: "Save \(ticked.count) \(ticked.count == 1 ? "tool" : "tools")") {
                store.setUsual(ticked, client: clientID)
                store.dialog = nil
            }
        }
    }
}

private struct GlobalOffDialog: View {
    @ObservedObject var store: AppStore
    @State private var ticked: Set<String> = []

    var body: some View {
        let recent = store.recentFolders.count
        let kept = recent == 1 ? "The folder you used Claude in over the last \(AppStore.recentDays) days keeps what it has now."
            : "The \(recent) folders you used Claude in over the last \(AppStore.recentDays) days keep what they have now."
        VStack(alignment: .leading, spacing: 14) {
            Text("Turn almost everything off").font(.pageTitle)
            Text(verbatim: "Tick what should stay on in every project. \(recent == 0 ? "" : kept + " ")Everything else starts off. Your settings are backed up, and you can put them back from the same menu.")
                .font(.body13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            ToolChecklist(store: store, ticked: $ticked)
            if !store.canMigrate {
                Text(store.discovery == .failed ? "Couldn’t list your claude.ai connectors. Check that the claude command works, then reload." : "Checking your claude.ai connectors first…")
                    .font(.body13).foregroundStyle(Theme.warn)
            }
            DialogButtons(store: store, confirm: ticked.isEmpty ? "Turn everything off" : "Keep \(ticked.count), turn the rest off", enabled: store.canMigrate) {
                store.turnOffGlobally(keeping: ticked)
            }
        }
    }
}

private struct RestoreDialog: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Put back what was on before?").font(.pageTitle)
            Text("Plugins, MCPs and skills go back to how they were before you turned almost everything off, globally and in the projects that were changed. Switches you’ve flipped there since are lost.")
                .font(.body13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            DialogButtons(store: store, confirm: "Put it back") { store.restoreGlobal() }
        }
    }
}
