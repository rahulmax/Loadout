import SwiftUI
import AppKit

/// What the sidebar has selected.
enum Page: Hashable {
    case global
    case client(String)
    case project(String)

    var scope: Scope {
        if case .project(let path) = self { return .project(path) }
        return .allProjects
    }
}

/// What the main area shows for Global or a project. Only Claude has the last two.
enum Tab: String, CaseIterable {
    case tools = "Tools", settings = "Settings", instructions = "CLAUDE.md"
}

/// Text being edited. The store keeps it, so closing the panel or looking at another
/// page doesn't lose it.
struct Draft: Equatable {
    /// The section it belongs to, or nil for the whole file.
    let section: InstructionDocument.Section?
    /// What the text was when editing started. Nil when the file didn't exist.
    let original: String?
    var text: String
}

enum ListFilter: String, CaseIterable {
    case all = "All", on = "On", off = "Off"
}

/// Signing in to one service, for a client or for one project.
struct LoginRequest: Hashable {
    let item: ToolItem
    var label: String
    var client: String?
    /// Set when only this project should use the login.
    var project: String?
    /// The entry to sign in again. Nil adds a new one.
    var entry: String?
    /// The Claude login folder it's saved in. Empty is the standard one.
    var profile: String = ""

    var service: String { item.name }
    var ref: ClaudeServerRef? {
        if case .claudeServer(let ref)? = item.controls.first?.target { return ref }
        return nil
    }
}

/// A small panel hanging off a control.
enum Popup: Hashable {
    /// Which login a service uses, by row id.
    case login(String)
    case port(Int)
}

enum Dialog: Hashable {
    case addLogin(LoginRequest)
    case waiting(LoginRequest)
    case loginFailed(LoginRequest, String)
    case addProject(String)
    case client(String?)
    case usualTools(String)
    case globalOff
    case restoreGlobal
    case presetName
}

/// How a project added in Loadout starts.
enum StartWith: Hashable {
    case usual
    case nothing
    case copy(String)
}

struct SidebarGroup: Identifiable {
    var id: String { client?.id ?? "none" }
    let client: Client?
    /// Most recently used first.
    let projects: [KnownProject]

    static let shortList = 10

    init(client: Client?, projects: [KnownProject]) {
        self.client = client
        self.projects = projects.sorted { a, b in
            let (first, second) = (a.lastUsed ?? .distantPast, b.lastUsed ?? .distantPast)
            return first == second ? a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending : first > second
        }
    }

    /// The rows to list. The project you're in is always one of them.
    func shown(open: Bool, all: Bool, selected: String?) -> [KnownProject] {
        if open && all { return projects }
        let first = open ? projects.prefix(Self.shortList) : []
        return first + projects.dropFirst(first.count).filter { $0.path == selected }
    }
}

/// What's on in a project.
struct ProjectCount: Equatable {
    let total: Int
    /// What Global doesn't already turn on, as row ids.
    let own: Set<String>
    /// What Global turns on and this project turns off itself. Something its Claude login
    /// doesn't have isn't a choice, so it isn't here.
    let off: Set<String>
    /// Row id → name, for the rows in either.
    let names: [String: String]

    init(_ inventory: Inventory, global: Set<String>) {
        let chosen = Set((inventory.items[.claude] ?? []).filter(\.setHere).map(\.id))
            .union(inventory.skills.filter(\.setHere).map { "skill.\($0.key)" })
        // A project can't turn Chrome on, so where it's on that's its Claude login, not a choice.
        let chrome = "claude.builtin.\(ClaudeBuiltin.chrome.rawValue)"
        let own = inventory.loadedIDs.subtracting(global).subtracting([chrome])
        let off = global.subtracting(inventory.loadedIDs).intersection(chosen)
        var names: [String: String] = [:]
        for item in inventory.items[.claude] ?? [] { names[item.id] = item.name }
        for skill in inventory.skills { names["skill.\(skill.key)"] = skill.key }
        total = inventory.onCount
        self.own = own
        self.off = off
        self.names = names.filter { own.contains($0.key) || off.contains($0.key) }
    }

    /// What it has beyond Global and its client's usual tools.
    func addedIDs(to client: Client?) -> Set<String> { own.subtracting(client?.usual ?? []) }
    func added(to client: Client?) -> Int { addedIDs(to: client).count }

    /// "+2 −1", or nil when it's just Global.
    func badge(_ client: Client?) -> String? {
        let parts = [added(to: client) > 0 ? "+\(added(to: client))" : nil, off.isEmpty ? nil : "−\(off.count)"].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    func list(_ ids: Set<String>) -> String {
        ids.map { names[$0] ?? $0 }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: ", ")
    }
}

struct MenuBarInfo: Equatable {
    var name = "Global"
    var count = 0
    var needsAttention = false
}

/// Holds what the panel shows. On/off choices are never kept here: every reload reads
/// them back from each tool's own files, so an edit made elsewhere shows up as it is.
@MainActor
final class AppStore: ObservableObject {
    enum Discovery: Equatable {
        case running, done, failed
    }

    struct Note: Equatable {
        enum Kind { case done, working, plain }
        let id = UUID()
        var text: String
        var kind = Kind.done
    }

    private struct UndoEntry {
        let change: ConfigWriter.Change
        let stateBefore: AppState
        let stateAfter: AppState
        let message: String
    }

    @Published private(set) var page: Page = .global
    @Published private(set) var inventory = Inventory()
    /// Real projects, for the sidebar.
    @Published private(set) var projects: [KnownProject] = []
    /// Every folder the tools have opened, so a running server still finds its group.
    @Published private(set) var allFolders: [String] = []
    /// Folders Claude Code was used in over the last 30 days, projects or not.
    @Published private(set) var recentFolders: [String] = []
    @Published private(set) var counts: [String: ProjectCount] = [:]
    @Published private(set) var globalCount = 0
    @Published private(set) var menuBar = MenuBarInfo()
    /// True for two seconds after a change, so the menu bar can point it out.
    @Published private(set) var justChanged = false
    @Published private(set) var note: Note?
    @Published private(set) var discovery: Discovery = .running
    @Published private(set) var canUndo = false
    /// Said until the next change goes through, since reading the files again clears errors.
    private var damage: String?
    @Published private(set) var addonInstalled = false
    @Published private(set) var addonBusy = false
    @Published var dialog: Dialog? {
        didSet { if dialog != nil { popup = nil } }
    }
    @Published var popup: Popup?
    /// The row the arrow keys are on.
    @Published var cursor: String?
    @Published var lastError: String?
    @Published var tool: Harness = .claude
    @Published var query = "" {
        didSet { if query != oldValue { cursor = nil } }
    }
    @Published var filter: ListFilter = .all
    @Published var showDormant = false
    /// Keeps the panel open, and lets it be moved and resized. The panel follows this.
    @Published var pinned = false
    @Published private(set) var tab: Tab = .tools
    /// Which of a project's two settings files the Settings page changes.
    @Published var projectLayer: SettingsLayer = .local
    @Published private(set) var settingsFiles = SettingsFiles()
    @Published private(set) var instructionFiles: [InstructionFile] = []
    @Published var openInstructions: String?
    @Published private(set) var drafts: [String: Draft] = [:]
    /// Shows the folder picker. The panel sets this, so the picker opens on top of it.
    var pickFolder: ((@escaping (URL) -> Void) -> Void)?

