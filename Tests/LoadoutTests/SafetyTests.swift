import XCTest
@testable import Loadout

/// Loadout must never lose something it couldn't read.
final class SafetyTests: XCTestCase {
    func testCodexFileThatIsntTextIsLeftAlone() throws {
        let f = try Fixture()
        let bytes = Data("model = \"x\" # caf".utf8) + Data([0xE9, 0x0A])
        try f.write(f.paths.codexConfig, "")
        try bytes.write(to: f.paths.codexConfig)
        XCTAssertThrowsError(try f.engine.trustCodex(project: f.project))
        XCTAssertEqual(try Data(contentsOf: f.paths.codexConfig), bytes)
    }

    func testOneOddValueDoesntWipeTheOthers() throws {
        let f = try Fixture()
        try f.addSkill("notes")
        try f.writeJSON(f.paths.claudeSettings, [
            "enabledPlugins": ["a@m": true, "b@m": ["1.0.0"], "c@m": false],
            "skillOverrides": ["other": "off", "odd": 3],
        ])
        let plugin = Control(
            id: "a", harness: .claude, label: "a", target: .claudePlugin("a@m"), on: true, setUp: true, setHere: false, lock: nil
        )
        try f.engine.set(plugin, on: false, scope: .allProjects)
        let skill = try XCTUnwrap(f.inventory(.allProjects).skills.first { $0.key == "notes" })
        try f.engine.setSkill(skill, to: .off, scope: .allProjects)

        let settings = try f.settings(f.paths.claudeSettings)
        let plugins = try XCTUnwrap(settings["enabledPlugins"] as? [String: Any])
        XCTAssertEqual(plugins["a@m"] as? Bool, false)
        XCTAssertEqual(plugins["b@m"] as? [String], ["1.0.0"])
        XCTAssertEqual(plugins["c@m"] as? Bool, false)
        let skills = try XCTUnwrap(settings["skillOverrides"] as? [String: Any])
        XCTAssertEqual(skills["other"] as? String, "off")
        XCTAssertEqual(skills["odd"] as? Int, 3)
        XCTAssertEqual(skills["notes"] as? String, "off")
    }

