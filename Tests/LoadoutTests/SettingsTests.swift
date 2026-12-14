import XCTest
@testable import Loadout

final class InstructionTests: XCTestCase {
    private let sample = """
    # Title

    Intro line.

    ## One
    - a **bold** point

    ### Deeper
    text

    ## Two
    ```sh
    ## not a heading
    ```

    <!-- a note
    ## hidden
    -->
    ## Three
    last
    """

    func testSplitsAtHeadingsAndPutsTheSameFileBack() {
        for text in [sample, sample + "\n", sample + "\n\n\n", "", "\n", "\n\n# A\n", "no headings", "---\npaths: a\n# x\n---\n# A\n",
                     "<!-- loadout:off\n## A\n-->", "<!-- loadout:off\n## A\n", "```\n## open fence", sample.replacingOccurrences(of: "\n", with: "\r\n")] {
            let document = InstructionDocument(text)
            XCTAssertEqual(document.text, text)
            XCTAssertTrue(document.isFaithful)
        }
        let document = InstructionDocument(sample)
        XCTAssertEqual(document.sections.map(\.heading), ["Title", "One", "Two", "Three"])
        XCTAssertEqual(document.sections[1].preview, "a bold point")
    }

    func testMixedLineEndingsAreLeftToTheTextEditor() {
        XCTAssertFalse(InstructionDocument("# A\r\n\n## B\n").isFaithful)
    }

    func testTurningASectionOffAndOnGivesTheSameFile() throws {
        for text in [sample, sample + "\n", sample.replacingOccurrences(of: "\n", with: "\r\n")] {
            var document = InstructionDocument(text)
            for id in [1, 3] {
                XCTAssertTrue(document.sections[id].canTurnOff)
                try document.set(id, on: false)
            }
            var again = InstructionDocument(document.text)
            XCTAssertEqual(again.sections.map(\.on), [true, false, true, false])
            XCTAssertEqual(again.sections.map(\.heading), document.sections.map(\.heading))
            XCTAssertTrue(again.isFaithful)
            for id in [1, 3] { try again.set(id, on: true) }
            XCTAssertEqual(again.text, text)
        }
    }

    func testAnOffSectionStartsItsCommentAtTheLineStart() throws {
        var document = InstructionDocument("# T\n\n## A\none\n\n## B\ntwo\n")
        try document.set(1, on: false)
        XCTAssertEqual(document.text, "# T\n\n<!-- loadout:off\n## A\none\n-->\n\n## B\ntwo\n")
    }

    func testASectionWithACommentEndingCannotBeTurnedOff() throws {
        var document = InstructionDocument("## A\nuse --> here\n## B\nfine\n")
        XCTAssertFalse(document.sections[0].canTurnOff)
        XCTAssertThrowsError(try document.set(0, on: false))
        try document.set(1, on: false)
        XCTAssertThrowsError(try document.replace(1, with: "## B\n-->"))
    }

    func testEditingOneSectionLeavesTheRest() throws {
        var document = InstructionDocument("# T\n\n## A\none\n\n## B\ntwo")
        try document.replace(1, with: "## A\nnew\n\n\n")
        XCTAssertEqual(document.text, "# T\n\n## A\nnew\n\n## B\ntwo")
        try document.replace(1, with: "  \n")
        XCTAssertEqual(document.text, "# T\n\n## B\ntwo")
        document.append("## C\nthree")
        XCTAssertEqual(document.text, "# T\n\n## B\ntwo\n\n## C\nthree\n")
        XCTAssertEqual(InstructionDocument(document.text).sections.map(\.heading), ["T", "B", "C"])
    }

    func testFindsTheFilesClaudeReads() throws {
        let f = try Fixture()
        let folder = f.paths.folder(f.project)
        func names() -> [String] { InstructionFile.find(f.paths, scope: .project(f.project)).filter { $0.text != nil }.map(\.name) }
        try f.write(folder.appendingPathComponent("AGENTS.md"), "agents")
        XCTAssertEqual(names(), ["AGENTS.md"])
        XCTAssertFalse(InstructionFile.find(f.paths, scope: .project(f.project))[0].hasSwitches)
        try f.write(folder.appendingPathComponent("CLAUDE.md"), "# A")
        try f.write(folder.appendingPathComponent(".claude/rules/web/css.md"), "# css")
        try f.write(folder.deletingLastPathComponent().appendingPathComponent("CLAUDE.md"), "# above")
        XCTAssertEqual(names(), ["CLAUDE.md", "rules/web/css.md", "work/CLAUDE.md"])
        try f.write(f.home.appendingPathComponent(".claude/CLAUDE.md"), "# me")
        XCTAssertEqual(InstructionFile.find(f.paths, scope: .allProjects).map(\.name), ["CLAUDE.md"])
    }
}

