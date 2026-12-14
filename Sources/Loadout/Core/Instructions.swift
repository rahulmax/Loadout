import Foundation

/// A file of instructions Claude Code loads when a session starts.
struct InstructionFile: Identifiable, Equatable {
    enum Kind: Equatable {
        /// `~/.claude/CLAUDE.md` and `~/.claude/rules`.
        case user
        /// In the repo, so everyone who uses it gets it.
        case shared
        /// `CLAUDE.local.md`: one person's own.
        case personal
        /// A folder above the project.
        case above
        /// Only read when a project has no CLAUDE.md. Other tools read it too.
        case agents
    }

    let url: URL
    let name: String
    let kind: Kind
    /// Nil when there's no file yet.
    var text: String?

    var id: String { url.path }
    var document: InstructionDocument { InstructionDocument(text ?? "") }

    /// Other tools read AGENTS.md as it is, so a section commented out there would still reach them.
    var hasSwitches: Bool { kind != .agents && document.isFaithful }

    /// A rule with `paths` only loads once Claude works on a matching file.
    var isConditional: Bool {
        guard name.hasPrefix("rules/"), let start = document.sections.first?.content, start.hasPrefix("---\n") else { return false }
        return start.components(separatedBy: "\n").contains { $0.hasPrefix("paths:") }
    }

    /// Estimated, for what Claude gets once the sections that are off are gone.
    var tokens: Int { document.sections.filter(\.on).reduce(0) { $0 + $1.tokens } }

    static func find(_ paths: Paths, scope: Scope) -> [InstructionFile] {
        let fm = FileManager.default
        func file(_ url: URL, _ name: String, _ kind: Kind) -> InstructionFile {
            InstructionFile(url: url, name: name, kind: kind, text: try? String(contentsOf: url, encoding: .utf8))
        }
        func rules(_ folder: URL, _ kind: Kind) -> [InstructionFile] {
            // Not `enumerator(at:)`: it stops at a linked folder, which Claude Code follows.
            let found = (try? fm.subpathsOfDirectory(atPath: folder.resolvingSymlinksInPath().path)) ?? []
            return found.filter { $0.hasSuffix(".md") }.sorted().map { file(folder.appendingPathComponent($0), "rules/\($0)", kind) }
        }

        guard let project = scope.projectPath else {
            let main = paths.home.appendingPathComponent(".claude")
            var result = [file(main.appendingPathComponent("CLAUDE.md"), "CLAUDE.md", .user)] + rules(main.appendingPathComponent("rules"), .user)
            // Another login folder can have its own, or a link to the same one.
            var seen = Set(result.map { canonicalPath($0.url.path) })
            for profile in paths.otherProfiles {
                let others = [file(profile.configDir.appendingPathComponent("CLAUDE.md"), "CLAUDE.md in \(profile.id)", .user)]
                for other in others where other.text != nil && seen.insert(canonicalPath(other.url.path)).inserted { result.append(other) }
            }
            return result
        }

        let folder = paths.folder(project)
        let nested = file(folder.appendingPathComponent(".claude/CLAUDE.md"), ".claude/CLAUDE.md", .shared)
        let main = file(folder.appendingPathComponent("CLAUDE.md"), "CLAUDE.md", .shared)
        var result: [InstructionFile] = []
        if main.text != nil || nested.text == nil { result.append(main) }
        if nested.text != nil { result.append(nested) }
        result.append(file(folder.appendingPathComponent("CLAUDE.local.md"), "CLAUDE.local.md", .personal))
        result += rules(folder.appendingPathComponent(".claude/rules"), .shared)

        var above = folder.deletingLastPathComponent()
        while above.path.count > 1, above.path != paths.home.path {
            for name in ["CLAUDE.md", "CLAUDE.local.md"] {
                let found = file(above.appendingPathComponent(name), "\(above.lastPathComponent)/\(name)", .above)
                if found.text != nil { result.append(found) }
            }
            above.deleteLastPathComponent()
        }

        let agents = file(folder.appendingPathComponent("AGENTS.md"), "AGENTS.md", .agents)
        // Claude Code reads it only when no CLAUDE.md or CLAUDE.local.md applies.
        let hasOwn = result.contains { $0.text != nil && !$0.name.hasPrefix("rules/") }
        if agents.text != nil, !hasOwn { result.insert(agents, at: 0) }
        return result
    }
}

/// A markdown file split at its headings. A section that's off sits inside an HTML
/// comment, which Claude Code drops before Claude sees the file. So the text stays
/// where it was, and the file is still the only record of what's on.
struct InstructionDocument: Equatable {
    struct Section: Identifiable, Equatable {
        let id: Int
        /// Nil for text before the first heading.
        var heading: String?
        var level = 0
        /// Without the comment around it, or the blank lines after it.
        var content: String
        fileprivate var trailing: String
        var on = true

        /// A comment can't hold another comment.
        var canTurnOff: Bool { heading != nil && !content.contains("-->") }
        var tokens: Int { max(1, content.count / 4) }

        /// The first line under the heading, without its markdown.
        var preview: String {
            let lines = content.components(separatedBy: "\n").dropFirst(heading == nil ? 0 : 1)
            let first = lines.first { line in
                let plain = line.trimmingCharacters(in: .whitespaces)
                return !plain.isEmpty && !["```", "---", "|", "<!--"].contains(where: plain.hasPrefix)
            } ?? ""
            return first.trimmingCharacters(in: CharacterSet(charactersIn: " #>-*\t")).replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "`", with: "").replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
        }

