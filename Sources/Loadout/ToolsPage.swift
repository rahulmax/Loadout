import SwiftUI
import AppKit

/// Plugins, MCPs and skills on one screen, three across.
struct ToolsPage: View {
    @ObservedObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 3)
    private var isClaude: Bool { store.tool == .claude }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        if !store.isSearching { banners }
                        section("Plugins", icon: "lucide-puzzle", items: store.items(.plugin))
                        section(isClaude ? "MCPs and connectors" : "MCPs", icon: "lucide-plug", items: store.items(.mcp))
                        if isClaude { skills } else { sharedSkills }
                        if store.tool == .codex { trustBox }
                        if isEmpty { nothingHere }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                }
                .onChange(of: store.cursor) { _, id in
                    if let id { withAnimation(reduceMotion ? nil : Motion.reveal) { scroller.scrollTo(id) } }
                }
            }
        }
    }

    // MARK: Title

    private var title: String {
        if store.isSearching {
            let count = store.matchCount
            return "\(count) \(count == 1 ? "match" : "matches") for “\(store.query.trimmingCharacters(in: .whitespaces))”"
        }
        let place = store.selectedProject?.name ?? "Global"
        return isClaude ? place : "\(place) in \(store.tool.label)"
    }

    private var summary: String {
        if store.isSearching { return "Looks in names and descriptions, across all three groups." }
        let items = store.inventory.items[store.tool] ?? []
        guard isClaude else {
            let plugins = items.filter { $0.kind == .plugin && $0.on }.count
            let servers = items.filter { $0.kind == .mcp && $0.on }.count
            return "\(plugins) \(plugins == 1 ? "plugin" : "plugins") and \(servers) \(servers == 1 ? "MCP" : "MCPs") on."
        }
        let total = store.inventory.onCount
        let tokens = store.inventory.ownSkillTokens
        let cost = tokens > 0 ? " Skills add about \(tokens.formatted()) tokens a session." : ""
        guard store.selectedProject != nil else {
            return "\(total) on in every project. A new project starts with just these.\(cost)"
        }
        let global = store.globalOnHere
        return "\(total) on: \(total - global) for this project, \(global) global.\(cost)"
    }

    private var head: some View {
        PageHead(store: store, title: title, summary: summary) {
            if !store.isSearching {
                Segments(options: ListFilter.allCases.map { ($0, $0.rawValue) }, selection: store.filter) { store.filter = $0 }
            }
        }
    }

    // MARK: Banners

    @ViewBuilder private var banners: some View {
        if store.inventory.needsMigration && isClaude { migrationBanner }
        if let expired = store.expiredLogin {
            let place = store.selectedProject.flatMap { store.state.client(of: $0.path)?.name }.map { "\($0) projects" } ?? "this project"
            let label = expired.label.isEmpty ? "" : "\(expired.label) "
            Banner(title: "Your \(label)\(expired.item.name) login expired. \(expired.item.name) won’t work in \(place) until you sign in again.") {
                Button("Sign in again") {
                    if case .expired(let name)? = expired.item.alert { store.signInAgain(expired.item, entry: name) }
                }
                .buttonStyle(PushButtonStyle())
            }
        }
    }

    private var migrationBanner: some View {
        let waiting: String? = switch store.discovery {
        case .running: "Checking your claude.ai connectors first…"
        case .failed: "Couldn’t list your claude.ai connectors, so switching now could turn some off. Check that the claude command works, then reload."
        case .done: nil
        }
        return Banner(
            icon: "lucide-plug", warn: false, title: "Control servers per project",
            message: waiting ?? "Right now a server that’s off globally can’t be on for one project. After this, servers are off unless you allow them. What’s on stays on, and your settings are backed up."
        ) {
            Button("Switch") { store.migrate() }
                .buttonStyle(PushButtonStyle(kind: .primary))
                .disabled(!store.canMigrate)
        }
    }

    // MARK: Groups

    private func count(_ on: Int, _ shown: Int, _ all: Int) -> String {
        store.isSearching ? "\(shown)" : "\(on) of \(all) on"
    }

    @ViewBuilder private func section(_ title: String, icon: String, items: [ToolItem]) -> some View {
        let kind: ToolItem.Kind = title == "Plugins" ? .plugin : .mcp
        let all = (store.inventory.items[store.tool] ?? []).filter { $0.kind == kind && (!$0.dormant || $0.on || store.showDormant) }
        let hidden = kind == .mcp && !store.isSearching && store.filter != .on ? store.dormantCount : 0
        if !items.isEmpty || hidden > 0 {
            VStack(alignment: .leading, spacing: 8) {
                SectionHead(icon: icon, title: title, detail: count(all.filter(\.on).count, items.count, all.count), tiles: true) {
                    if hidden > 0 {
                        Button(store.showDormant ? "Hide the ones never signed in" : "Show \(hidden) never signed in") {
                            store.showDormant.toggle()
                        }
                        .buttonStyle(LinkButtonStyle())
                    }
                }
                LazyVGrid(columns: Self.columns, spacing: 2) {
                    ForEach(items) { ToolRow(store: store, item: $0).id($0.id) }
                }
            }
        }
    }

    @ViewBuilder private var skills: some View {
        let shown = store.skills
        if !shown.isEmpty {
            let all = store.inventory.skills
            let manual = all.filter { $0.state == .userInvocableOnly }.count
            let detail = count(all.filter { $0.state.loads }.count, shown.count, all.count)
                + (manual > 0 && !store.isSearching ? ", \(manual) manual" : "")
            VStack(alignment: .leading, spacing: 8) {
                SectionHead(icon: "lucide-sparkles", title: "Skills", detail: detail, tiles: true) { EmptyView() }
                LazyVGrid(columns: Self.columns, spacing: 2) {
                    ForEach(shown) { SkillRow(store: store, skill: $0).id("skill.\($0.key)") }
                }
            }
        }
    }

    /// The other tools have no switch per skill, so they get Claude's Auto ones.
    @ViewBuilder private var sharedSkills: some View {
        let shared = store.sharesSkills && store.selectedProject != nil
        let auto = store.skills.filter { $0.state == .on }
        if !store.isSearching || (shared && !auto.isEmpty) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHead(
                    icon: "lucide-sparkles", title: "Skills",
                    detail: shared ? "Same as Claude. Skills set to Auto there load here too."
                        : store.selectedProject == nil ? "Pick a project to share its Claude skills with \(store.tool.label)."
                        : "\(store.tool.label) doesn’t get your Claude skills here yet.",
                    tiles: true
                ) {
                    if shared {
                        Button("Change in Claude") { store.show(.claude) }.buttonStyle(PushButtonStyle())
                    } else if store.selectedProject != nil {
                        Button("Share Auto skills") { store.shareSkills(with: store.tool) }.buttonStyle(PushButtonStyle())
                    }
                }
                if shared {
                    LazyVGrid(columns: Self.columns, spacing: 2) {
                        ForEach(auto) { skill in
                            RowFrame(on: true, icon: Icon.name(for: skill.key, fallback: "lucide-sparkles"), title: skill.key) {
                                HStack(spacing: 5) {
                                    Icon("lucide-lock", size: 12)
                                    Text("On")
                                }
                                .font(.small)
                                .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var trustBox: some View {
        let blocked = (store.inventory.items[.codex] ?? []).contains { $0.controls.contains { $0.lock?.fix == .trustCodex } }
        if blocked, !store.isSearching, let project = store.selectedProject {
            Banner(
                icon: "lucide-lock", title: "Codex doesn’t trust \(project.name), so it ignores these choices",
                message: "Trusting it lets Codex read this folder’s own settings."
            ) {
                Button("Trust \(project.name)") { store.trustCodex() }.buttonStyle(PushButtonStyle())
            }
        }
    }

    private var isEmpty: Bool {
        store.items(.plugin).isEmpty && store.items(.mcp).isEmpty && (!isClaude || store.skills.isEmpty)
    }

    private var nothingHere: some View {
        VStack(spacing: 6) {
            Icon(store.isSearching ? "lucide-search" : "lucide-blocks", size: 24, stroke: 1.5)
                .foregroundStyle(Theme.textTertiary)
                .padding(.bottom, 6)
            Text(store.isSearching ? "Nothing matches" : store.filter == .on ? "Nothing is on" : "Nothing here yet").font(.sectionTitle)
            Text(store.isSearching ? "Try a shorter word, or part of a name." : store.filter == .on ? "Choose All to turn something on." : "Plugins, MCPs and skills show up here once they’re installed.")
                .font(.body13).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
    }
}

/// The title line, with what the page can do on the right.
struct PageHead<Trailing: View>: View {
    @ObservedObject var store: AppStore
    let title: String
    let summary: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: title).font(.pageTitle).lineLimit(1).layoutPriority(1)
            Text(verbatim: summary).font(.body13).foregroundStyle(Theme.textSecondary).lineLimit(1).help(summary)
            Spacer(minLength: 12)
            trailing.fixedSize()
        }
        .frame(height: 30)
    }
}

struct SectionHead<Trailing: View>: View {
    let icon: String
    let title: String
    let detail: String
    /// Sits over a grid of rows, so the icon lines up with their tiles and the title with their names.
    var tiles = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: tiles ? 9 : 8) {
            Icon(icon, stroke: 1.5).foregroundStyle(Theme.textSecondary).frame(width: tiles ? 26 : 16)
            Text(verbatim: title).font(.sectionTitle)
            Text(verbatim: detail).font(.body13).foregroundStyle(Theme.textSecondary).lineLimit(1)
            Spacer(minLength: 12)
            trailing
        }
        .padding(.leading, tiles ? 5 : 0)
        .frame(minHeight: 22)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Rows

struct RowFrame<Trailing: View>: View {
    let on: Bool
    let icon: String
    let title: String
    var detail: String?
    var focused = false
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            IconTile(icon: icon, on: on)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title)
                    .font(on ? .body13Medium : .body13)
                    .foregroundStyle(on ? Theme.text : Theme.textSecondary)
                    .lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail).font(.small).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        // The tile sits 5 in from every side, so the row's corner is the tile's plus 5.
        .padding(.leading, 5)
        .padding(.trailing, 8)
        .frame(height: detail == nil ? 36 : 48)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(on ? Theme.rowOn : hovering ? Theme.raised : .clear)
        )
        .overlay {
            if focused { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.focus, lineWidth: 2) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

struct ToolRow: View {
    @ObservedObject var store: AppStore
    let item: ToolItem

    private var canPickLogin: Bool { store.selectedProject != nil && item.login?.options.contains { $0.kind == .account } == true }

    var body: some View {
        RowFrame(
            on: item.on,
            icon: Icon.name(for: item.name, fallback: item.kind == .plugin ? "lucide-puzzle" : "lucide-plug"),
            title: item.name,
            detail: store.isSearching ? item.detail : nil,
            focused: store.cursor == item.id
        ) {
            tag
            if let lock = item.lock {
                HStack(spacing: 5) {
                    Icon("lucide-lock", size: 12)
                    Text(item.on ? "On" : "Off")
                }
                .font(.small)
                .foregroundStyle(Theme.textSecondary)
                .help(lock.reason)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.name), \(item.on ? "on" : "off"). \(lock.reason)")
            } else {
                LoadoutSwitch(label: item.name, isOn: item.on) { store.set(item, on: $0) }
                    .help(item.partly ? "Some of these are on" : item.on ? "Turn off" : "Turn on")
            }
        }
        .help(item.detail)
        .contextMenu { menu }
    }

    @ViewBuilder private var tag: some View {
        if let alert = item.alert, store.tool == .claude, item.on || item.login?.options.count == 1 || item.login == nil || canPickLogin {
            alertTag(alert)
        } else if canPickLogin, let login = item.login, item.on || login.options.count > 1 {
            Button { store.popup = .login(item.id) } label: { Tag(text: login.chip, kind: .login, chevron: true) }
                .buttonStyle(.plain)
                .popupAnchor(.login(item.id))
                .help("Choose which \(item.name) login \(store.selectedProject?.name ?? "this project") uses")
                .accessibilityLabel("\(item.name) login: \(login.chip)")
        } else if item.on, store.isGlobal(item.id) {
            Tag(text: "Global").help("On in every project")
        } else if !item.on, store.isGlobal(item.id), item.setHere || item.lock != nil {
            OffHereTag(canFollow: item.setHere && item.lock == nil, reason: item.lock?.reason) { store.reset(item) }
        } else if item.on, let login = item.login, login.isFixed {
            Tag(text: "Claude login").help("This connector uses the Claude account you start Claude Code with")
        }
    }

    @ViewBuilder private func alertTag(_ alert: ItemAlert) -> some View {
        switch alert {
        case .signIn(let name), .expired(let name):
            Button {
                if canPickLogin && (item.login?.options.count ?? 0) > 1 { store.popup = .login(item.id) } else { store.signInAgain(item, entry: name) }
            } label: { Tag(text: alert.label, kind: .warn) }
                .buttonStyle(.plain)
                .popupAnchor(.login(item.id))
                .help("Sign in to \(item.name) in your browser")
        case .failed(let reason):
            Tag(text: alert.label, kind: .warn).help(reason)
        case .blocked:
            Button { store.set(item, on: true) } label: { Tag(text: alert.label, kind: .warn) }
                .buttonStyle(.plain)
                .help("The plugin is on, but its MCP isn’t allowed. Click to allow it.")
        }
    }

    @ViewBuilder private var menu: some View {
        if item.lock == nil { Button(item.on ? "Turn off" : "Turn on") { store.set(item, on: !item.on) } }
        if item.setHere, store.selectedProject != nil { Button("Follow Global") { store.reset(item) } }
        if store.tool == .claude, store.loginServices.contains(where: { $0.id == item.id }), let project = store.selectedProject {
            Divider()
            if canPickLogin { Button("Choose a login…") { store.popup = .login(item.id) } }
            Button("Add a \(item.name) login…") { store.askForLogin(item, project: project.path) }
        }
    }
}