final class SettingsTests: XCTestCase {
    private func field(_ key: String) throws -> SettingField { try XCTUnwrap(SettingField.all.first { $0.key == key }) }

    func testKeysAreUnique() {
        XCTAssertEqual(Set(SettingField.all.map(\.key)).count, SettingField.all.count)
    }

    func testTheStrongestFileWins() throws {
        let f = try Fixture()
        let tips = try field("spinnerTipsEnabled")
        func at(_ layer: SettingsLayer) -> SettingsFiles.Resolved { SettingsFiles.load(f.paths, project: f.project).resolve(tips, at: layer) }
        XCTAssertEqual(at(.local), .init(value: .bool(true), source: nil, overriddenBy: nil))
        try f.writeJSON(f.paths.claudeSettings, ["spinnerTipsEnabled": false])
        XCTAssertEqual(at(.local), .init(value: .bool(false), source: .user, overriddenBy: nil))
        try f.writeJSON(f.paths.claudeLocal(f.project), ["spinnerTipsEnabled": true])
        XCTAssertEqual(at(.local), .init(value: .bool(true), source: .local, overriddenBy: nil))
        XCTAssertEqual(at(.shared), .init(value: .bool(false), source: .user, overriddenBy: .local))
    }

    func testAProjectCannotTurnOnModesOnlyTheUserFileMay() throws {
        let f = try Fixture()
        let mode = try field("permissions.defaultMode")
        try f.writeJSON(f.paths.claudeSettings, ["permissions": ["defaultMode": "plan"]])
        try f.writeJSON(f.paths.claudeLocal(f.project), ["permissions": ["defaultMode": "auto"]])
        XCTAssertEqual(SettingsFiles.load(f.paths, project: f.project).resolve(mode, at: .local).value, .text("plan"))
    }

    func testChangingOneSettingKeepsEverythingElse() throws {
        let f = try Fixture()
        let before: [String: Any] = ["permissions": ["allow": ["Bash(ls:*)"], "defaultMode": "auto"], "somethingNew": ["a": 1], "env": ["KEY": "v"]]
        try f.writeJSON(f.paths.claudeSettings, before)
        let mode = try field("permissions.defaultMode")
        try f.engine.setSetting(mode, to: .text("plan"), layer: .user, project: nil)
        var now = try readJSONObject(f.paths.claudeSettings)
        XCTAssertEqual((now["permissions"] as? [String: Any])?["defaultMode"] as? String, "plan")
        XCTAssertEqual((now["permissions"] as? [String: Any])?["allow"] as? [String], ["Bash(ls:*)"])
        XCTAssertNotNil(now["somethingNew"])
        try f.engine.setSetting(mode, to: .text("auto"), layer: .user, project: nil)
        now = try readJSONObject(f.paths.claudeSettings)
        XCTAssertTrue(NSDictionary(dictionary: now).isEqual(to: before))
    }

    func testResettingTheLastSettingRemovesTheProjectFile() throws {
        let f = try Fixture()
        try f.engine.setRules(.deny, ["Read(.env)"], layer: .local, project: f.project)
        try f.engine.setEnvironment("A", to: "1", layer: .local, project: f.project)
        XCTAssertEqual(SettingsFiles.load(f.paths, project: f.project).rules(.deny, in: .local), ["Read(.env)"])
        try f.engine.setRules(.deny, [], layer: .local, project: f.project)
        try f.engine.setEnvironment("A", to: nil, layer: .local, project: f.project)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.paths.claudeLocal(f.project).path))
    }

    func testBooleansStayBooleansAndNumbersNumbers() throws {
        let f = try Fixture()
        try f.engine.setSetting(try field("cleanupPeriodDays"), to: .number(1), layer: .user, project: nil)
        try f.engine.setSetting(try field("fastMode"), to: .bool(true), layer: .user, project: nil)
        let files = SettingsFiles.load(f.paths, project: nil)
        XCTAssertEqual(files.value(try field("cleanupPeriodDays"), in: .user), .number(1))
        XCTAssertEqual(files.value(try field("fastMode"), in: .user), .bool(true))
    }

    func testRules() {
        for rule in ["Bash", "Bash(npm run test:*)", "mcp__figma__*", "Read(./.env)", "WebFetch(domain:a.com)", "*"] { XCTAssertTrue(RuleList.isValid(rule), rule) }
        for rule in ["", "Bash(", "Bash()", "npm run", "(x)", "Bash)"] { XCTAssertFalse(RuleList.isValid(rule), rule) }
    }

    func testSavingAWholeFileStopsWhenItChangedMeanwhile() throws {
        let f = try Fixture()
        try f.engine.saveText("{\"a\": 1}\n", to: f.paths.claudeSettings, base: "{}")
        XCTAssertThrowsError(try f.engine.saveText("{}", to: f.paths.claudeSettings, base: "{}"))
        XCTAssertEqual(try String(contentsOf: f.paths.claudeSettings, encoding: .utf8), "{\"a\": 1}\n")
    }

    func testBrokenJSONSaysWhere() {
        XCTAssertNil(SettingsFiles.problem("{\"a\": 1}"))
        XCTAssertNil(SettingsFiles.problem(""))
        XCTAssertNotNil(SettingsFiles.problem("[1]"))
        XCTAssertEqual(SettingsFiles.problem("{\n  \"a\": 1,\n  \"b\": oops\n}"), "That isn’t valid JSON. Look at line 3.")
    }
}