    let paths: Paths
    private let writer: ConfigWriter
    private let engine: Engine
    private var undoStack: [UndoEntry] = []
    private var lastDiscovery: Date?
    let readOnly: Bool
    private var catalogLoading = false
    private var catalogStale = false
    private var countTask: Task<Void, Never>?
    /// Row ids and skill keys that are on in every project.
    private var globalOn: Set<String> = []
    /// Fixed while a page is open, so a row never jumps away from the click that changed it.
    private var order: [String: Int] = [:]
    private var signIn: SignIn?
    private lazy var reloader = SessionReloader(paths: paths, state: { [weak self] in self?.engine.state ?? AppState() }) { [weak self] in
        self?.show($0)
    }
    private var changeMessage = ""
    private var sessionFolder: String?
    private var menuBarStamp = ""
    private var followTask: Task<Void, Never>?

    private static let projectCap = 200
    /// `claude mcp list` health-checks every server, so it isn't run on every open.
    private static let discoveryInterval: TimeInterval = 300
    static let recentDays = 30

    init(readOnly: Bool = false, home: URL? = nil, initialScope: Scope? = nil) {
        self.readOnly = readOnly
        paths = Paths(home: home ?? Self.defaultHome)
        writer = ConfigWriter(readOnly: readOnly)
        let loaded = AppState.load(paths)
        engine = Engine(paths: paths, state: loaded.state, writer: writer)
        damage = loaded.problem
        if !readOnly { cleanUpOldVersions() }
        if let initialScope {
            page = initialScope.projectPath.map(Page.project) ?? .global
        } else if let saved = engine.state.selectedProject, FileManager.default.fileExists(atPath: saved) {
            page = .project(saved)
        }
        reload()
        fixOrder()
        refreshConnectors()
    }