struct SkillRow: View {
    @ObservedObject var store: AppStore
    let skill: SkillItem

    private var id: String { "skill.\(skill.key)" }

    var body: some View {
        RowFrame(
            on: skill.state != .off,
            icon: Icon.name(for: skill.key, fallback: "lucide-sparkles"),
            title: skill.key,
            detail: store.isSearching ? skill.detail : nil,
            focused: store.cursor == id
        ) {
            if skill.state.loads, store.isGlobal(id) { Tag(text: "Global").help("On in every project") }
            if !skill.state.loads, store.isGlobal(id), skill.setHere {
                OffHereTag(canFollow: skill.setHere, reason: nil) { store.resetSkill(skill) }
            }
            SkillSegments(skill: skill) { store.setSkill(skill, to: $0) }
        }
        .help("\(skill.key)\n\(skill.detail)")
        .contextMenu {
            ForEach(SkillOverride.allCases) { state in
                Toggle(state.label, isOn: Binding(get: { skill.state == state }, set: { _ in store.setSkill(skill, to: state) }))
                    .disabled(skill.lock == .author && (state == .on || state == .nameOnly))
            }
            Divider()
            if skill.setHere, store.selectedProject != nil { Button("Follow Global") { store.resetSkill(skill) } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([skill.folder]) }
        }
    }
}