@MainActor
final class EditingTests: XCTestCase {
    private let text = "# T\n\n## A\none\n\n## B\ntwo\n"

    private func open(_ f: Fixture) throws -> (AppStore, InstructionFile) {
        try f.write(f.paths.folder(f.project).appendingPathComponent("CLAUDE.md"), text)
        let store = AppStore(home: f.home, initialScope: .project(f.project))
        store.open(.instructions)
        return (store, try XCTUnwrap(store.instructionFiles.first))
    }

    private func onDisk(_ file: InstructionFile) throws -> String { try String(contentsOf: file.url, encoding: .utf8) }

    func testASwitchAndUndo() throws {
        let f = try Fixture()
        let (store, file) = try open(f)
        store.set(file.document.sections[1], in: file, on: false)
        XCTAssertEqual(store.instructionFiles.first?.document.sections.map(\.on), [true, false, true])
        store.undo()
        XCTAssertEqual(try onDisk(file), text)
    }

    func testSavingASectionKeepsAChangeMadeElsewhere() throws {
        let f = try Fixture()
        let (store, file) = try open(f)
        let section = file.document.sections[1]
        store.edit(file.url, section: section, original: section.content, text: "## A\nmine")
        XCTAssertTrue(store.hasUnsavedText)
        try f.write(file.url, "# T\n\n## New\nx\n\n## A\none\n\n## B\ntheirs\n")
        store.saveDraft(of: section, in: file)
        XCTAssertEqual(try onDisk(file), "# T\n\n## New\nx\n\n## A\nmine\n\n## B\ntheirs\n")
        XCTAssertFalse(store.hasUnsavedText)
    }

    func testSavingASectionThatChangedElsewhereKeepsTheDraft() throws {
        let f = try Fixture()
        let (store, file) = try open(f)
        let section = file.document.sections[1]
        store.edit(file.url, section: section, original: section.content, text: "## A\nmine")
        try f.write(file.url, "## A\ntheirs\n")
        store.saveDraft(of: section, in: file)
        XCTAssertEqual(try onDisk(file), "## A\ntheirs\n")
        XCTAssertNotNil(store.lastError)
        XCTAssertNotNil(store.draft(file.url, section: section))
    }

    func testGoingBackToTheInheritedValueClearsTheProjectsFile() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeSettings, ["spinnerTipsEnabled": false])
        let store = AppStore(home: f.home, initialScope: .project(f.project))
        store.open(.settings)
        let tips = try XCTUnwrap(SettingField.all.first { $0.key == "spinnerTipsEnabled" })
        store.set(tips, to: .bool(true))
        XCTAssertEqual(try readJSONObject(f.paths.claudeLocal(f.project))["spinnerTipsEnabled"] as? Bool, true)
        store.set(tips, to: .bool(false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.paths.claudeLocal(f.project).path))
        // The shared file says it out loud, because a teammate's own settings can differ.
        store.projectLayer = .shared
        store.set(tips, to: .bool(false))
        XCTAssertEqual(try readJSONObject(f.paths.claudeShared(f.project))["spinnerTipsEnabled"] as? Bool, false)
    }

    func testTheReloadPluginIsNotPutBackAfterItWasTurnedOff() throws {
        let f = try Fixture()
        try f.write(f.paths.stateFile, #"{"dismissedHints": ["reload"]}"#)
        let store = AppStore(home: f.home)
        store.setUpReloading()
        XCTAssertFalse(store.addonBusy)
    }

    func testRulesForSomeFilesAreNotCountedAsAlwaysLoaded() throws {
        let f = try Fixture()
        let rules = f.paths.folder(f.project).appendingPathComponent(".claude/rules")
        try f.write(rules.appendingPathComponent("a.md"), "---\npaths: src/**\n---\n# A\nx\n")
        try f.write(rules.appendingPathComponent("b.md"), "# B\npaths: no\n")
        let found = InstructionFile.find(f.paths, scope: .project(f.project)).filter { $0.name.hasPrefix("rules/") }
        XCTAssertEqual(found.map(\.isConditional), [true, false])
    }
}