    /// Debug builds can point the store at a fixture folder with `LOADOUT_HOME`.
    nonisolated static var defaultHome: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["LOADOUT_HOME"] {
            return URL(fileURLWithPath: path)
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private func cleanUpOldVersions() {
        do {
            try engine.restoreParkedServers()
        } catch {
            lastError = "Could not tidy older Loadout settings: \(error.localizedDescription)"
        }
        _ = writer.finishChange()
    }

    // MARK: Reading

    var state: AppState { engine.state }
    var scope: Scope { page.scope }

    var selectedProject: KnownProject? {
        guard let path = scope.projectPath else { return nil }
        return project(path)
    }

    func project(_ path: String) -> KnownProject {
        projects.first { $0.path == path } ?? KnownProject(path: path, lastUsed: nil)
    }

    var selectedClient: Client? {
        guard case .client(let id) = page else { return nil }
        return engine.state.clients.first { $0.id == id }
    }

    var managedHarnesses: [Harness] {
        Harness.allCases.filter { engine.state.manages($0, paths: paths) }
    }

    /// The tools worth offering: installed, or already turned on.
    var availableHarnesses: [Harness] {
        Harness.allCases.filter { engine.state.isInstalled($0, paths: paths) || managedHarnesses.contains($0) }
    }

    func reload() {
        // The `loadout` command saves state too, and the next save here mustn't undo it.
        engine.state.refresh(paths)
        do {
            let loader = InventoryLoader(paths: paths, state: engine.state)
            if let client = selectedClient {
                // Its logins live wherever its projects are opened.
                let folder = profilePaths(profile(client: client.id, project: nil))
                inventory = try InventoryLoader(paths: folder, state: engine.state).load(scope: .allProjects, counts: false)
            } else {
                inventory = try loader.load(scope: scope, counts: false)
            }
            let global = page == .global ? inventory : try loader.load(scope: .allProjects, counts: false)
            globalOn = global.loadedIDs
            globalCount = global.onCount
            if let path = scope.projectPath { counts[path] = ProjectCount(inventory, global: globalOn) }
            lastError = damage
        } catch {
            lastError = "Could not read settings: \(error.localizedDescription)"
        }
        addonInstalled = ReloadAddon.isInstalled(paths)
        loadTab()
        loadProjects()
        refreshMenuBar()
    }

    /// A snapshot run opens a store per picture, and nothing changes between them.
    private static var snapshotCounts: [String: ProjectCount] = [:]

    /// The list touches every folder in the tools' history, any of which can be slow or
    /// protected, so it never runs on the main thread. Snapshots stay synchronous.
    private func loadProjects() {
        if readOnly {
            applyCatalog(ProjectCatalog.load(paths, state: engine.state))
            let loader = InventoryLoader(paths: paths, state: engine.state)
            for project in groups.flatMap(\.projects) where counts[project.path] == nil && Self.snapshotCounts[project.path] == nil {
                Self.snapshotCounts[project.path] = (try? loader.load(scope: .project(project.path), counts: false)).map { ProjectCount($0, global: globalOn) }
            }
            counts.merge(Self.snapshotCounts) { own, _ in own }
            return
        }
        guard !catalogLoading else {
            catalogStale = true
            return
        }
        catalogLoading = true
        let paths = paths
        let state = engine.state
        Task.detached(priority: .userInitiated) {
            let moves = ProjectCatalog.moves(paths, state: state)
            var moved = state
            moved.follow(moves)
            let found = ProjectCatalog.load(paths, state: moved)
            await MainActor.run { self.finishLoadingProjects(found, moves: moves) }
        }
    }

    private func applyCatalog(_ found: [KnownProject]) {
        projects = Array(found.filter(\.isProject).prefix(Self.projectCap))
        allFolders = found.map(\.path)
        recentFolders = found.filter(isRecent).map(\.path)
    }

    private func finishLoadingProjects(_ found: [KnownProject], moves: [String: String]) {
        tidyPaths(listed: found.map(\.path), moves: moves)
        applyCatalog(found)
        catalogLoading = false
        if catalogStale {
            catalogStale = false
            loadProjects()
            return
        }
        loadCounts()
    }

    /// Choices follow a folder that was moved, then the spelling the tools' history uses.
    private func tidyPaths(listed: [String], moves: [String: String]) {
        let before = engine.state
        engine.state.follow(moves)
        engine.state.matchSpelling(to: listed)
        guard engine.state.choicesDiffer(from: before) || engine.state.hiddenProjects != before.hiddenProjects
            || engine.state.selectedProject != before.selectedProject else { return }
        saveState()
        if case .project(let path) = page, path == before.selectedProject, let now = engine.state.selectedProject, now != path { page = .project(now) }
    }

    private func loadCounts() {
        countTask?.cancel()
        let loader = InventoryLoader(paths: paths, state: engine.state)
        let wanted = groups.flatMap(\.projects).map(\.path)
        let global = globalOn
        countTask = Task.detached(priority: .utility) {
            var result: [String: ProjectCount] = [:]
            for path in wanted {
                if Task.isCancelled { return }
                result[path] = (try? loader.load(scope: .project(path), counts: false)).map { ProjectCount($0, global: global) }
            }
            let done = result
            await MainActor.run { if !Task.isCancelled { self.counts.merge(done) { _, new in new } } }
        }
    }

    // MARK: The sidebar

    private func isRecent(_ project: KnownProject) -> Bool {
        project.lastUsed.map { $0 > Date().addingTimeInterval(-Double(Self.recentDays) * 86_400) } ?? false
    }

    var recentProjects: [KnownProject] { projects.filter(isRecent) }

    /// Each client with its projects, then recent projects without one.
    var groups: [SidebarGroup] {
        var listed = projects
        for path in [scope.projectPath].compactMap({ $0 }) + Array(engine.state.projectClients.keys).sorted()
        where !listed.contains(where: { $0.path == path }) && FileManager.default.fileExists(atPath: path) {
            listed.append(KnownProject(path: path, lastUsed: nil))
        }
        let byClient = Dictionary(grouping: listed) { engine.state.client(of: $0.path)?.id }
        var result = engine.state.clients.map { SidebarGroup(client: $0, projects: byClient[$0.id] ?? []) }
        let rest = (byClient[nil] ?? []).filter { project in
            project.path == scope.projectPath
                || (!engine.state.hiddenProjects.contains(project.path)
                    && (isRecent(project) || engine.state.extraProjects.contains(project.path)))
        }
        if !rest.isEmpty { result.append(SidebarGroup(client: nil, projects: rest)) }
        return result
    }

    // MARK: The list

    func isGlobal(_ id: String) -> Bool { scope != .allProjects && globalOn.contains(id) }

    /// What's on comes first, as of when the page opened.
    private func fixOrder() {
        order = [:]
        let items = (inventory.items[tool] ?? []).sorted { $0.on && !$1.on }.map(\.id)
        let skills = inventory.skills.sorted { $0.state.rank < $1.state.rank }.map { "skill.\($0.key)" }
        for (index, id) in (items + skills).enumerated() { order[id] = index }
    }

    private func matches(_ name: String, _ detail: String) -> Bool {
        let words = query.lowercased().split(separator: " ")
        let text = "\(name) \(detail)".lowercased()
        return words.allSatisfy { text.contains($0) }
    }

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    func items(_ kind: ToolItem.Kind) -> [ToolItem] {
        (inventory.items[tool] ?? []).filter { item in
            guard item.kind == kind else { return false }
            if isSearching { return matches(item.name, item.detail) }
            if item.dormant && !item.on && !showDormant { return false }
            return filter == .all || (filter == .on) == item.on
        }
        .sorted { (order[$0.id] ?? .max, $0.name.lowercased()) < (order[$1.id] ?? .max, $1.name.lowercased()) }
    }

    var skills: [SkillItem] {
        inventory.skills.filter { skill in
            if isSearching { return matches(skill.key, skill.detail) }
            return filter == .all || (filter == .on) == (skill.state != .off)
        }
        .sorted { (order["skill.\($0.key)"] ?? .max, $0.key) < (order["skill.\($1.key)"] ?? .max, $1.key) }
    }

    var matchCount: Int { items(.plugin).count + items(.mcp).count + (tool == .claude ? skills.count : 0) }

    /// How many of the rows that are on here are on in every project.
    var globalOnHere: Int {
        inventory.loadedIDs.intersection(globalOn).count
    }

    var dormantCount: Int { (inventory.items[tool] ?? []).filter { $0.dormant && !$0.on }.count }

    var totalRows: Int { (inventory.items[tool] ?? []).count + (tool == .claude ? inventory.skills.count : 0) }

    /// The first login that stopped working and is needed here.
    var expiredLogin: (item: ToolItem, label: String)? {
        guard scope != .allProjects, tool == .claude else { return nil }
        for item in inventory.items[.claude] ?? [] {
            guard case .expired(let name)? = item.alert, item.controls.contains(where: { $0.liveNames.contains(name) }) else { continue }
            let label = item.login?.options.first { $0.name == name }?.label ?? ""
            return (item, label == "Main" || label == "Claude login" ? "" : label)
        }
        return nil
    }

    // MARK: Keyboard

    /// Rows as they're laid out, three across, so the arrows follow what's on screen.
    private var rows: [[String]] {
        [items(.plugin).map(\.id), items(.mcp).map(\.id), tool == .claude ? skills.map { "skill.\($0.key)" } : []]
            .flatMap { group in stride(from: 0, to: group.count, by: 3).map { Array(group[$0..<min($0 + 3, group.count)]) } }
    }

    enum Direction { case up, down, left, right }

    /// False when there's nowhere to go: up from the first row leaves the list.
    @discardableResult
    func move(_ direction: Direction) -> Bool {
        let rows = rows
        guard let current = cursor, let row = rows.firstIndex(where: { $0.contains(current) }),
              let column = rows[row].firstIndex(of: current) else {
            cursor = direction == .down ? rows.first?.first : nil
            return cursor != nil
        }
        switch direction {
        case .left: if column > 0 { cursor = rows[row][column - 1] }
        case .right: if column + 1 < rows[row].count { cursor = rows[row][column + 1] }
        case .down: if row + 1 < rows.count { cursor = rows[row + 1][min(column, rows[row + 1].count - 1)] }
        case .up:
            guard row > 0 else {
                cursor = nil
                return false
            }
            cursor = rows[row - 1][min(column, rows[row - 1].count - 1)]
        }
        return true
    }

    /// Space on the row the arrows are on.
    func toggleCursor() {
        guard let cursor else { return }
        if let item = item(cursor) {
            if item.lock == nil { set(item, on: !item.on) }
        } else if let skill = inventory.skills.first(where: { "skill.\($0.key)" == cursor }) {
            setSkill(skill, to: skill.state == .off ? (skill.lock == .author ? .userInvocableOnly : .on) : .off)
        }
    }

    // MARK: Opening

    /// Runs when the panel opens, so edits made elsewhere are never stale on screen.
    func panelOpened() {
        reload()
        fixOrder()
        if let last = lastDiscovery, Date().timeIntervalSince(last) > Self.discoveryInterval {
            refreshConnectors()
        }
    }

    func refreshConnectors() {
        guard discovery != .running || lastDiscovery == nil else { return }
        discovery = .running
        lastDiscovery = Date()
        let all = paths.allProfilePaths
        Task.detached(priority: .utility) {
            var found: [(profile: String?, connectors: [ParsedMcpEntry]?, servers: [ParsedMcpEntry])] = []
            await withTaskGroup(of: (String?, [ParsedMcpEntry]?, [ParsedMcpEntry]).self) { group in
                for paths in all {
                    group.addTask { (paths.profile?.id, discoverConnectors(paths), discoverServerStatus(paths)) }
                }
                for await result in group { found.append(result) }
            }
            let results = found
            await MainActor.run {
                for result in results where result.profile != nil {
                    self.record(result.connectors ?? [], result.servers, profile: result.profile)
                }
                let standard = results.first { $0.profile == nil }
                self.finishDiscovery(standard?.connectors, servers: standard?.servers ?? [])
            }
        }
    }

    private func record(_ connectors: [ParsedMcpEntry], _ servers: [ParsedMcpEntry], profile: String?) {
        for entry in connectors { engine.state.connectors[entry.name] = entry.url }
        let status = Dictionary((connectors + servers).map { ($0.name, $0.status) }, uniquingKeysWith: { $1 })
        for (name, value) in status where value.lowercased().hasPrefix("connected") { engine.state.connectedOnce.insert(name) }
        if let profile { engine.state.profileStatus[profile] = status } else { engine.state.connectorStatus = status }
    }

    private func finishDiscovery(_ found: [ParsedMcpEntry]?, servers: [ParsedMcpEntry]) {
        guard let found else {
            discovery = .failed
            return
        }
        discovery = .done
        let known = Set((inventory.items[tool] ?? []).map(\.id))
        record(found, servers, profile: nil)
        saveState()
        reload()
        // Connectors showing up for the first time sort in with the rest.
        if !Set((inventory.items[tool] ?? []).map(\.id)).isSubset(of: known) { fixOrder() }
    }

    private func saveState() {
        guard !readOnly else { return }
        do {
            try engine.state.save(paths)
        } catch {
            lastError = "Could not save Loadout's state: \(error.localizedDescription)"
        }
    }

    // MARK: Moving around

    func open(_ newPage: Page) {
        page = newPage
        query = ""
        popup = nil
        cursor = nil
        note = nil
        showDormant = false
        if case .client = newPage { tool = .claude }
        if let path = newPage.scope.projectPath {
            engine.state.selectedProject = path
            engine.state.hiddenProjects.removeAll { $0 == path }
            if !projects.contains(where: { $0.path == path }), !engine.state.extraProjects.contains(path) {
                engine.state.extraProjects.append(path)
            }
        } else if newPage == .global {
            engine.state.selectedProject = nil
        }
        saveState()
        reload()
        fixOrder()
    }

    func select(_ newScope: Scope) { open(newScope.projectPath.map(Page.project) ?? .global) }

    func show(_ harness: Harness) {
        tool = harness
        popup = nil
        cursor = nil
        note = nil
        if case .client = page { page = .global }
        fixOrder()
    }

    /// `client` preselects one in the dialog that follows.
    func chooseFolder(for client: String? = nil) {
        pickFolder? { [weak self] url in
            self?.addingFor = client
            self?.dialog = .addProject(canonicalPath(url.path))
        }
    }

    private(set) var addingFor: String?

    /// Takes a project off the list. Its settings stay as they are.
    func hideProject(_ path: String) {
        engine.state.hiddenProjects.append(path)
        engine.state.extraProjects.removeAll { $0 == path }
        if scope.projectPath == path { open(.global) } else { saveState(); reload() }
    }

    // MARK: The menu bar

    /// Checks every few seconds which project the latest Claude session is in.
    func startFollowing() {
        guard followTask == nil else { return }
        let paths = paths
        followTask = Task {
            while !Task.isCancelled {
                let sessions = await Task.detached(priority: .utility) { OpenSessions.load(paths) }.value
                let home = canonicalPath(paths.home.path)
                let latest = sessions.first { $0.interactive && !$0.isScratch && $0.folder != home }
                self.sessionFolder = latest.map { ProjectCatalog.owner(of: $0.folder, among: self.allFolders) ?? $0.folder }
                self.refreshMenuBar()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    /// Only recounts when the project or a settings file changed.
    private func refreshMenuBar() {
        let folder = sessionFolder ?? engine.state.selectedProject
        let files = [paths.claudeSettings, paths.stateFile] + (folder.map { [paths.claudeLocal($0)] } ?? [])
        let stamp = ([folder ?? ""] + files.map { url in
            let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return "\(date?.timeIntervalSince1970 ?? 0)"
        }).joined(separator: "|")
        guard stamp != menuBarStamp else { return }
        menuBarStamp = stamp
        let loader = InventoryLoader(paths: paths, state: engine.state)
        Task.detached(priority: .utility) {
            guard let found = try? loader.load(scope: folder.map(Scope.project) ?? .allProjects, counts: false) else { return }
            let info = MenuBarInfo(
                name: folder.map { ($0 as NSString).lastPathComponent } ?? "Global",
                count: found.onCount,
                needsAttention: (found.items[.claude] ?? []).contains { item in
                    if case .expired(let name)? = item.alert { return item.controls.contains { $0.liveNames.contains(name) } }
                    return false
                }
            )
            await MainActor.run { self.apply(info) }
        }
    }

    private func apply(_ info: MenuBarInfo) {
        let changed = info.name == menuBar.name && info.count != menuBar.count && undoStack.last != nil
        menuBar = info
        guard changed else { return }
        justChanged = true
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self.justChanged = false
        }
    }

    // MARK: Changing things

    /// One user action: everything `work` writes undoes together, and a failure part
    /// way through puts back whatever had already been written.
    @discardableResult
    private func perform(_ message: String, reaches sessions: Bool = true, _ work: () throws -> Void) -> Bool {
        engine.state.refresh(paths)
        let before = engine.state
        if sessions && !readOnly { reloader.willChange() }
        do {
            try work()
            let change = writer.finishChange()
            if !change.isEmpty || engine.state.choicesDiffer(from: before) {
                undoStack.append(UndoEntry(change: change, stateBefore: before, stateAfter: engine.state, message: message))
                canUndo = true
            }
            lastError = nil
            damage = nil
            changeMessage = message
            note = Note(text: "\(message).")
        } catch {
            let partial = writer.finishChange()
            try? writer.undo(partial)
            engine.state.reset(to: before)
            saveState()
            reload()
            lastError = error.localizedDescription
            return false
        }
        reload()
        if sessions && !readOnly { reloader.didChange() }
        return true
    }

    private func show(_ status: SessionReloader.Status) {
        guard !status.isEmpty else { return }
        var parts = ["\(changeMessage)."]
        func sessions(_ count: Int) -> String { count == 1 ? "1 open session" : "\(count) open sessions" }
        if status.reloaded > 0 { parts.append("\(sessions(status.reloaded)) reloaded.") }
        if status.waiting > 0 { parts.append("\(sessions(status.waiting)) \(status.waiting == 1 ? "reloads" : "reload") when free.") }
        if status.unreachable > 0 {
            parts.append("\(sessions(status.unreachable)) can’t reload by \(status.unreachable == 1 ? "itself" : "themselves"): run /reload-plugins there once, or restart \(status.unreachable == 1 ? "it" : "them").")
        }
        note = Note(text: parts.joined(separator: " "), kind: status.waiting > 0 ? .working : .done)
    }

    /// Codex, Antigravity and the Cursor command line keep what they started with.
    private func noteOtherSessions(_ harness: Harness) {
        guard !readOnly else { return }
        let scope = scope, message = changeMessage
        Task.detached {
            let sessions = OtherSessions.affected(by: harness, in: scope)
            guard let text = OtherSessions.note(sessions, harness: harness) else { return }
            await MainActor.run {
                guard self.changeMessage == message else { return }
                self.note = Note(text: "\(message). \(text)")
            }
        }
    }

    func undo() {
        guard let entry = undoStack.popLast() else { return }
        canUndo = !undoStack.isEmpty
        if !readOnly { reloader.willChange() }
        do {
            try writer.undo(entry.change)
            _ = writer.finishChange()
            engine.state.revert(from: entry.stateBefore, to: entry.stateAfter)
            saveState()
            // Undoing an add takes the project away, so there's nothing left to show.
            let added = Set(entry.stateAfter.extraProjects).subtracting(entry.stateBefore.extraProjects)
            if let open = page.scope.projectPath, added.contains(open) { self.open(.global) }
            changeMessage = "Undid: \(entry.message)"
            note = Note(text: "\(changeMessage).")
            reload()
            if !readOnly { reloader.didChange() }
        } catch {
            _ = writer.finishChange()
            lastError = error.localizedDescription
            // A file that changed since can't be undone any more, and would block the
            // steps before it. Anything else, like a full disk, can be tried again.
            if case LoadoutError.changedElsewhere = error { return }
            undoStack.append(entry)
            canUndo = true
        }
    }

    private var whereText: String {
        guard let project = selectedProject else { return "in every project" }
        return "in \(project.name)"
    }

    func set(_ item: ToolItem, on: Bool) {
        perform("\(item.name) is \(on ? "on" : "off") \(whereText)", reaches: tool == .claude) {
            try engine.setItem(item, on: on, scope: scope)
        }
        if tool != .claude { noteOtherSessions(tool) }
    }

    func reset(_ item: ToolItem) {
        perform("\(item.name) follows Global again \(whereText)") { try engine.resetItem(item, scope: scope) }
    }

    func setService(_ service: Service, on: Bool) {
        perform("\(service.name) is \(on ? "on" : "off") \(whereText)") {
            try engine.setService(service, on: on, scope: scope)
        }
    }

    func set(_ control: Control, in service: Service, on: Bool) {
        perform("\(service.name) is \(on ? "on" : "off") in \(control.harness.label) \(whereText)") {
            try engine.set(control, on: on, scope: scope)
        }
        if control.harness != .claude { noteOtherSessions(control.harness) }
    }

    func setSkill(_ skill: SkillItem, to value: SkillOverride) {
        guard skill.state != value else { return }
        let state = value == .off ? "off" : value == .on ? "on" : value.label.lowercased()
        perform("\(skill.key) is \(state) \(whereText)") {
            try engine.setSkill(skill, to: value, scope: scope)
        }
    }

    func resetSkill(_ skill: SkillItem) {
        guard let project = scope.projectPath else { return }
        perform("\(skill.key) follows Global again \(whereText)") {
            try engine.resetSkill(skill, project: project)
        }
    }

    func turnOffAllSkills() {
        perform("All skills are off \(whereText)") {
            try engine.setSkills(inventory.skills, to: .off, scope: scope)
        }
    }

    func removeDeadOverrides() {
        let keys = inventory.deadOverrideKeys
        perform("Removed \(keys.count) old skill settings", reaches: false) {
            try engine.removeDeadOverrides(keys)
        }
    }

    func resetProject() {
        guard let project = selectedProject else { return }
        perform("\(project.name) follows Global again") {
            try engine.resetProject(project.path, inventory: inventory)
        }
    }

    func trustCodex() {
        guard let project = selectedProject else { return }
        perform("Codex trusts \(project.name)", reaches: false) {
            try engine.trustCodex(project: project.path)
        }
    }

    func setManaged(_ harness: Harness, _ on: Bool) {
        // With nothing shown the panel would be empty and look broken.
        guard on || managedHarnesses != [harness] else { return }
        engine.state.harnesses[harness.rawValue] = on
        saveState()
        syncAgentSkill()
        reload()
    }

    /// The `loadout` skill for Codex, Antigravity and Cursor follows which tools are shown.
    private func syncAgentSkill() {
        guard !readOnly else { return }
        let paths = paths
        let state = engine.state
        Task.detached { try? AgentSkill.sync(paths, state: state) }
    }

    var sharesSkills: Bool { engine.state.manages(tool, paths: paths) }

    /// Links this project's Auto skills where the other tools look for them.
    func shareSkills(with harness: Harness) {
        guard let project = selectedProject else { return }
        perform("\(harness.label) gets the skills set to Auto \(whereText)", reaches: false) {
            engine.state.harnesses[harness.rawValue] = true
            try engine.state.save(paths)
            try engine.syncSkillLinks(project: project.path)
            try AgentSkill.sync(paths, state: engine.state)
        }
    }

    // MARK: Clients

    func saveClient(_ id: String?, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let id, let index = engine.state.clients.firstIndex(where: { $0.id == id }) {
            engine.state.clients[index].name = name
            note = Note(text: "Renamed to \(name).")
        } else {
            let client = Client(name: name)
            engine.state.clients.append(client)
            page = .client(client.id)
            note = Note(text: "Added \(name).")
        }
        dialog = nil
        saveState()
        reload()
    }

    /// Its projects stay, without its logins. The logins stay in Claude's config.
    func deleteClient(_ id: String) {
        guard let client = engine.state.clients.first(where: { $0.id == id }) else { return }
        dialog = nil
        page = .global
        perform("Removed \(client.name). Its projects are still here") {
            for project in engine.projects(of: id) { try engine.assign(project, to: nil) }
            engine.state.projectClients = engine.state.projectClients.filter { $0.value != id }
            engine.state.clients.removeAll { $0.id == id }
            try engine.state.save(paths)
        }
    }

    func assign(_ project: String, to client: Client?) {
        let name = self.project(project).name
        perform(client.map { "\(name) is now under \($0.name)" } ?? "\(name) has no client now") {
            try engine.assign(project, to: client?.id)
        }
    }

    func isUsual(_ id: String, client: Client) -> Bool { client.usual.contains(id) }

    func setUsual(_ ids: Set<String>, client id: String) {
        guard let index = engine.state.clients.firstIndex(where: { $0.id == id }) else { return }
        engine.state.clients[index].usual = ids.sorted()
        saveState()
        objectWillChange.send()
    }

    func addProject(_ path: String, client: String?, start: StartWith) {
        let name = (path as NSString).lastPathComponent
        dialog = nil
        page = .project(path)
        engine.state.hiddenProjects.removeAll { $0 == path }
        engine.state.selectedProject = path
        perform("Added \(name)") {
            if !engine.state.extraProjects.contains(path) { engine.state.extraProjects.append(path) }
            try engine.assign(path, to: client)
            switch start {
            case .nothing: break
            case .usual: try engine.turnOn(Set(engine.state.client(of: path)?.usual ?? []), project: path)
            case .copy(let other):
                let source = try InventoryLoader(paths: paths, state: engine.state).load(scope: .project(other), counts: false)
                try engine.turnOn(source.onIDs, project: path)
            }
        }
        fixOrder()
    }

    // MARK: Logins

    func pickLogin(_ option: LoginChoice.Option?, for item: ToolItem) {
        guard let key = item.login?.key, let project = selectedProject else { return }
        let label = option?.label ?? engine.state.client(of: project.path)?.name ?? "default"
        perform("\(item.name) uses the \(label) login \(whereText)") {
            try engine.pickLogin(option?.name, key: key, project: project.path)
        }
    }

    func setClientLogin(_ option: LoginChoice.Option?, for item: ToolItem, client: Client) {
        guard let key = item.login?.key else { return }
        let text = option.map { "\(client.name) projects use the \($0.label) login for \(item.name)" } ?? "\(client.name) has no \(item.name) login now"
        perform(text) { try engine.setClientLogin(option?.name, key: key, client: client.id) }
    }

    func renameLogin(_ name: String, item: ToolItem, to label: String) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return }
        engine.state.loginLabels[name] = LoginLabel(label: label, service: item.name)
        saveState()
        reload()
    }

    private func profilePaths(_ id: String) -> Paths {
        paths.using(paths.otherProfiles.first { $0.id == id })
    }

    /// Where a login for this client or project belongs.
    func profile(client: String?, project: String?) -> String {
        if let project { return paths.forProject(project).profile?.id ?? "" }
        let used = client.map { engine.projects(of: $0).map { paths.forProject($0).profile?.id ?? "" } } ?? []
        let sizes = Dictionary(grouping: used) { $0 }.mapValues(\.count)
        return sizes.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""
    }

    /// How many projects use a login, by their own pick or their client's.
    func usage(of name: String, key: String) -> Int {
        let state = engine.state
        let paths = Set(state.projectLogins.keys).union(state.projectClients.keys)
        return paths.filter { state.login(key, project: $0)?.name == name && FileManager.default.fileExists(atPath: $0) }.count
    }

    /// Services a client can have its own login for. Google's connectors only come with
    /// the Claude login, so they're left out.
    var loginServices: [ToolItem] {
        (inventory.items[.claude] ?? []).filter { item in
            guard item.controls.count == 1, let login = item.login else { return false }
            if login.options.contains(where: { $0.kind == .account }) { return true }
            return !(item.controls[0].definition?.host?.hasSuffix("googleapis.com") ?? true)
        }
    }

    /// The ones in use for a client: a login picked, or one that could be.
    func shownLogins(_ client: Client) -> [ToolItem] {
        loginServices.filter { item in
            guard let login = item.login else { return false }
            return client.logins[login.key] != nil || login.options.contains { $0.kind == .account }
        }
    }

    func item(_ id: String) -> ToolItem? { inventory.items[tool]?.first { $0.id == id } }

    func askForLogin(_ item: ToolItem, client: Client? = nil, project: String? = nil) {
        let client = client ?? project.flatMap { engine.state.client(of: $0) }
        dialog = .addLogin(LoginRequest(
            item: item, label: client?.name ?? "", client: client?.id, project: client == nil ? project : nil,
            profile: profile(client: client?.id, project: project)
        ))
    }

    /// Signs in an entry that's already there, or that exists for another Claude login.
    func signInAgain(_ item: ToolItem, entry: String, client: String? = nil) {
        let label = engine.state.loginLabels[entry]?.label ?? (entry.hasPrefix("claude.ai ") ? "Claude login" : "Main")
        startSignIn(LoginRequest(
            item: item, label: label, client: nil, project: nil, entry: entry,
            profile: profile(client: client, project: scope.projectPath)
        ))
    }

    func startSignIn(_ request: LoginRequest) {
        guard !readOnly, let ref = request.ref, let url = ref.urls.sorted().first else { return }
        let target = profilePaths(request.profile)
        let servers = { (paths: Paths) in
            Set(((try? readJSONObject(paths.claudeJson))?["mcpServers"] as? [String: Any] ?? [:]).keys)
        }
        let everywhere = paths.allProfilePaths.reduce(into: Set<String>()) { $0.formUnion(servers($1)) }
        var request = request
        let name = request.entry ?? engine.state.entryName(service: request.service, label: request.label, taken: everywhere)
        // A connector signs in through the Claude account and has no entry of its own.
        let isNew = !name.hasPrefix("claude.ai ") && !servers(target).contains(name)
        var blocked: [String] = []
        do {
            if isNew { blocked = try engine.addLoginEntry(name, ref: ref, in: target) }
            _ = writer.finishChange()
        } catch {
            _ = writer.finishChange()
            lastError = error.localizedDescription
            dialog = nil
            return
        }
        let adds = request.entry == nil
        request.entry = name
        dialog = .waiting(request)
        let running = SignIn()
        signIn = running
        signInURL = nil
        cleanUpSignIn = { [weak self] in
            guard let self, isNew else { return }
            try? engine.removeLoginEntry(name, in: target, unblock: blocked)
            _ = writer.finishChange()
        }
        let waiting = request
        running.start(target, name: name, url: url, open: { [weak self] link in
            self?.signInURL = link
            NSWorkspace.shared.open(link)
        }, finished: { [weak self] problem in
            self?.finishSignIn(waiting, name: name, adds: adds, problem: problem)
        })
    }

    private var signInURL: URL?
    private var cleanUpSignIn: (() -> Void)?

    func openBrowserAgain() {
        if let signInURL { NSWorkspace.shared.open(signInURL) }
    }

    func cancelSignIn() {
        signIn?.cancel()
        signIn = nil
        cleanUpSignIn?()
        cleanUpSignIn = nil
        dialog = nil
        reload()
    }

    private func finishSignIn(_ request: LoginRequest, name: String, adds: Bool, problem: String?) {
        signIn = nil
        if let problem {
            cleanUpSignIn?()
            cleanUpSignIn = nil
            var retry = request
            if adds { retry.entry = nil }
            dialog = .loginFailed(retry, problem)
            return
        }
        cleanUpSignIn = nil
        dialog = nil
        engine.state.connectedOnce.insert(name)
        if request.profile.isEmpty {
            engine.state.connectorStatus[name] = "Connected"
        } else {
            engine.state.profileStatus[request.profile, default: [:]][name] = "Connected"
        }
        if adds { engine.state.loginLabels[name] = LoginLabel(label: request.label, service: request.service) }
        saveState()
        guard adds, let key = request.ref?.key else {
            note = Note(text: "Signed in to \(request.service) again.")
            reload()
            return
        }
        perform("Signed in to \(request.service) as \(request.label)") {
            if let client = request.client {
                try engine.setClientLogin(name, key: key, client: client)
            } else if let project = request.project {
                try engine.pickLogin(name, key: key, project: project)
            }
        }
    }

    // MARK: Open sessions

    /// Runs at launch. It's only ever done once, so taking the plugin out again, here or
    /// in Claude Code, is final. Older versions asked first, and a no then counts too.
    func setUpReloading() {
        guard !readOnly else { return }
        reloader.watch()
        syncAgentSkill()
        if addonInstalled, let installed = ReloadAddon.installedVersion(paths), installed != ReloadAddon.version {
            let paths = paths
            Task.detached { _ = ReloadAddon.update(paths) }
        }
        guard !engine.state.dismissedHints.contains(Self.reloadDecided) else { return }
        if addonInstalled {
            dismissHint(Self.reloadDecided)
        } else if engine.state.isInstalled(.claude, paths: paths) {
            installAddon(quietly: true)
        }
    }

    private static let reloadDecided = "reload"

    /// `quietly` says nothing when it fails. The next launch tries again.
    func installAddon(quietly: Bool = false) {
        guard !addonBusy, !readOnly else { return }
        addonBusy = true
        let paths = paths
        Task.detached {
            let problem = ReloadAddon.install(paths)
            await MainActor.run {
                self.addonBusy = false
                self.addonInstalled = ReloadAddon.isInstalled(paths)
                if let problem {
                    if !quietly { self.lastError = "Could not set up reloading: \(problem)" }
                } else {
                    self.dismissHint(Self.reloadDecided)
                    self.note = Note(text: "Open Claude sessions now pick up changes by themselves. You can turn that off in the ⋯ menu.")
                }
            }
        }
    }

    func removeAddon() {
        guard !addonBusy, !readOnly else { return }
        addonBusy = true
        let paths = paths
        Task.detached {
            ReloadAddon.remove(paths)
            await MainActor.run {
                self.addonBusy = false
                self.addonInstalled = ReloadAddon.isInstalled(paths)
                self.dismissHint(Self.reloadDecided)
                self.note = Note(text: "Open sessions no longer reload by themselves.")
            }
        }
    }

    private func dismissHint(_ name: String) {
        engine.state.dismissedHints.insert(name)
        saveState()
        objectWillChange.send()
    }

    // MARK: Everything off globally

    /// Switching needs the full list of connectors. Without it, one that's on today
    /// would miss the allowlist and quietly go off.
    var canMigrate: Bool { discovery == .done }

    func migrate() {
        guard canMigrate else { return }
        var summary: Migration.Summary?
        perform("Switched to per-project control", reaches: false) {
            summary = try Migration.apply(paths: paths, state: &engine.state, writer: writer)
        }
        if let summary {
            let count = summary.allowed.count
            note = Note(text: "Switched. \(count) \(count == 1 ? "server stays" : "servers stay") on, the rest are off. Settings backed up.")
        }
    }

    func restoreBeforeMigration() {
        perform("Restored settings from before the switch", reaches: false) {
            try Migration.restore(paths: paths, state: &engine.state, writer: writer)
        }
    }

    func turnOffGlobally(keeping keep: Set<String>) {
        guard canMigrate else { return }
        dialog = nil
        let recent = recentFolders
        var summary = GlobalOff.Summary()
        let worked = perform("Turned off globally") {
            summary = try GlobalOff.apply(engine, keep: keep, projects: recent)
        }
        guard worked else { return }
        changeMessage = "Turned \(summary.turnedOff) things off globally. \(summary.projects) recent folders keep what they had"
        note = Note(text: "\(changeMessage).")
        fixOrder()
    }

    func restoreGlobal() {
        dialog = nil
        perform("Put everything back as it was before") { try GlobalOff.restore(engine) }
        fixOrder()
    }

    // MARK: Presets

    func savePreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        dialog = nil
        guard !trimmed.isEmpty else { return }
        let preset = engine.snapshotPreset(name: trimmed, inventory: inventory)
        engine.state.presets.removeAll { $0.name == trimmed }
        engine.state.presets.append(preset)
        engine.state.presets.sort { $0.name.lowercased() < $1.name.lowercased() }
        saveState()
        note = Note(text: "Saved preset \(trimmed).")
    }

