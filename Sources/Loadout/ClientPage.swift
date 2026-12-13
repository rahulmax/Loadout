import SwiftUI

/// One client: the logins its projects share, what a new project starts with, and the projects.
struct ClientPage: View {
    @ObservedObject var store: AppStore

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 3)

    var body: some View {
        if let client = store.selectedClient {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    head(client)
                    if let error = store.discovery == .failed ? "Couldn’t check which logins work. Make sure the claude command runs, then reload." : nil {
                        Banner(title: error) { EmptyView() }
                    }
                    logins(client)
                    usual(client)
                    projects(client)
                }
                .padding(16)
            }
        }
    }

    private func projectList(_ client: Client) -> [KnownProject] {
        store.groups.first { $0.client?.id == client.id }?.projects ?? []
    }

    private func head(_ client: Client) -> some View {
        let count = projectList(client).count
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: client.name).font(.pageTitle)
            Text(verbatim: count == 0 ? "No projects yet. Add one and it uses these logins."
                : "\(count) \(count == 1 ? "project uses" : "projects share") these logins and usual tools.")
                .font(.body13).foregroundStyle(Theme.textSecondary)
            Spacer()
            Button("Edit client") { store.dialog = .client(client.id) }.buttonStyle(PushButtonStyle())
        }
    }

    // MARK: Logins

    private func logins(_ client: Client) -> some View {
        let shown = store.shownLogins(client)
        let rest = store.loginServices.filter { item in !shown.contains { $0.id == item.id } }
        return VStack(alignment: .leading, spacing: 8) {
            SectionHead(icon: "lucide-key-round", title: "Logins", detail: "Every \(client.name) project uses these, unless you change it there.") {
                if !rest.isEmpty {
                    Menu {
                        ForEach(rest) { item in Button(item.name) { store.askForLogin(item, client: client) } }
                    } label: { Text("Add a login") }
                        .menuStyle(.button)
                        .buttonStyle(PushButtonStyle())
                        .menuIndicator(.hidden)
                        .fixedSize()
                }
            }
            if shown.isEmpty {
                Text("No service here has logins to choose from yet.").font(.body13).foregroundStyle(Theme.textSecondary)
            } else {
                Card {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Hairline() }
                        loginRow(item, client)
                    }
                }
            }
            Text("Gmail, Drive and other Google connectors follow the Claude login you start with, so they can’t change per client.")
                .font(.body13).foregroundStyle(Theme.textSecondary)
        }
    }

    private func loginRow(_ item: ToolItem, _ client: Client) -> some View {
        let login = item.login
        let picked = login.flatMap { client.logins[$0.key] }
        let option = login?.options.first { $0.name == picked }
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Icon(Icon.name(for: item.name, fallback: "lucide-plug"))
                Text(verbatim: item.name).font(.body13Medium).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(width: 210)
            Text(verbatim: picked.map { option?.label ?? store.state.loginLabels[$0]?.label ?? $0 } ?? "No login chosen")
                .foregroundStyle(picked == nil ? Theme.textSecondary : Theme.text)
                .lineLimit(1)
                .frame(width: 210, alignment: .leading)
            status(picked: picked, option: option)
            Spacer(minLength: 8)
            if let option, option.needsSignIn {
                Button("Sign in") { store.signInAgain(item, entry: option.name, client: client.id) }.buttonStyle(PushButtonStyle())
            } else if picked != nil, option == nil, let picked {
                Button("Sign in") { store.signInAgain(item, entry: picked, client: client.id) }.buttonStyle(PushButtonStyle())
            }
            Button(picked == nil ? "Choose" : "Change") { store.popup = .login(item.id) }
                .buttonStyle(LinkButtonStyle())
                .popupAnchor(.login(item.id))
                .accessibilityLabel("Choose the \(item.name) login for \(client.name)")
        }
        .font(.body13)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 42)
    }

    @ViewBuilder private func status(picked: String?, option: LoginChoice.Option?) -> some View {
        if picked == nil {
            Text("Projects use whichever one is on").foregroundStyle(Theme.textSecondary)
        } else if let option, option.signedIn {
            label("lucide-check", "Signed in", Theme.ok)
        } else if option?.expired == true {
            label("lucide-triangle-alert", "Login expired", Theme.warn)
        } else if option == nil || option?.needsSignIn == true {
            label("lucide-log-in", "Not signed in", Theme.textSecondary)
        } else if option?.status?.lowercased().hasPrefix("failed") == true {
            label("lucide-triangle-alert", "Can’t connect", Theme.warn)
        } else {
            label("lucide-log-in", store.discovery == .running ? "Checking…" : "Not checked", Theme.textSecondary)
        }
    }

    private func label(_ icon: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Icon(icon, size: 14)
            Text(verbatim: text)
        }
        .foregroundStyle(color)
    }

    // MARK: Usual tools

    private func usual(_ client: Client) -> some View {
        let items = (store.inventory.items[.claude] ?? []).filter { client.usual.contains($0.id) }
        let skills = store.inventory.skills.filter { client.usual.contains("skill.\($0.key)") }
        return VStack(alignment: .leading, spacing: 8) {
            SectionHead(icon: "lucide-package", title: "Usual tools", detail: "New \(client.name) projects start with these. Projects you already have don’t change.") {
                Button(client.usual.isEmpty ? "Choose tools" : "Change tools") { store.dialog = .usualTools(client.id) }.buttonStyle(PushButtonStyle())
            }
            if items.isEmpty && skills.isEmpty {
                Text("None chosen. New projects start with only what’s on everywhere.").font(.body13).foregroundStyle(Theme.textSecondary)
            } else {
                LazyVGrid(columns: Self.columns, spacing: 2) {
                    ForEach(items) { item in
                        usualRow(item.id, item.name, item.kind == .plugin ? "lucide-puzzle" : "lucide-plug", client)
                    }
                    ForEach(skills) { skill in usualRow("skill.\(skill.key)", skill.key, "lucide-sparkles", client) }
                }
            }
        }
    }

    private func usualRow(_ id: String, _ name: String, _ fallback: String, _ client: Client) -> some View {
        RowFrame(on: true, icon: Icon.name(for: name, fallback: fallback), title: name) {
            LoadoutSwitch(label: name, isOn: true) { _ in store.setUsual(Set(client.usual).subtracting([id]), client: client.id) }
                .help("Take it off the list")
        }
    }

    // MARK: Projects

    private func projects(_ client: Client) -> some View {
        let projects = projectList(client)
        return VStack(alignment: .leading, spacing: 8) {
            SectionHead(icon: "lucide-folder", title: "Projects", detail: projects.isEmpty ? "None yet" : "\(projects.count)") {
                Menu {
                    Button("Choose a folder…") { store.chooseFolder(for: client.id) }
                    Section("Projects without a client") {
                        ForEach(store.recentProjects.filter { store.state.client(of: $0.path) == nil }.prefix(20)) { project in
                            Button(project.name) { store.assign(project.path, to: client) }
                        }
                    }
                } label: { Text("Add project") }
                    .menuStyle(.button)
                    .buttonStyle(PushButtonStyle())
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
            if !projects.isEmpty {
                Card {
                    ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                        if index > 0 { Hairline() }
                        HStack(spacing: 10) {
                            HStack(spacing: 10) {
                                Icon("lucide-folder")
                                Text(verbatim: project.name).font(.body13Medium).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(width: 210)
                            Text(verbatim: store.counts[project.path].map { "\($0) on" } ?? "…")
                                .frame(width: 210, alignment: .leading)
                            Text(verbatim: difference(project, client)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                            Spacer(minLength: 8)
                            Button("Open") { store.open(.project(project.path)) }
                                .buttonStyle(LinkButtonStyle())
                                .accessibilityLabel("Open \(project.name)")
                        }
                        .font(.body13)
                        .padding(.leading, 14)
                        .padding(.trailing, 8)
                        .frame(height: 42)
                        .help(project.displayPath)
                    }
                }
            }
        }
    }

    private func difference(_ project: KnownProject, _ client: Client) -> String {
        let own = store.state.projectLogins[project.path] ?? [:]
        guard !own.isEmpty else {
            return client.logins.isEmpty ? "No \(client.name) logins chosen yet" : "Uses every \(client.name) login"
        }
        let changes = own.map { key, name -> String in
            let item = store.loginServices.first { $0.login?.key == key }
            let label = item?.login?.options.first { $0.name == name }?.label ?? store.state.loginLabels[name]?.label ?? name
            return "\(item?.name ?? store.state.loginLabels[name]?.service ?? "A login") changed to \(label)"
        }
        return changes.sorted().joined(separator: ", ") + " here"
    }
}