    func testOneOddRuleDoesntWipeTheAllowlist() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["mcpServers": ["docs": ["type": "http", "url": "https://docs.test/mcp"]]])
        try f.writeJSON(f.paths.claudeSettings, ["allowedMcpServers": ["odd", ["serverName": "other"]]])
        let item = try XCTUnwrap(f.inventory(.allProjects).items[.claude]?.first { $0.name.lowercased().contains("docs") })
        try f.engine.setItem(item, on: true, scope: .allProjects)
        let allow = try XCTUnwrap(f.settings(f.paths.claudeSettings)["allowedMcpServers"] as? [Any])
        XCTAssertEqual(allow.count, 3)
        XCTAssertEqual(allow.first as? String, "odd")
    }

    func testDamagedStateKeepsWhatStillReadsAndACopy() throws {
        let f = try Fixture()
        let text = #"{"hiddenProjects":["/p"],"projectClients":{"/a":"1"},"clients":"oops"}"#
        try f.write(f.paths.stateFile, text)
        let (state, problem) = AppState.load(f.paths)
        XCTAssertEqual(state.hiddenProjects, ["/p"])
        XCTAssertEqual(state.projectClients, ["/a": "1"])
        XCTAssertEqual(state.clients, [])
        XCTAssertNotNil(problem)
        XCTAssertEqual(try String(contentsOf: f.paths.stateFile.appendingPathExtension("bad"), encoding: .utf8), text)
    }

    func testMissingStateIsntAProblem() throws {
        XCTAssertNil(AppState.load(try Fixture().paths).problem)
    }

    func testChoicesFollowTheListedSpelling() throws {
        let f = try Fixture()
        let other = (f.project as NSString).deletingLastPathComponent + "/APP"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: other), "This disk tells upper and lower case apart")
        var state = AppState()
        state.projectClients = [f.project: "dbiz", "/gone/Away": "x"]
        state.hiddenProjects = [f.project, other]
        state.selectedProject = f.project
        state.matchSpelling(to: [other, "/gone/away"])
        XCTAssertEqual(state.projectClients, [other: "dbiz", "/gone/Away": "x"], "Only the same folder counts")
        XCTAssertEqual(state.hiddenProjects, [other])
        XCTAssertEqual(state.selectedProject, other)

        state.projectClients = [f.project: "old", other: "new"]
        state.matchSpelling(to: [other])
        XCTAssertEqual(state.projectClients, [other: "new"])
    }

    func testChoicesFollowAMovedFolder() throws {
        let f = try Fixture()
        let fm = FileManager.default
        let work = f.root.appendingPathComponent("work").path
        for folder in ["Acme Projects/site", "Acme Projects/api", "a/twin", "b/twin", "Other/kept", "Other/own"] {
            try fm.createDirectory(atPath: work + "/" + folder, withIntermediateDirectories: true)
        }
        var state = AppState()
        state.projectClients = [work + "/site": "acme", work + "/twin": "x", work + "/gone": "y", work + "/own": "z", work + "/Other/own": "w"]
        state.extraProjects = [work + "/api", work + "/Acme Projects/site"]
        state.selectedProject = work + "/site"

        let moves = ProjectCatalog.moves(f.paths, state: state)
        XCTAssertEqual(moves, [work + "/site": work + "/Acme Projects/site", work + "/api": work + "/Acme Projects/api"],
                       "A name found twice, nowhere, or on a folder with choices of its own stays put")

        state.follow(moves)
        XCTAssertEqual(state.projectClients[work + "/Acme Projects/site"], "acme")
        XCTAssertNil(state.projectClients[work + "/site"])
        XCTAssertEqual(state.projectClients[work + "/twin"], "x")
        XCTAssertEqual(state.extraProjects, [work + "/Acme Projects/api", work + "/Acme Projects/site"])
        XCTAssertEqual(state.selectedProject, work + "/Acme Projects/site")

        try fm.createDirectory(atPath: work + "/lifted", withIntermediateDirectories: true)
        var lifted = AppState()
        lifted.hiddenProjects = [work + "/Other/lifted"]
        XCTAssertEqual(ProjectCatalog.moves(f.paths, state: lifted), [work + "/Other/lifted": work + "/lifted"], "Moved up a level")
    }

    func testASessionFindsItsProjectWhateverTheSpelling() {
        XCTAssertEqual(ProjectCatalog.owner(of: "/w/synacor/src", among: ["/w", "/w/Synacor"]), "/w", "An exact match wins")
        XCTAssertEqual(ProjectCatalog.owner(of: "/w/synacor/src", among: ["/w/Synacor", "/x"]), "/w/Synacor")
    }

    func testTargetedEditKeepsASaveThatLandsInBetween() throws {
        let f = try Fixture()
        var first = true
        try f.writer.editJSONTargeted(f.paths.claudeJson, { json in
            if first { try? f.write(f.paths.claudeJson, #"{"session":1}"#) }
            first = false
            json["mine"] = true
        }, inverse: { $0.removeValue(forKey: "mine") })
        let saved = try f.settings(f.paths.claudeJson)
        XCTAssertEqual(saved["session"] as? Int, 1)
        XCTAssertEqual(saved["mine"] as? Bool, true)
        try f.writer.undo(f.writer.finishChange())
        XCTAssertNil(try f.settings(f.paths.claudeJson)["mine"])
    }

    func testTargetedEditWithNothingToChangeDoesntWrite() throws {
        let f = try Fixture()
        let text = "{ \"b\":1,\"a\":2 }"
        try f.write(f.paths.claudeJson, text)
        try f.writer.editJSONTargeted(f.paths.claudeJson, { $0["a"] = 2 }, inverse: { _ in })
        XCTAssertEqual(try String(contentsOf: f.paths.claudeJson, encoding: .utf8), text)
        XCTAssertTrue(f.writer.finishChange().isEmpty)
    }

    func testWritingKeepsAPrivateFilePrivate() throws {
        let f = try Fixture()
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.paths.claudeJson.path)
        try f.writer.editJSON(f.paths.claudeJson) { $0["a"] = 1 }
        XCTAssertEqual(try fm.attributesOfItem(atPath: f.paths.claudeJson.path)[.posixPermissions] as? Int, 0o600)
        try f.writer.editJSON(f.paths.claudeLocal(f.project)) { $0["a"] = 1 }
        XCTAssertEqual(try fm.attributesOfItem(atPath: f.paths.claudeLocal(f.project).path)[.posixPermissions] as? Int, 0o644)
    }
}