    func deletePreset(_ preset: Preset) {
        engine.state.presets.removeAll { $0.name == preset.name }
        saveState()
        objectWillChange.send()
    }

    func apply(_ preset: Preset) {
        perform("Applied preset \(preset.name) \(whereText)") {
            try engine.apply(preset, scope: scope, inventory: inventory)
        }
    }

    // MARK: Settings and CLAUDE.md

    /// The search looks through the tools, so it always shows them.
    var visibleTab: Tab { tool == .claude && selectedClient == nil && !isSearching ? tab : .tools }

    func open(_ newTab: Tab) {
        tab = newTab
        popup = nil
        cursor = nil
        note = nil
        loadTab()
    }

    private func loadTab() {
        switch tab {
        case .tools: break
        case .settings: settingsFiles = SettingsFiles.load(paths, project: scope.projectPath)
        case .instructions:
            instructionFiles = InstructionFile.find(paths, scope: scope)
            if !instructionFiles.contains(where: { $0.id == openInstructions }) {
                openInstructions = (instructionFiles.first { $0.text != nil } ?? instructionFiles.first)?.id
            }
        }
    }

    var layer: SettingsLayer { scope.projectPath == nil ? .user : projectLayer }

    private func draftKey(_ url: URL, _ section: InstructionDocument.Section?) -> String {
        url.path + (section.map { "\n\($0.content)" } ?? "")
    }

