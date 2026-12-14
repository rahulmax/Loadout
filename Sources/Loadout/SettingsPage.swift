import SwiftUI
import AppKit

/// Claude Code's settings, as switches and menus. Each change goes straight to the file.
struct SettingsPage: View {
    @ObservedObject var store: AppStore

    private var layer: SettingsLayer { store.layer }
    private var file: SettingsFiles.File? { store.settingsFiles.files[layer] }

    private var summary: String {
        switch layer {
        case .user: return "For every project, unless a project says otherwise."
        case .local: return "Only for you, and only in this project. Not in git."
        case .shared: return "For everyone who works on this project, once you commit it."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHead(store: store, title: store.selectedProject?.name ?? "Global", summary: summary) {
                HStack(spacing: 8) {
                    if store.selectedProject != nil {
                        Segments(options: [(SettingsLayer.local, "Only me"), (.shared, "Shared")], selection: layer) { store.projectLayer = $0 }
                    }
                    if let file, store.draft(file.url) == nil {
                        Button("Edit as text") { store.startEditing(file.url, template: "{\n  \n}\n") }.buttonStyle(PushButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            if let file {
                if store.draft(file.url) != nil {
                    FileEditor(store: store, url: file.url, problem: SettingsFiles.problem)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                } else if let problem = file.problem {
                    Banner(title: "Claude Code can’t read \(file.url.lastPathComponent)", message: problem) {
                        Button("Edit as text") { store.startEditing(file.url) }.buttonStyle(PushButtonStyle())
                    }
                    .padding(.horizontal, 16)
                    Spacer()
                } else {
                    controls.id(layer)
                }
            }
        }
    }

    private var controls: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 28) {
                    group(.model)
                    group(.context)
                    group(.notifications)
                    EnvironmentGroup(store: store)
                }
                .frame(maxWidth: .infinity)
                VStack(spacing: 28) {
                    group(.permissions)
                    group(.interface)
                    group(.system)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
    }

    private func group(_ group: SettingField.Group) -> some View {
        let fields = SettingField.all.filter { $0.group == group && (layer == .user || !$0.userOnly) }
        return VStack(alignment: .leading, spacing: 8) {
            SectionHead(icon: group.icon, title: group.rawValue, detail: "") { EmptyView() }
            Card {
                ForEach(fields) { field in
                    if field.id != fields.first?.id { Hairline() }
                    SettingRow(store: store, field: field)
                }
                if group == .permissions {
                    ForEach(RuleList.allCases, id: \.self) { list in
                        Hairline()
                        RuleBox(store: store, list: list)
                    }
                }
                if group == .system { extras }
            }
        }
    }

    /// What the file holds that has no switch here.
    @ViewBuilder private var extras: some View {
        let hooks = store.settingsFiles.hooks(layer)
        ForEach(hooks) { hook in
            Hairline()
            HStack(spacing: 10) {
                Tag(text: hook.event)
                if !hook.matcher.isEmpty { Text(verbatim: hook.matcher).font(.small).foregroundStyle(Theme.textSecondary).lineLimit(1) }
                Text(verbatim: hook.command).font(.mono).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .help(hook.command)
        }
        let others = store.settingsFiles.otherKeys(layer)
        if !others.isEmpty, let file {
            Hairline()
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also in this file").font(.body13Medium)
                    Text(verbatim: others.joined(separator: ", ")).font(.small).foregroundStyle(Theme.textSecondary).lineLimit(2)
                }
                Spacer(minLength: 12)
                Button("Edit as text") { store.startEditing(file.url) }.buttonStyle(PushButtonStyle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}

extension Font {
    static let mono = Font.system(size: 12, design: .monospaced)
}

// MARK: - One setting

private struct SettingRow: View {
    @ObservedObject var store: AppStore
    let field: SettingField

    private var resolved: SettingsFiles.Resolved { store.settingsFiles.resolve(field, at: store.layer) }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: field.title).font(.body13Medium).foregroundStyle(Theme.text)
                Text(verbatim: field.detail).font(.small).foregroundStyle(Theme.textSecondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            origin
            control
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .help("\(field.detail)\n\(field.key)")
    }

    @ViewBuilder private var origin: some View {
        if let stronger = resolved.overriddenBy {
            Tag(text: stronger == .local ? "Yours differs" : "Overridden", kind: .warn)
                .help("Your own file for this project sets something else, and that’s what you get")
        }
        if resolved.source == store.layer {
            IconButton(icon: "lucide-undo-2", help: "\(field.title): set here. \(store.layer == .user ? "Back to the default" : "Follow the other files again")", size: 24) {
                store.reset(field)
            }
        } else if let source = resolved.source {
            Tag(text: source == .shared ? "Shared" : store.layer == .shared ? "Your Global" : "Global")
                .help(source == .user ? "Set for every project" : "Set in this project’s shared file")
        }
    }

    @ViewBuilder private var control: some View {
        switch field.control {
        case .toggle(let inverted):
            let on = (resolved.value == .bool(true)) != inverted
            LoadoutSwitch(label: field.title, isOn: on) { store.set(field, to: .bool($0 != inverted)) }
        case .choice(let choices):
            ChoiceMenu(
                label: field.title,
                choices: choices, hidden: store.layer == .user ? [] : field.userOnlyValues,
                selection: resolved.value
            ) { store.set(field, to: $0) }
        case .number(let range, let unit):
            HStack(spacing: 6) {
                CommitField(label: field.title, value: number, width: 74) { text in
                    let digits = text.filter(\.isNumber)
                    if digits.isEmpty { return store.set(field, to: nil) }
                    guard let number = Int(digits) else { return }
                    store.set(field, to: .number(min(max(number, range.lowerBound), range.upperBound)))
                }
                Text(verbatim: unit).font(.body13).foregroundStyle(Theme.textSecondary)
            }
        case .text(let placeholder):
            CommitField(label: field.title, value: text, placeholder: placeholder, width: 140) { text in
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                store.set(field, to: trimmed.isEmpty ? nil : .text(trimmed))
            }
        }
    }

    private var number: String {
        if case .number(let value)? = resolved.value { return "\(value)" }
        return ""
    }

    private var text: String {
        if case .text(let value)? = resolved.value { return value }
        return ""
    }
}

private struct ChoiceMenu: View {
    let label: String
    let choices: [(SettingValue?, String)]
    /// Still named when one of them is what's set elsewhere, but not on offer.
    let hidden: Set<SettingValue>
    let selection: SettingValue?
    let pick: (SettingValue?) -> Void
    @State private var hovering = false

    /// A value this version doesn't know, like a full model name, is shown as it is.
    private var current: String {
        if let known = choices.first(where: { $0.0 == selection }) { return known.1 }
        if case .text(let value)? = selection { return value }
        return "Set in the file"
    }

    var body: some View {
        Menu {
            ForEach(choices.indices.filter { !(choices[$0].0.map(hidden.contains) ?? false) }, id: \.self) { index in
                Toggle(choices[index].1, isOn: Binding(get: { choices[index].0 == selection }, set: { _ in pick(choices[index].0) }))
            }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: current).font(.body13).lineLimit(1)
                Icon("lucide-chevron-down", size: 13).foregroundStyle(Theme.textSecondary)
            }
            .foregroundStyle(Theme.text)
            .padding(.leading, 10)
            .padding(.trailing, 7)
            .frame(height: 28)
            // Raised, where a field is cut in: a menu is pressed, a field is typed in.
            .raisedSurface(hovering ? Theme.hover : Theme.raised, radius: 14)
            .focusRing(radius: 7)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .accessibilityValue(current)
    }
}

/// Saves when you press Return or leave it.
struct CommitField: View {
    let label: String
    let value: String
    var placeholder = ""
    var width: CGFloat?
    var mono = false
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        InputBox(label: label, text: $text, placeholder: placeholder, mono: mono, focused: $focused)
            .frame(width: width)
            .onAppear { text = value }
            .onChange(of: value) { _, new in text = new }
            .onSubmit(save)
            .onChange(of: focused) { _, now in if !now { save() } }
    }

    private func save() {
        guard text != value else { return }
        commit(text)
        // Put back what's in the file if the new text wasn't taken.
        DispatchQueue.main.async { text = value }
    }
}

struct InputBox: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var mono = false
    var focused: FocusState<Bool>.Binding

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(mono ? .mono : .body13)
            .foregroundStyle(Theme.text)
            .focused(focused)
            .overlay(alignment: .leading) {
                if text.isEmpty {
                    Text(verbatim: placeholder).font(mono ? .mono : .body13).foregroundStyle(Theme.textTertiary).lineLimit(1).allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .well(focused: focused.wrappedValue)
            .accessibilityLabel(label)
    }
}

// MARK: - Permission rules

private struct RuleBox: View {
    @ObservedObject var store: AppStore
    let list: RuleList
    @State private var text = ""
    @State private var showAll = false
    @FocusState private var focused: Bool

    private static let few = 5

    private var rules: [String] { store.settingsFiles.rules(list, in: store.layer) }

    /// Claude Code adds the lists of every file together.
    private var elsewhere: Int {
        SettingsLayer.allCases.filter { $0 != store.layer }.reduce(0) { $0 + store.settingsFiles.rules(list, in: $1).count }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespaces) }
    private var isValid: Bool { RuleList.isValid(trimmed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: list.title).font(.body13Medium)
                Text(verbatim: list.detail).font(.small).foregroundStyle(Theme.textSecondary).lineLimit(1)
                Spacer(minLength: 8)
                if elsewhere > 0 {
                    Text(verbatim: "\(elsewhere) more from \(store.layer == .local ? "the other files" : "your own files")")
                        .font(.small).foregroundStyle(Theme.textSecondary).fixedSize()
                }
            }
            .frame(height: 24)
            ForEach(showAll ? rules : Array(rules.prefix(Self.few)), id: \.self) { rule in
                HStack(spacing: 6) {
                    Text(verbatim: rule).font(.mono).lineLimit(1).truncationMode(.middle).help(rule).textSelection(.enabled)
                    Spacer(minLength: 4)
                    IconButton(icon: "lucide-x", help: "Remove \(rule)", size: 24) { store.removeRule(rule, from: list) }
                }
                .frame(height: 26)
            }
            if rules.count > Self.few {
                Button(showAll ? "Show fewer" : "Show \(rules.count - Self.few) more") { showAll.toggle() }
                    .buttonStyle(LinkButtonStyle())
                    .padding(.leading, -8)
            }
            HStack(spacing: 6) {
                InputBox(label: "Add a rule to \(list.title)", text: $text, placeholder: placeholder, mono: true, focused: $focused)
                    .onSubmit(add)
                Button("Add", action: add).buttonStyle(PushButtonStyle()).disabled(!isValid)
            }
            if !trimmed.isEmpty && !isValid && !focused {
                Text("Write a tool name, like Bash, or a tool with what it may do, like Bash(pnpm test:*).")
                    .font(.small).foregroundStyle(Theme.warn)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var placeholder: String {
        switch list {
        case .allow: return "Bash(pnpm test:*)"
        case .ask: return "Bash(git push:*)"
        case .deny: return "Read(./.env)"
        }
    }

    private func add() {
        guard isValid else { return }
        store.addRule(trimmed, to: list)
        text = ""
    }
}

// MARK: - Environment

private struct EnvironmentGroup: View {
    @ObservedObject var store: AppStore
    @State private var shown: Set<String> = []
    @State private var name = ""
    @State private var value = ""
    @FocusState private var nameFocused: Bool
    @FocusState private var valueFocused: Bool

    private var isValid: Bool { name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil && !value.isEmpty }

    var body: some View {
        let variables = store.settingsFiles.environment(store.layer)
        let column = Self.nameWidth(variables.map(\.name))
        VStack(alignment: .leading, spacing: 8) {
            SectionHead(icon: "lucide-key-round", title: "Environment", detail: "Set for Claude and what it runs") { EmptyView() }
            Card {
                ForEach(variables, id: \.name) { variable in
                    row(variable.name, variable.value, column: column)
                    Hairline()
                }
                HStack(spacing: 6) {
                    InputBox(label: "New variable’s name", text: $name, placeholder: "NAME", mono: true, focused: $nameFocused)
                        .frame(minWidth: 150, maxWidth: column).layoutPriority(1)
                    InputBox(label: "New variable’s value", text: $value, placeholder: "value", mono: true, focused: $valueFocused).frame(minWidth: 90)
                    Button("Add", action: add).buttonStyle(PushButtonStyle()).disabled(!isValid)
                }
                .onSubmit(add)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                if store.layer == .shared {
                    Text("This file is in git. Don’t put keys or passwords here.")
                        .font(.small).foregroundStyle(Theme.warn)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 9)
                }
            }
        }
    }

    private func row(_ name: String, _ value: String, column: CGFloat) -> some View {
        let isShown = shown.contains(name)
        return HStack(spacing: 6) {
            Text(verbatim: name).font(.mono).lineLimit(1).truncationMode(.middle)
                .frame(minWidth: 150, maxWidth: column, alignment: .leading).layoutPriority(1).help(name)
            if isShown {
                CommitField(label: name, value: value, mono: true) { if !$0.isEmpty { store.setEnvironment(name, to: $0) } }.frame(minWidth: 90)
            } else {
                Text(verbatim: "••••••••").font(.mono).foregroundStyle(Theme.textSecondary).accessibilityLabel("Hidden")
                Spacer(minLength: 4)
            }
            IconButton(icon: isShown ? "lucide-eye-off" : "lucide-eye", help: isShown ? "Hide \(name)" : "Show and edit \(name)", size: 24) {
                if isShown { shown.remove(name) } else { shown.insert(name) }
            }
            IconButton(icon: "lucide-x", help: "Remove \(name)", size: 24) { store.setEnvironment(name, to: nil) }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    /// As wide as the longest name, so they read in full and the values still line up. In a
    /// narrow window the names give way before the values do.
    private static func nameWidth(_ names: [String]) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let longest = names.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(max(190, longest.rounded(.up) + 10), 420)
    }

    private func add() {
        guard isValid else { return }
        store.setEnvironment(name, to: value)
        name = ""
        value = ""
    }
}
