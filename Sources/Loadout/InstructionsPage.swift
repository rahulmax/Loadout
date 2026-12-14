import SwiftUI
import AppKit

/// Every CLAUDE.md and rules file that loads here, a section at a time.
struct InstructionsPage: View {
    @ObservedObject var store: AppStore

    private var files: [InstructionFile] { store.instructionFiles }
    private var open: InstructionFile? { files.first { $0.id == store.openInstructions } }

    private var summary: String {
        let tokens = files.reduce(0) { $0 + ($1.text == nil || $1.isConditional ? 0 : $1.tokens) }
        guard tokens > 0 else { return "What Claude reads first in every session." }
        return store.selectedProject == nil
            ? "Claude reads about \(tokens.formatted()) tokens of this in every session."
            : "Claude reads about \(tokens.formatted()) tokens of this here, after the Global ones."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHead(store: store, title: store.selectedProject?.name ?? "Global", summary: summary) { EmptyView() }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    VStack(spacing: 2) { ForEach(files) { FileRow(store: store, file: $0, selected: $0.id == open?.id) } }
                        .padding(.top, 12)
                }
                .frame(width: 250)
                if let open {
                    InstructionDetail(store: store, file: open).id(open.id).padding(.top, 12)
                } else {
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

private extension InstructionFile {
    var who: String {
        if isConditional { return "Only with matching files" }
        switch kind {
        case .user: return "Every project"
        case .shared: return "Everyone on this project"
        case .personal: return "Only you, only here"
        case .above: return "Every project in that folder"
        case .agents: return "Other tools read it too"
        }
    }

    /// Where it really is, when it's a link.
    var linkedTo: String? {
        let real = canonicalPath(url.path)
        let folder = canonicalPath(url.deletingLastPathComponent().path)
        return text != nil && real != "\(folder)/\(url.lastPathComponent)" ? (real as NSString).abbreviatingWithTildeInPath : nil
    }
}

private struct FileRow: View {
    @ObservedObject var store: AppStore
    let file: InstructionFile
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        Button { store.openInstructions = file.id } label: {
            HStack(spacing: 10) {
                Icon(file.name.hasPrefix("rules/") ? "lucide-book-open" : "lucide-file-text", size: 15, stroke: 2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: file.name).font(.body13Medium).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: file.who).font(.small).foregroundStyle(selected ? Theme.accentText : Theme.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(verbatim: file.text == nil ? "None yet" : "\(file.tokens.formatted())").font(.small).monospacedDigit()
                    .foregroundStyle(selected ? Theme.accentText : Theme.textTertiary)
                    .accessibilityLabel(file.text == nil ? "None yet" : "\(file.tokens) tokens")
            }
            .foregroundStyle(selected ? Theme.accentText : file.text == nil ? Theme.textSecondary : Theme.text)
            .padding(.horizontal, 10)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Theme.chip : hovering ? Theme.hover : .clear)
            )
            .focusRing(radius: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help((file.url.path as NSString).abbreviatingWithTildeInPath)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct InstructionDetail: View {
    @ObservedObject var store: AppStore
    let file: InstructionFile
    @State private var newSection: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasAgents: Bool { store.instructionFiles.contains { $0.kind == .agents } }

    /// Adding a CLAUDE.md stops Claude Code reading AGENTS.md, so the new file brings it in.
    private var template: String {
        switch file.kind {
        case .personal: return hasAgents ? "@AGENTS.md\n\n## Just for me\n\n" : "## Just for me\n\n"
        case .user: return "# How I like to work\n\n"
        default: return "# \(store.selectedProject?.name ?? "Project")\n\n" + (hasAgents ? "@AGENTS.md\n\n" : "")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.draft(file.url) != nil {
                FileEditor(store: store, url: file.url).padding(.bottom, 12)
            } else if file.text == nil {
                missing
            } else {
                bar
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            notes
                            ForEach(file.document.sections) { SectionCard(store: store, file: file, section: $0) }
                            adder(scroller)
                        }
                        .padding(.bottom, 16)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var bar: some View {
        let sections = file.document.sections.filter { $0.heading != nil }
        let off = sections.filter { !$0.on }.count
        return HStack(spacing: 8) {
            Text(verbatim: (file.url.path as NSString).abbreviatingWithTildeInPath)
                .font(.body13).foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            if off > 0 { Tag(text: "\(off) off") }
            Spacer(minLength: 12)
            IconButton(icon: "lucide-external-link", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
            Button("Edit as text") { store.startEditing(file.url) }.buttonStyle(PushButtonStyle())
        }
        .frame(height: 30)
    }

    @ViewBuilder private var notes: some View {
        if let link = file.linkedTo {
            note("This is a link to \(link). Changes go there.")
        }
        if file.kind == .agents {
            note("Other tools read AGENTS.md as it is, so its sections have no switch. Claude reads it because this project has no CLAUDE.md.")
        } else if !file.document.isFaithful {
            note("This file mixes Windows and Mac line endings, so it can only be edited as text.")
        } else if file.kind == .shared {
            note("This file is part of the project. Once you commit it, what’s off is off for everyone.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.body13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 2)
    }

    private var missing: some View {
        VStack(spacing: 8) {
            Icon("lucide-file-text", size: 24).foregroundStyle(Theme.textTertiary).padding(.bottom, 6)
            Text(verbatim: "No \(file.name) yet").font(.sectionTitle)
            Text(verbatim: file.kind == .personal
                ? "Notes only you need in this project. Loadout keeps the file out of git."
                : file.kind == .user ? "What Claude should know in every project: who you are, and how you like to work."
                : "What Claude should know about this project: commands, conventions, where things are.")
                .font(.body13).foregroundStyle(Theme.textSecondary)
            if hasAgents {
                Text("This project uses AGENTS.md. Claude stops reading that by itself once this file exists, so the new one brings it in.")
                    .font(.body13).foregroundStyle(Theme.textSecondary)
            }
            Button("Write one") { store.startEditing(file.url, template: template) }
                .buttonStyle(PushButtonStyle(kind: .primary))
                .padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 100)
    }

    @ViewBuilder private func adder(_ scroller: ScrollViewProxy) -> some View {
        if let text = newSection {
            VStack(alignment: .trailing, spacing: 8) {
                CodeBox(text: Binding(get: { text }, set: { newSection = $0 }), label: "New section", focusOnOpen: true, tallest: 320)
                HStack(spacing: 8) {
                    Button("Cancel") { newSection = nil }.buttonStyle(PushButtonStyle())
                    Button("Add section") { if store.addSection(text, to: file) { newSection = nil } }
                        .buttonStyle(PushButtonStyle(kind: .primary))
                        .keyboardShortcut("s")
                        .disabled(text.trimmingCharacters(in: CharacterSet(charactersIn: "# \n")).isEmpty)
                }
            }
            .id("adder")
        } else if file.kind != .agents && file.document.isFaithful {
            Button {
                newSection = "## "
                DispatchQueue.main.async { withAnimation(reduceMotion ? nil : Motion.reveal) { scroller.scrollTo("adder", anchor: .bottom) } }
            } label: {
                HStack(spacing: 6) {
                    Icon("lucide-plus", size: 14)
                    Text("Add a section")
                }
            }
            .buttonStyle(LinkButtonStyle())
        }
    }
}

/// Click it to read and edit it. The switch takes it out of what Claude sees, and the
/// text stays in the file.
private struct SectionCard: View {
    @ObservedObject var store: AppStore
    let file: InstructionFile
    let section: InstructionDocument.Section
    @State private var hovering = false

    private var draft: Draft? { store.draft(file.url, section: section) }
    private var canEdit: Bool { file.document.isFaithful }
    private var title: String { section.heading ?? (section.content.hasPrefix("---") ? "Which files it’s for" : "Start of the file") }

    var body: some View {
        Card {
            HStack(spacing: 10) {
                Button(action: toggleOpen) {
                    HStack(spacing: 10) {
                        Icon("lucide-chevron-right", size: 14)
                            .foregroundStyle(Theme.textSecondary)
                            .rotationEffect(.degrees(draft == nil ? 0 : 90))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: title).font(.body13Medium).foregroundStyle(section.on ? Theme.text : Theme.textSecondary)
                            if draft == nil, !section.preview.isEmpty {
                                Text(verbatim: section.preview).font(.small).foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 12)
                        Text(verbatim: "\(section.tokens.formatted()) tokens").font(.small).monospacedDigit().foregroundStyle(Theme.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(draft == nil ? "Opens it for editing" : "Closes it")
                if file.hasSwitches, section.heading != nil {
                    if section.canTurnOff || !section.on {
                        LoadoutSwitch(label: title, isOn: section.on) { store.set(section, in: file, on: $0) }
                            .help(section.on ? "Turn off. Claude no longer sees it, and the text stays in the file" : "Turn on")
                    } else {
                        Icon("lucide-lock", size: 13).foregroundStyle(Theme.textSecondary).frame(width: 30)
                            .help("This has a comment in it, so it can’t be turned off")
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(Rectangle().fill(hovering && draft == nil ? Theme.hover : .clear))
            .onHover { hovering = $0 }
            if let draft { editor(draft) }
        }
    }

    private func toggleOpen() {
        if let draft {
            // Only Cancel throws text away.
            if draft.text == section.content { store.discardDraft(file.url, section: section) }
        } else if canEdit {
            store.edit(file.url, section: section, original: section.content, text: section.content)
        }
    }

    private func editor(_ draft: Draft) -> some View {
        let changed = draft.text != section.content
        let isBlank = draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .trailing, spacing: 8) {
            CodeBox(
                text: Binding(get: { draft.text }, set: { store.updateDraft($0, in: file.url, section: section) }),
                label: title, focusOnOpen: true, tallest: 380
            )
            if changed {
                HStack(spacing: 8) {
                    Button("Cancel") { store.discardDraft(file.url, section: section) }.buttonStyle(PushButtonStyle())
                    Button(isBlank ? "Remove section" : "Save") { store.saveDraft(of: section, in: file) }
                        .buttonStyle(PushButtonStyle(kind: isBlank ? .danger : .primary))
                        .keyboardShortcut("s")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }
}