    func draft(_ url: URL, section: InstructionDocument.Section? = nil) -> Draft? { drafts[draftKey(url, section)] }

    func edit(_ url: URL, section: InstructionDocument.Section? = nil, original: String?, text: String) {
        drafts[draftKey(url, section)] = Draft(section: section, original: original, text: text)
    }

    /// Opens a whole file as text. One that doesn't exist yet starts with `template`.
    func startEditing(_ url: URL, template: String = "") {
        guard draft(url) == nil else { return }
        let now = try? String(contentsOf: url, encoding: .utf8)
        edit(url, original: now, text: now ?? template)
    }

    func updateDraft(_ text: String, in url: URL, section: InstructionDocument.Section? = nil) {
        drafts[draftKey(url, section)]?.text = text
    }

    func discardDraft(_ url: URL, section: InstructionDocument.Section? = nil) { drafts[draftKey(url, section)] = nil }

    /// Text that would be lost by quitting.
    var hasUnsavedText: Bool { drafts.values.contains { $0.text != ($0.original ?? "") } }

    /// Going back to what a project would have anyway takes the setting out of its file.
    /// The shared file keeps it, because other people's own settings can differ.
    func set(_ field: SettingField, to value: SettingValue?) {
        let layer = layer
        var value = value
        if layer != .shared, value == settingsFiles.inherited(field, at: layer) { value = nil }
        let before = settingsFiles.resolve(field, at: layer).value
        if value == before, settingsFiles.value(field, in: layer) == value { return }
        perform("Changed “\(field.title)” \(settingsPlace)", reaches: false) {
            try engine.setSetting(field, to: value, layer: layer, project: scope.projectPath)
        }
    }