        fileprivate var raw: String { on ? content + trailing : "\(InstructionDocument.open)\n\(content)\n-->\(trailing)" }
    }

    static let open = "<!-- loadout:off"

    private(set) var sections: [Section] = []
    private let windowsLines: Bool
    /// False when putting the parts back together wouldn't give the same file. It's then
    /// only edited as text.
    let isFaithful: Bool

    var text: String {
        let joined = sections.map(\.raw).joined()
        return windowsLines ? joined.replacingOccurrences(of: "\n", with: "\r\n") : joined
    }

    init(_ original: String) {
        windowsLines = original.contains("\r\n")
        let parsed = Self.parse(windowsLines ? original.replacingOccurrences(of: "\r\n", with: "\n") : original)
        sections = parsed
        let joined = parsed.map(\.raw).joined()
        isFaithful = (windowsLines ? joined.replacingOccurrences(of: "\n", with: "\r\n") : joined) == original
    }

    private static func parse(_ text: String) -> [Section] {
        guard !text.isEmpty else { return [] }
        let lines = text.components(separatedBy: "\n")
        // Most files are split at ##. One without any is split a level deeper.
        let found = headings(lines)
        let deepest = found.contains { $0.value.level == 2 } ? 2 : 3

        var sections: [Section] = []
        var current: [String] = []
        func finish(isLast: Bool) {
            guard !current.isEmpty else { return }
            let raw = current.joined(separator: "\n") + (isLast ? "" : "\n")
            current = []
            guard !raw.isEmpty else { return }
            sections.append(section(raw, id: sections.count))
        }
        var index = 0
        while index < lines.count {
            if lines[index] == open, let end = lines[index...].firstIndex(of: "-->") {
                finish(isLast: false)
                current = Array(lines[index...end])
                index = end + 1
                // Blank lines after it belong to it. Anything else starts something new.
                while index < lines.count, lines[index].isEmpty {
                    current.append("")
                    index += 1
                }
                finish(isLast: index == lines.count)
                continue
            }
            if let heading = found[index], heading.level <= deepest { finish(isLast: false) }
            current.append(lines[index])
            index += 1
        }
        finish(isLast: true)
        return sections
    }

    private static func section(_ raw: String, id: Int) -> Section {
        var body = raw
        var trailing = ""
        while body.hasSuffix("\n") {
            body.removeLast()
            trailing += "\n"
        }
        var on = true
        if body.hasPrefix("\(open)\n"), body.hasSuffix("\n-->"), body.count >= open.count + 5 {
            on = false
            body = String(body.dropFirst(open.count + 1).dropLast(4))
        }
        let lines = body.components(separatedBy: "\n")
        let heading = headings(lines)[0]
        return Section(id: id, heading: heading?.title, level: heading?.level ?? 0, content: body, trailing: trailing, on: on)
    }

    /// Line number → heading, leaving out code blocks, comments and front matter.
    private static func headings(_ lines: [String]) -> [Int: (level: Int, title: String)] {
        var result: [Int: (level: Int, title: String)] = [:]
        var fence: String?
        var inComment = false
        var start = 0
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { start = end + 1 }
        for index in lines.indices.dropFirst(start) {
            let line = lines[index]
            let plain = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if plain.hasPrefix(open), plain.allSatisfy({ $0 == open.first }) { fence = nil }
                continue
            }
            if inComment {
                if line.contains("-->") { inComment = false }
                continue
            }
            if plain.hasPrefix("```") || plain.hasPrefix("~~~") {
                fence = String(plain.prefix { $0 == plain.first })
                continue
            }
            // A section that's off is read too, so the split stays the same either way.
            if plain.hasPrefix("<!--"), line != open {
                inComment = !plain.contains("-->")
                continue
            }
            let marks = line.prefix { $0 == "#" }.count
            guard (1...6).contains(marks), line.dropFirst(marks).first == " " else { continue }
            let title = line.dropFirst(marks).trimmingCharacters(in: CharacterSet(charactersIn: " #"))
            if !title.isEmpty { result[index] = (marks, title.replacingOccurrences(of: "`", with: "")) }
        }
        return result
    }

    // MARK: Changing it

    enum Problem: LocalizedError {
        case comment

        var errorDescription: String? {
            "This section has a comment ending (-->) in it, so it can’t be turned off. Take that out first."
        }
    }

    /// The same section in this copy of the file, which may have moved.
    func find(_ section: Section) -> Int? {
        let same = sections.filter { $0.content == section.content }
        return (same.first { $0.id == section.id } ?? same.first)?.id
    }

    mutating func set(_ id: Int, on: Bool) throws {
        guard let index = sections.firstIndex(where: { $0.id == id }) else { return }
        if !on && !sections[index].canTurnOff { throw Problem.comment }
        sections[index].on = on
    }

    /// Blank text takes the section out.
    mutating func replace(_ id: Int, with text: String) throws {
        guard let index = sections.firstIndex(where: { $0.id == id }) else { return }
        let content = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .newlines)
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            sections.remove(at: index)
            return
        }
        if !sections[index].on && content.contains("-->") { throw Problem.comment }
        sections[index].content = content
        if sections[index].trailing.isEmpty { sections[index].trailing = "\n" }
    }

    mutating func append(_ text: String) {
        let content = text.trimmingCharacters(in: .newlines)
        guard !content.isEmpty else { return }
        if let last = sections.indices.last {
            let missing = 2 - sections[last].trailing.count
            if missing > 0 { sections[last].trailing += String(repeating: "\n", count: missing) }
        }
        sections.append(Section(id: (sections.map(\.id).max() ?? -1) + 1, heading: nil, content: content, trailing: "\n"))
    }
}