struct SkillSegments: View {
    let skill: SkillItem
    let pick: (SkillOverride) -> Void

    private var states: [SkillOverride] { [skill.state == .nameOnly ? .nameOnly : .on, .userInvocableOnly, .off] }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(states) { state in
                let selected = skill.state == state
                let blocked = skill.lock == .author && state.loads
                Button { if !blocked { pick(state) } } label: {
                    Text(state.label)
                        .strikethrough(blocked)
                        .font(selected ? .smallMedium : .small)
                        .foregroundStyle(selected ? Theme.text : blocked ? Theme.textTertiary : Theme.textSecondary)
                        .padding(.horizontal, 5)
                        .frame(height: 22)
                        .background { if selected { Color.clear.raisedSurface(Theme.chip, radius: 11, lifted: false) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Not `.disabled`: that fades it past reading.
                .help(blocked ? "This skill’s author made it Manual only." : state.explanation)
                .accessibilityLabel("\(skill.key): \(state.label)\(blocked ? ", not available" : "")")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .well(radius: 13)
        .fixedSize()
    }
}

// MARK: - Login popup

/// Which login a service uses, for the open project or for a client.
struct LoginPopup: View {
    @ObservedObject var store: AppStore
    let item: ToolItem

    private var client: Client? { store.selectedClient }
    private var projectClient: Client? { store.selectedProject.flatMap { store.state.client(of: $0.path) } }

    private var current: String? {
        guard let key = item.login?.key else { return nil }
        return client.map { $0.logins[key] } ?? item.login?.current
    }

    private var fromClient: String? { item.login.flatMap { projectClient?.logins[$0.key] } }

    private func note(_ option: LoginChoice.Option) -> (String, Bool) {
        if option.expired { return ("Sign-in expired", true) }
        if option.needsSignIn { return ("Not signed in", true) }
        if option.name == fromClient, let projectClient { return ("Comes from the \(projectClient.name) client", false) }
        if option.kind == .connector { return ("The Claude account you start with", false) }
        let count = store.usage(of: option.name, key: item.login?.key ?? "")
        return (count == 0 ? "Not used by a project yet" : count == 1 ? "Used by 1 project" : "Used by \(count) projects", false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "\(item.name) login for \(client?.name ?? store.selectedProject?.name ?? "this project")")
                .font(.sectionTitle)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            ForEach(item.login?.options ?? []) { option in
                LoginOptionRow(title: option.label, note: note(option), selected: option.name == current) {
                    if let client { store.setClientLogin(option, for: item, client: client) } else { store.pickLogin(option, for: item) }
                    store.popup = nil
                } trailing: {
                    if option.needsSignIn || option.expired {
                        Button(option.expired ? "Sign in again" : "Sign in") {
                            store.popup = nil
                            store.signInAgain(item, entry: option.name, client: client?.id)
                        }
                        .buttonStyle(PushButtonStyle())
                    }
                }
            }
            Hairline().padding(.vertical, 4)
            if client == nil, item.login?.pickedHere == true {
                plainRow(icon: "lucide-undo-2", projectClient.map { "Use the \($0.name) login" } ?? "Stop choosing here") {
                    store.pickLogin(nil, for: item)
                }
            }
            if let client, current != nil {
                plainRow(icon: "lucide-x", "No \(item.name) login for \(client.name)") { store.setClientLogin(nil, for: item, client: client) }
            }
            plainRow(icon: "lucide-plus", "Add a \(item.name) login") {
                store.askForLogin(item, client: client, project: store.selectedProject?.path)
            }
        }
        .padding(6)
        .frame(width: 320)
    }

    private func plainRow(icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            store.popup = nil
            action()
        } label: {
            HStack(spacing: 10) {
                Icon(icon, size: 15)
                Text(verbatim: title).font(.body13Medium)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct LoginOptionRow<Trailing: View>: View {
    let title: String
    let note: (String, Bool)
    let selected: Bool
    let pick: () -> Void
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: pick) {
                HStack(spacing: 10) {
                    RadioDot(selected: selected)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: title).font(.body13Medium).foregroundStyle(Theme.text)
                        Text(verbatim: note.0).font(.small).foregroundStyle(note.1 ? Theme.warn : Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            trailing
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .fill(selected ? Theme.rowOn : hovering ? Theme.hover : .clear)
        )
        .onHover { hovering = $0 }
    }
}

/// Global has it on and this project turns it off. Clicking goes back to Global.
private struct OffHereTag: View {
    let canFollow: Bool
    let reason: String?
    let follow: () -> Void

    var body: some View {
        if canFollow {
            Button(action: follow) { Tag(text: "Off here") }
                .buttonStyle(PressableButtonStyle())
                .help("On in Global, off in this project. Click to follow Global again.")
                .accessibilityLabel("Off here. Follow Global")
        } else {
            Tag(text: "Off here").help(["On in Global, off in this project.", reason].compactMap { $0 }.joined(separator: " "))
        }
    }
}