    func reset(_ field: SettingField) {
        perform("“\(field.title)” is back to \(layer == .user ? "the default" : "what it was without this file")", reaches: false) {
            try engine.setSetting(field, to: nil, layer: layer, project: scope.projectPath)
        }
    }

    private var settingsPlace: String {
        guard let project = selectedProject else { return "in every project" }
        return "in \(project.name)\(layer == .shared ? ", for everyone" : "")"
    }

    func addRule(_ rule: String, to list: RuleList) {
        let rules = settingsFiles.rules(list, in: layer)
        guard !rules.contains(rule) else { return }
        perform("Added \(rule) to \(list.title) \(settingsPlace)", reaches: false) {
            try engine.setRules(list, rules + [rule], layer: layer, project: scope.projectPath)
        }
    }

    func removeRule(_ rule: String, from list: RuleList) {
        let rules = settingsFiles.rules(list, in: layer).filter { $0 != rule }
        perform("Removed \(rule) from \(list.title) \(settingsPlace)", reaches: false) {
            try engine.setRules(list, rules, layer: layer, project: scope.projectPath)
        }
    }

    /// Never says the value: these are often keys.
    func setEnvironment(_ name: String, to value: String?) {
        perform("\(value == nil ? "Removed" : "Saved") \(name) \(settingsPlace)", reaches: false) {
            try engine.setEnvironment(name, to: value, layer: layer, project: scope.projectPath)
        }
    }

    /// Saves a whole settings or instruction file from its draft.
    func saveDraft(_ url: URL) {
        guard let draft = draft(url) else { return }
        let isSettings = url.pathExtension == "json"
        let saved = perform("Saved \(url.lastPathComponent)", reaches: isSettings) {
            try engine.saveText(draft.text, to: url, base: draft.original)
            if let project = scope.projectPath, url.lastPathComponent == "CLAUDE.local.md" {
                GitExclude.exclude("CLAUDE.local.md", in: paths.folder(project))
            }
        }
        if saved { discardDraft(url) }
    }

    func set(_ section: InstructionDocument.Section, in file: InstructionFile, on: Bool) {
        change(section, in: file, "“\(section.heading ?? "")” is \(on ? "on" : "off") in \(file.name)") { try $0.set($1, on: on) }
    }

    func saveDraft(of section: InstructionDocument.Section, in file: InstructionFile) {
        guard let draft = draft(file.url, section: section) else { return }
        let saved = change(section, in: file, "Saved “\(section.heading ?? "the start")” in \(file.name)") { try $0.replace($1, with: draft.text) }
        if saved { discardDraft(file.url, section: section) }
    }

    func addSection(_ text: String, to file: InstructionFile) -> Bool {
        perform("Added a section to \(file.name)", reaches: false) {
            var document = InstructionDocument(try readText(file.url))
            document.append(text)
            try engine.saveText(document.text, to: file.url, base: file.text)
        }
    }

    /// Works on the file as it is now, so a change made elsewhere to another section stays.
    @discardableResult
    private func change(
        _ section: InstructionDocument.Section, in file: InstructionFile, _ message: String,
        _ work: (inout InstructionDocument, Int) throws -> Void
    ) -> Bool {
        perform(message, reaches: false) {
            let now = try String(contentsOf: file.url, encoding: .utf8)
            var document = InstructionDocument(now)
            guard document.isFaithful, let id = document.find(section) else { throw LoadoutError.editedElsewhere(file.name) }
            try work(&document, id)
            try engine.saveText(document.text, to: file.url, base: now)
        }
    }
}
