import XCTest
@testable import Loadout

private let figma = "https://mcp.figma.com/mcp"
private let figmaKey = "url:https://mcp.figma.com/*"

private extension Fixture {
    func item(_ name: String, _ scope: Scope, _ harness: Harness = .claude) throws -> ToolItem {
        let items = try inventory(scope).items[harness] ?? []
        return try XCTUnwrap(items.first { $0.name == name }, "No row \(name) in \(items.map(\.name))")
    }

    /// Two Figma logins, and everything off globally.
    func twoLogins() throws {
        try writeJSON(paths.claudeJson, ["mcpServers": [
            "figma": ["type": "http", "url": figma],
            "figma-dbiz": ["type": "http", "url": figma],
        ]])
        try writeJSON(paths.claudeSettings, ["allowedMcpServers": []])
        engine.state.loginLabels["figma-dbiz"] = LoginLabel(label: "DBiz", service: "Figma")
    }

    func denied(_ project: String) throws -> [[String: String]] {
        try settings(paths.claudeLocal(project))["deniedMcpServers"] as? [[String: String]] ?? []
    }
}

final class LoginTests: XCTestCase {
    func testAddingALoginKeepsOtherProjectsOnTheirOwn() throws {
        let f = try Fixture()
        try f.twoLogins()
        let scope = Scope.project(f.project)
        try f.engine.setItem(try f.item("Figma", scope), on: true, scope: scope)
        try f.engine.pickLogin("figma", key: figmaKey, project: f.project)
        let control = try f.item("Figma", scope).controls[0]
        guard case .claudeServer(let ref) = control.target else { return XCTFail("Not a Claude server") }

        try f.engine.addLoginEntry("figma-client-b", ref: ref, in: f.paths)
        XCTAssertEqual(try f.item("Figma", scope).controls[0].liveNames, ["figma"])
        XCTAssertTrue(try f.denied(f.project).contains(["serverName": "figma-client-b"]))
    }

    func testAddingALoginLeavesMcpDisablesAndCancellingTakesItsBlocksBack() throws {
        let f = try Fixture()
        try f.twoLogins()
        let scope = Scope.project(f.project)
        try f.engine.setItem(try f.item("Figma", scope), on: true, scope: scope)
        try f.engine.pickLogin("figma", key: figmaKey, project: f.project)
        let deniedBefore = try f.denied(f.project)
        try f.writer.editJSON(f.paths.claudeJson) { json in
            json["projects"] = [f.project: ["disabledMcpServers": ["figma"]]]
        }
        let control = try f.item("Figma", scope).controls[0]
        guard case .claudeServer(let ref) = control.target else { return XCTFail("Not a Claude server") }

        let blocked = try f.engine.addLoginEntry("figma-client-b", ref: ref, in: f.paths)
        XCTAssertEqual(blocked, [f.project])
        let projects = try f.settings(f.paths.claudeJson)["projects"] as? [String: [String: Any]]
        XCTAssertEqual(projects?[f.project]?["disabledMcpServers"] as? [String], ["figma"], "/mcp's choice stays")

        try f.engine.removeLoginEntry("figma-client-b", in: f.paths, unblock: blocked)
        XCTAssertEqual(try f.denied(f.project), deniedBefore)
    }

    func testClientLoginIsTheOnlyOneThatConnects() throws {
        let f = try Fixture()
        try f.twoLogins()
        var client = Client(name: "DBiz")
        client.logins[figmaKey] = "figma-dbiz"
        f.engine.state.clients = [client]
        try f.engine.assign(f.project, to: client.id)

        let scope = Scope.project(f.project)
        try f.engine.setItem(try f.item("Figma", scope), on: true, scope: scope)
        let on = try f.item("Figma", scope)
        XCTAssertTrue(on.on)
        XCTAssertEqual(on.controls[0].liveNames, ["figma-dbiz"])
        XCTAssertEqual(on.login?.chip, "DBiz")
        XCTAssertEqual(on.login?.pickedHere, false)
        XCTAssertEqual(try f.denied(f.project), [["serverName": "figma"]])
    }

    func testProjectPickBeatsTheClientAndCanGoBack() throws {
        let f = try Fixture()
        try f.twoLogins()
        var client = Client(name: "DBiz")
        client.logins[figmaKey] = "figma-dbiz"
        f.engine.state.clients = [client]
        try f.engine.assign(f.project, to: client.id)
        let scope = Scope.project(f.project)
        try f.engine.setItem(try f.item("Figma", scope), on: true, scope: scope)

        try f.engine.pickLogin("figma", key: figmaKey, project: f.project)
        XCTAssertEqual(try f.item("Figma", scope).controls[0].liveNames, ["figma"])
        XCTAssertEqual(try f.item("Figma", scope).login?.pickedHere, true)

        try f.engine.pickLogin("figma-dbiz", key: figmaKey, project: f.project)
        XCTAssertNil(f.engine.state.projectLogins[f.project], "Same as the client, so not a choice of its own")
        XCTAssertEqual(try f.item("Figma", scope).controls[0].liveNames, ["figma-dbiz"])
    }

    func testChangingTheClientLoginReachesItsProjects() throws {
        let f = try Fixture()
        try f.twoLogins()
        let client = Client(name: "DBiz")
        f.engine.state.clients = [client]
        try f.engine.assign(f.project, to: client.id)
        let scope = Scope.project(f.project)
        try f.engine.setItem(try f.item("Figma", scope), on: true, scope: scope)
        XCTAssertEqual(try f.item("Figma", scope).controls[0].liveNames, ["figma", "figma-dbiz"])

        try f.engine.setClientLogin("figma", key: figmaKey, client: client.id)
        XCTAssertEqual(try f.item("Figma", scope).controls[0].liveNames, ["figma"])
        try f.engine.assign(f.project, to: nil)
        XCTAssertEqual(try f.denied(f.project), [], "Leaving the client drops its login rule")
    }

    func testPickingALoginNeverTurnsTheServiceOn() throws {
        let f = try Fixture()
        try f.twoLogins()
        try f.engine.pickLogin("figma", key: figmaKey, project: f.project)
        XCTAssertFalse(try f.item("Figma", .project(f.project)).on)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.paths.claudeLocal(f.project).path))
    }

    /// The client's login exists, but not in the Claude login this project opens with.
    func testMissingLoginNeverFallsBackToAnotherAccount() throws {
        let f = try Fixture()
        try f.twoLogins()
        let scope = Scope.project(f.project)
        f.engine.state.projectLogins[f.project] = [figmaKey: "figma-lektra"]
        try f.engine.setItem(try f.item("Figma", scope), on: true, scope: scope)
        let item = try f.item("Figma", scope)
        XCTAssertFalse(item.on)
        XCTAssertEqual(item.alert, .signIn("figma-lektra"))
    }

    func testOffThenOnKeepsTheLogin() throws {
        let f = try Fixture()
        try f.twoLogins()
        let scope = Scope.project(f.project)
        f.engine.state.projectLogins[f.project] = [figmaKey: "figma-dbiz"]
        try f.engine.setItem(try f.item("Figma", scope), on: true, scope: scope)
        try f.engine.setItem(try f.item("Figma", scope), on: false, scope: scope)
        XCTAssertFalse(try f.item("Figma", scope).on)
        XCTAssertEqual(try f.denied(f.project), [["serverUrl": "https://mcp.figma.com/*"]])
        try f.engine.setItem(try f.item("Figma", scope), on: true, scope: scope)
        XCTAssertEqual(try f.item("Figma", scope).controls[0].liveNames, ["figma-dbiz"])
    }

    func testNewLoginCopiesHowTheServiceSignsIn() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["other": 1, "mcpServers": [
            "slack": ["type": "http", "url": "https://mcp.slack.com/mcp", "oauth": ["clientId": "abc"]],
        ]])
        guard case .claudeServer(let ref) = try f.item("Slack", .allProjects).controls[0].target else { return XCTFail() }
        let name = f.engine.state.entryName(service: "Slack", label: "DBiz & Co", taken: ["slack"])
        XCTAssertEqual(name, "slack-dbiz-co")
        try f.engine.addLoginEntry(name, ref: ref, in: f.paths)
        let json = try f.settings(f.paths.claudeJson)
        let servers = try XCTUnwrap(json["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual((servers["slack-dbiz-co"]?["oauth"] as? [String: String])?["clientId"], "abc")
        XCTAssertNotNil(servers["slack"])
        XCTAssertEqual(json["other"] as? Int, 1)
        try f.engine.removeLoginEntry(name, in: f.paths)
        XCTAssertNil((try f.settings(f.paths.claudeJson)["mcpServers"] as? [String: Any])?["slack-dbiz-co"])
    }

    func testTokenServersOfferNoLogins() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["mcpServers": [
            "strapi": ["url": "https://strapi.example/mcp", "headers": ["Authorization": "x"]],
        ]])
        f.engine.state.connectorStatus = ["strapi": "Failed to connect — Server rejected the configured Authorization header (HTTP 401)"]
        let item = try f.item("Strapi", .allProjects)
        XCTAssertNil(item.login)
        XCTAssertEqual(item.alert?.label, "Token rejected")
    }

    func testExpiredIsToldApartFromNeverSignedIn() throws {
        let f = try Fixture()
        try f.twoLogins()
        f.engine.state.connectorStatus = ["figma": "Needs authentication", "figma-dbiz": "Needs authentication"]
        f.engine.state.connectedOnce = ["figma-dbiz"]
        f.engine.state.projectLogins[f.project] = [figmaKey: "figma-dbiz"]
        XCTAssertEqual(try f.item("Figma", .project(f.project)).alert, .expired("figma-dbiz"))
        f.engine.state.projectLogins[f.project] = [figmaKey: "figma"]
        XCTAssertEqual(try f.item("Figma", .project(f.project)).alert, .signIn("figma"))
    }
}

final class SignInTests: XCTestCase {
    func testFindsTheAddressOnceItsWhole() {
        let link = "https://x.example/authorize?a=1&b=2"
        let start = "Visit this URL:\r\n  \u{1B}]8;;\(link)\u{07}\u{1B}[94m"
        XCTAssertNil(SignIn.link(in: start + "https://x.example/auth"))
        XCTAssertEqual(SignIn.link(in: start + link + "\u{1B}[39m\u{1B}]8;;\u{07}\r\nWaiting")?.absoluteString, link)
    }

    func testCommandAllowsOnlyThatServer() {
        let command = SignIn.command(Paths(home: URL(fileURLWithPath: "/h")), name: "it's", url: figma)
        XCTAssertTrue(command.contains(#"{"allowedMcpServers":[{"serverUrl":"https://mcp.figma.com/*"}]}"#))
        XCTAssertTrue(command.hasSuffix(#"--no-browser 'it'\''s'"#))
    }
}

final class ClaudeCommandTests: XCTestCase {
    func testFixtureHomeNeverRunsAgainstTheRealOne() throws {
        let f = try Fixture()
        XCTAssertEqual(ClaudeCommand.prefix(f.paths), "CLAUDE_CONFIG_DIR=\(shellQuote(f.paths.home.path + "/.claude")) claude")
        let real = Paths(home: FileManager.default.homeDirectoryForCurrentUser)
        XCTAssertEqual(ClaudeCommand.prefix(real), "env -u CLAUDE_CONFIG_DIR claude")
    }
}

final class LinkedFileTests: XCTestCase {
    func testWritesThroughARelativeLinkAndKeepsIt() throws {
        let f = try Fixture()
        let real = f.paths.home.appendingPathComponent("dotfiles/settings.json")
        try f.writeJSON(real, ["allowedMcpServers": []])
        let link = f.paths.claudeSettings
        try? FileManager.default.removeItem(at: link)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "../dotfiles/settings.json")

        let writer = ConfigWriter()
        try writer.editJSON(link) { $0["seen"] = true }
        XCTAssertEqual(try f.settings(real)["seen"] as? Bool, true)
        try writer.editJSONTargeted(link, { $0["twice"] = true }, inverse: { $0["twice"] = nil })
        XCTAssertEqual(try f.settings(real)["twice"] as? Bool, true)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "../dotfiles/settings.json")
        let left = try FileManager.default.contentsOfDirectory(atPath: real.deletingLastPathComponent().path)
        XCTAssertEqual(left, ["settings.json"])
    }
}

final class RevertTests: XCTestCase {
    func testUndoLeavesWhatCameAfterAlone() {
        var before = AppState()
        before.selectedProject = "/a"
        before.projectLogins = ["/a": ["figma": "one"]]
        var after = before
        after.projectLogins["/b"] = ["figma": "two"]
        after.extraProjects = ["/b"]

        var now = after
        now.selectedProject = "/c"
        now.extraProjects.append("/c")
        now.connectorStatus = ["figma": "Connected"]
        now.loginLabels["figma-dbiz"] = LoginLabel(label: "DBiz", service: "Figma")
        now.projectLogins["/c"] = ["slack": "three"]
        now.revert(from: before, to: after)

        XCTAssertEqual(now.projectLogins, ["/a": ["figma": "one"], "/c": ["slack": "three"]])
        XCTAssertEqual(now.extraProjects, ["/c"])
        XCTAssertEqual(now.selectedProject, "/c")
        XCTAssertEqual(now.connectorStatus, ["figma": "Connected"])
        XCTAssertEqual(now.loginLabels.count, 1)
        XCTAssertTrue(after.choicesDiffer(from: before))
        XCTAssertFalse(before.choicesDiffer(from: before))
    }
}

final class ProfileTests: XCTestCase {
    private func addProfile(_ f: Fixture, _ name: String, json: [String: Any], shared: Bool = true) throws {
        let dir = f.home.appendingPathComponent(name)
        try f.writeJSON(dir.appendingPathComponent(".claude.json"), json)
        let settings = dir.appendingPathComponent("settings.json")
        if shared {
            try FileManager.default.createSymbolicLink(at: settings, withDestinationURL: f.paths.claudeSettings)
        } else {
            try f.write(settings, "{}")
        }
    }

    private func use(_ f: Fixture, _ paths: Paths, at date: Date) throws {
        let name = f.project.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
        let dir = paths.claudeSessions.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: dir.path)
    }

    func testPluginsSyncedFromClaudeAreListedForTheirLogin() throws {
        let f = try Fixture()
        func sync(_ login: String, _ plugin: String) throws {
            let folder = f.paths.syncedPlugins.appendingPathComponent("org-\(login)_user-\(login)/\(plugin)")
            try f.writeJSON(folder.appendingPathComponent(".claude-plugin/plugin.json"), ["name": plugin])
        }
        func account(_ login: String) -> [String: Any] {
            ["oauthAccount": ["organizationUuid": "org-\(login)", "accountUuid": "user-\(login)"]]
        }
        try f.writeJSON(f.paths.claudeSettings, [:])
        try f.writeJSON(f.paths.claudeJson, account("main"))
        try addProfile(f, ".claude-work", json: account("work"))
        try sync("main", "table-design")
        try sync("work", "motion-design")
        try sync("stranger", "not-mine")

        let scope = Scope.project(f.project)
        let here = try f.inventory(scope).items[.claude]?.listed ?? []
        XCTAssertEqual(here.map(\.id), ["claude.plugin.table-design@synced"])
        XCTAssertTrue(here[0].on, "Claude Code loads these unless they're switched off")
        XCTAssertEqual(try f.inventory(.allProjects).items[.claude]?.listed.count, 2, "The global switch covers every login")

        try f.engine.setItem(here[0], on: false, scope: .allProjects)
        XCTAssertEqual(try f.settings(f.paths.claudeSettings)["enabledPlugins"] as? [String: Bool], ["table-design@synced": false])
        XCTAssertFalse(try XCTUnwrap(f.inventory(scope).items[.claude]?.listed.first).on)
    }

    func testChromeIsOnInGlobalOnlyWhenEveryLoginHasIt() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, [ClaudeBuiltin.chromeDefaultKey: true])
        try addProfile(f, ".claude-work", json: [:])
        func chrome() throws -> ToolItem {
            try XCTUnwrap((try f.inventory(.allProjects).items[.claude] ?? []).first { $0.id == "claude.builtin.claude-in-chrome" })
        }
        XCTAssertFalse(try chrome().on)
        try f.engine.setItem(try chrome(), on: true, scope: .allProjects)
        XCTAssertTrue(try chrome().on)
        let work = try XCTUnwrap(f.paths.otherProfiles.first)
        XCTAssertEqual(try f.settings(f.paths.using(work).claudeJson)[ClaudeBuiltin.chromeDefaultKey] as? Bool, true)
    }

    func testProjectReadsTheLoginItWasLastOpenedWith() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["mcpServers": ["alpha": ["url": "https://alpha.example/mcp"]]])
        try addProfile(f, ".claude-work", json: ["mcpServers": ["beta": ["url": "https://beta.example/mcp"]]])
        try addProfile(f, ".claude-own", json: [:], shared: false)
        XCTAssertEqual(f.paths.otherProfiles.map(\.id), [".claude-work"], "One with its own settings isn't Loadout's to switch")

        let work = try XCTUnwrap(f.paths.otherProfiles.first)
        try use(f, f.paths, at: Date(timeIntervalSince1970: 100))
        try use(f, f.paths.using(work), at: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(try f.inventory(.project(f.project)).items[.claude]?.listed.map(\.name), ["Beta"])
        try use(f, f.paths, at: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(try f.inventory(.project(f.project)).items[.claude]?.listed.map(\.name), ["Alpha"])
    }

    func testOpenSessionsSkipDeadOnes() throws {
        let f = try Fixture()
        for (pid, stamp) in [(11, 1000), (12, 3000), (13, 2000)] {
            try f.writeJSON(f.paths.openSessions.appendingPathComponent("\(pid).json"), [
                "pid": pid, "sessionId": "s\(pid)", "cwd": "/w/\(pid)", "updatedAt": stamp, "kind": "interactive",
            ])
        }
        XCTAssertEqual(OpenSessions.load(f.paths, isAlive: { $0 != 12 }).map(\.id), ["s13", "s11"])
    }
}

final class StateTests: XCTestCase {
    func testTheAppAndTheCommandKeepEachOthersSaves() throws {
        let f = try Fixture()
        var first = AppState()
        first.linkedProjects = ["/a"]
        try first.save(f.paths)
        var app = AppState.load(f.paths).state
        var command = AppState.load(f.paths).state

        command.antigravityOff[f.project] = ["alpha": .init(url: "https://alpha.example/mcp", command: nil, args: [])]
        command.linkedProjects.append("/b")
        try command.save(f.paths)
        app.harnesses["codex"] = true
        app.linkedProjects.removeAll { $0 == "/a" }
        try app.save(f.paths)

        let saved = AppState.load(f.paths).state
        XCTAssertEqual(saved.antigravityOff[f.project]?["alpha"]?.url, "https://alpha.example/mcp", "The command's save stays")
        XCTAssertEqual(saved.harnesses["codex"], true)
        XCTAssertEqual(saved.linkedProjects, ["/b"])
        XCTAssertNotNil(app.antigravityOff[f.project], "The app takes it in as it saves")

        var reader = AppState.load(f.paths).state
        command.harnesses["cursor"] = false
        try command.save(f.paths)
        reader.refresh(f.paths)
        XCTAssertEqual(reader.harnesses["cursor"], false)
        XCTAssertEqual(reader.harnesses["codex"], true)
    }

    func testStateFromAnOlderVersionStillLoads() throws {
        let f = try Fixture()
        try f.write(f.paths.stateFile, #"{"harnesses":{"codex":false},"migrationBackup":"/b.json","extraProjects":["/p"],"presets":[]}"#)
        let state = AppState.load(f.paths).state
        XCTAssertEqual(state.migrationBackup, "/b.json")
        XCTAssertEqual(state.extraProjects, ["/p"])
        XCTAssertEqual(state.harnesses, ["codex": false])
        XCTAssertTrue(state.clients.isEmpty)
    }
}

final class RowTests: XCTestCase {
    func testPluginAllowsItsOwnServer() throws {
        let f = try Fixture()
        try f.addPlugin("vercel@m", server: ["url": "https://mcp.vercel.com"])
        try f.writeJSON(f.paths.claudeSettings, ["allowedMcpServers": [], "enabledPlugins": ["vercel@m": false]])
        let scope = Scope.project(f.project)
        XCTAssertEqual(try f.inventory(scope).items[.claude]?.listed.map(\.kind), [.plugin], "Its server isn't a row of its own")
        try f.engine.setItem(try f.item("Vercel", scope), on: true, scope: scope)
        let on = try f.item("Vercel", scope)
        XCTAssertTrue(on.on)
        XCTAssertNil(on.alert)
        XCTAssertEqual(on.companions[0].liveNames, ["plugin:vercel:vercel"])
    }

    func testPluginOnWithItsServerBlockedSaysSo() throws {
        let f = try Fixture()
        try f.addPlugin("vercel@m", server: ["url": "https://mcp.vercel.com"])
        try f.writeJSON(f.paths.claudeSettings, ["allowedMcpServers": [], "enabledPlugins": ["vercel@m": true]])
        XCTAssertEqual(try f.item("Vercel", .allProjects).alert, .blocked)
    }

    func testServersOfOneProductShareARow() throws {
        let f = try Fixture()
        var servers: [String: Any] = ["pencil": ["command": "pencil"]]
        for name in ["excel", "library", "memory"] { servers["jnaara-\(name)"] = ["command": "jnaara", "args": [name]] }
        try f.writeJSON(f.paths.claudeJson, ["mcpServers": servers])
        try f.writeJSON(f.paths.claudeSettings, ["allowedMcpServers": []])
        let row = try f.item("Jnaara, 3 servers", .allProjects)
        try f.engine.setItem(row, on: true, scope: .allProjects)
        XCTAssertFalse(try f.item("Jnaara, 3 servers", .allProjects).partly)
        XCTAssertFalse(try f.item("Pencil", .allProjects).on)
    }

    func testConnectorsNeverSignedInAreDormant() throws {
        let f = try Fixture()
        f.engine.state.connectors = ["claude.ai Linear": "https://mcp.linear.app/mcp", "claude.ai Gmail": "https://gmailmcp.googleapis.com/mcp/v1"]
        f.engine.state.connectorStatus = ["claude.ai Linear": "Needs authentication", "claude.ai Gmail": "Connected"]
        XCTAssertTrue(try f.item("Linear", .allProjects).dormant)
        XCTAssertFalse(try f.item("Gmail", .allProjects).dormant)
    }

    func testClaudeServerCanBeAddedToCodexFromItsRow() throws {
        let f = try Fixture()
        try f.twoLogins()
        try f.write(f.paths.codexConfig, "[projects.\"\(f.project)\"]\ntrust_level = \"trusted\"\n")
        let scope = Scope.project(f.project)
        let row = try f.item("Figma", scope, .codex)
        XCTAssertFalse(row.on)
        try f.engine.setItem(row, on: true, scope: scope)
        XCTAssertTrue(try f.item("Figma", scope, .codex).on)
    }
}

final class GlobalOffTests: XCTestCase {
    private func fixture() throws -> Fixture {
        let f = try Fixture()
        try f.twoLogins()
        try f.addPlugin("helper@m")
        try f.addSkill("keep-me")
        try f.addSkill("drop-me")
        try f.writeJSON(f.paths.claudeSettings, [
            "model": "x", "allowedMcpServers": [["serverUrl": "https://mcp.figma.com/*"]], "enabledPlugins": ["helper@m": true],
        ])
        return f
    }

    func testProjectsKeepWhatTheyHadAndNewOnesStartEmpty() throws {
        let f = try fixture()
        let scope = Scope.project(f.project)
        let before = LoadedSet(try f.inventory(scope))
        XCTAssertEqual(before.servers, ["figma", "figma-dbiz"])
        let summary = try GlobalOff.apply(f.engine, keep: ["skill.keep-me"], projects: [f.project])
        XCTAssertEqual(summary, GlobalOff.Summary(turnedOff: 3, projects: 1))
        XCTAssertEqual(LoadedSet(try f.inventory(scope)), before, "Nothing changes in a project that's in use")

        let other = f.root.appendingPathComponent("work/new").path
        try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
        let fresh = LoadedSet(try f.inventory(.project(other)))
        XCTAssertTrue(fresh.servers.isEmpty)
        XCTAssertTrue(fresh.plugins.isEmpty)
        XCTAssertEqual(fresh.skills, ["keep-me": .on, "drop-me": .off])
    }

    func testRestorePutsTheSwitchesBack() throws {
        let f = try fixture()
        let global = LoadedSet(try f.inventory(.allProjects))
        try _ = GlobalOff.apply(f.engine, keep: [], projects: [f.project])
        XCTAssertNotEqual(LoadedSet(try f.inventory(.allProjects)), global)
        try f.writer.editJSON(f.paths.claudeSettings) { $0["model"] = "y" }
        try GlobalOff.restore(f.engine)
        XCTAssertEqual(LoadedSet(try f.inventory(.allProjects)), global)
        XCTAssertEqual(try f.settings(f.paths.claudeSettings)["model"] as? String, "y", "Later changes stay")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.paths.claudeLocal(f.project).path))
        XCTAssertNil(f.engine.state.globalOffBackup)
    }

    func testLinkedProjectsOutsideTheKeptListLoseTheirLinks() throws {
        let f = try fixture()
        f.engine.state.harnesses["codex"] = true
        let scope = Scope.project(f.project)
        let skill = try XCTUnwrap(try f.inventory(scope).skills.first { $0.key == "drop-me" })
        try f.engine.setSkill(skill, to: .on, scope: scope)
        try FileManager.default.removeItem(at: f.paths.claudeLocal(f.project))
        let link = f.paths.agentSkills(f.project).appendingPathComponent("drop-me")
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))

        try _ = GlobalOff.apply(f.engine, keep: [], projects: [])
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
        try GlobalOff.restore(f.engine)
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path), "Restore brings the link back")
    }

    func testUndoPutsEveryFileBack() throws {
        let f = try fixture()
        let original = try Data(contentsOf: f.paths.claudeSettings)
        try _ = GlobalOff.apply(f.engine, keep: [], projects: [f.project])
        try f.writer.undo(f.writer.finishChange())
        XCTAssertEqual(try Data(contentsOf: f.paths.claudeSettings), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.paths.claudeLocal(f.project).path))
    }
}

final class ReloadTests: XCTestCase {
    private func set(_ servers: Set<String>, _ plugins: Set<String> = [], _ skills: [String: SkillOverride] = [:]) -> LoadedSet {
        var set = LoadedSet()
        set.servers = servers
        set.plugins = plugins
        set.skills = skills
        return set
    }

    func testOnlyWhatClaudeCodeMissesIsRun() throws {
        XCTAssertNil(ReloadRequest.between(set(["a"]), set(["a"]), id: "1"))
        // New servers and skills arrive by themselves, so there's nothing to run.
        XCTAssertEqual(ReloadRequest.between(set(["a"]), set(["a", "b"]), id: "1")?.run, [])
        XCTAssertEqual(ReloadRequest.between(set([], [], ["s": .on]), set([], [], ["s": .off]), id: "1")?.run, [])
        let swap = try XCTUnwrap(ReloadRequest.between(set(["figma-a"]), set(["figma-b"]), id: "1"))
        XCTAssertEqual(swap.run, [.init(command: "mcp", args: "disable figma-a")])
        XCTAssertEqual(swap.disabled, ["figma-a"])
    }

    func testPluginServerLeavesWithItsPlugin() {
        let request = ReloadRequest.between(set(["plugin:v:v", "claude.ai Slack"], ["v@m"]), set([]), id: "1")
        XCTAssertEqual(request?.run, [.init(command: "mcp", args: "disable claude.ai Slack"), .init(command: "reload-plugins", args: "")])
    }

    func testInboxRoundTripAndPrune() throws {
        let f = try Fixture()
        let inbox = ReloadInbox(folder: ReloadAddon.inbox(f.paths))
        try inbox.send(ReloadRequest(id: "7", run: []), to: "s1")
        try f.write(inbox.folder.appendingPathComponent("s1.done"), "7\n")
        try f.write(inbox.folder.appendingPathComponent("s2.ready"), "1")
        XCTAssertEqual(inbox.answer("s1"), "7")
        XCTAssertTrue(inbox.isListening("s2"))
        inbox.prune(keeping: ["s1"])
        XCTAssertFalse(inbox.isListening("s2"))
        XCTAssertEqual(inbox.answer("s1"), "7")
    }

    func testAddonStaysOutOfTheList() throws {
        let f = try Fixture()
        try f.addPlugin(ReloadAddon.pluginID)
        XCTAssertEqual(try f.inventory(.allProjects).items[.claude]?.listed, [])
    }
}

final class SidebarTests: XCTestCase {
    private func project(_ name: String, daysAgo: Double?) -> KnownProject {
        KnownProject(path: "/p/\(name)", lastUsed: daysAgo.map { Date(timeIntervalSinceReferenceDate: 1_000_000 - $0 * 86_400) })
    }

    func testListsTheTenMostRecentProjects() {
        let dated = (1...12).map { project("p\($0)", daysAgo: Double($0)) }
        let group = SidebarGroup(client: nil, projects: [project("b", daysAgo: nil), project("a", daysAgo: nil)] + dated.reversed())
        XCTAssertEqual(group.projects.map(\.name), dated.map(\.name) + ["a", "b"])

        let short = Array(dated.prefix(10))
        XCTAssertEqual(group.shown(open: true, all: false, selected: nil), short)
        XCTAssertEqual(group.shown(open: true, all: false, selected: "/p/p3"), short)
        XCTAssertEqual(group.shown(open: true, all: false, selected: "/p/a").map(\.name), short.map(\.name) + ["a"])
        XCTAssertEqual(group.shown(open: true, all: true, selected: nil).count, 14)
        XCTAssertEqual(group.shown(open: false, all: true, selected: "/p/a").map(\.name), ["a"])
        XCTAssertTrue(group.shown(open: false, all: false, selected: nil).isEmpty)
    }

    func testCountsOnlyWhatGlobalAndTheClientDoNotTurnOn() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["mcpServers": [
            "one": ["command": "one"], "two": ["command": "two"], "three": ["command": "three"],
        ]])
        try f.writeJSON(f.paths.claudeSettings, ["allowedMcpServers": []])
        let scope = Scope.project(f.project)
        func count() throws -> ProjectCount {
            ProjectCount(try f.inventory(scope), global: try f.inventory(.allProjects).loadedIDs)
        }
        func row(_ name: String) throws -> ToolItem {
            let items = try f.inventory(.allProjects).items[.claude] ?? []
            return try XCTUnwrap(items.first { $0.controls.contains { $0.liveNames.contains(name) } || $0.name.lowercased() == name }, "No \(name) in \(items.map(\.name))")
        }
        let before = try count()
        XCTAssertEqual(before.added(to: nil), 0)

        try f.engine.setItem(try row("one"), on: true, scope: .allProjects)
        try f.engine.turnOn([try row("two").id, try row("three").id], project: f.project)
        let after = try count()
        XCTAssertEqual(after.total, before.total + 3)
        XCTAssertEqual(after.added(to: nil), 2)
        var client = Client(name: "DBiz")
        client.usual = [try row("two").id]
        XCTAssertEqual(after.added(to: client), 1)
        XCTAssertEqual(after.badge(nil), "+2")

        try f.engine.setItem(try row("one"), on: false, scope: scope)
        let off = try count()
        XCTAssertEqual(off.off, [try row("one").id])
        XCTAssertEqual(off.badge(nil), "+2 −1")
        XCTAssertEqual(off.list(off.off), "One")

        // Off because it isn't set up at all is not the project's choice.
        let missing = ProjectCount(try f.inventory(scope), global: try f.inventory(.allProjects).loadedIDs.union(["mcp.elsewhere"]))
        XCTAssertEqual(missing.off, off.off)
    }

    func testASkillInBothFoldersCountsOnce() throws {
        let f = try Fixture()
        let before = try f.inventory(.project(f.project)).onCount
        for folder in [f.paths.userSkills, f.paths.projectSkills(f.project)] {
            let skill = folder.appendingPathComponent("twice")
            try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
            try Data("---\nname: twice\ndescription: Same skill\n---\n".utf8).write(to: skill.appendingPathComponent("SKILL.md"))
        }
        let here = try f.inventory(.project(f.project))
        XCTAssertEqual(here.onCount, before + 1)
        XCTAssertEqual(ProjectCount(here, global: try f.inventory(.allProjects).loadedIDs).added(to: nil), 0)
    }

    func testAMessageInAnOpenSessionCountsAsUse() throws {
        let f = try Fixture()
        let folder = f.paths.claudeSessions.appendingPathComponent("-p-app")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let session = folder.appendingPathComponent("a.jsonl")
        try Data().write(to: session)
        let (started, written) = (Date(timeIntervalSince1970: 1_000_000), Date(timeIntervalSince1970: 2_000_000))
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: session.path)
        try FileManager.default.setAttributes([.modificationDate: started], ofItemAtPath: folder.path)
        XCTAssertEqual(f.paths.lastUsed("/p/app"), started)
        XCTAssertEqual(f.paths.lastActive("/p/app"), written)
        XCTAssertNil(f.paths.lastActive("/p/none"))
    }
}

extension Array where Element == ToolItem {
    /// Without computer use and Chrome, which every Claude list has.
    var listed: [ToolItem] { filter { !$0.isBuiltin } }
}

final class BuiltinServerTests: XCTestCase {
    private func row(_ f: Fixture, _ builtin: ClaudeBuiltin, _ scope: Scope) throws -> ToolItem {
        try XCTUnwrap((try f.inventory(scope).items[.claude] ?? []).first { $0.id == "claude.builtin.\(builtin.rawValue)" })
    }

    private func entry(_ f: Fixture) throws -> [String: Any] {
        try (f.settings(f.paths.claudeJson)["projects"] as? [String: [String: Any]])?[f.project] ?? [:]
    }

    func testComputerUseIsSwitchedPerProject() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["projects": [f.project: ["disabledMcpServers": ["computer-use", "other"], "keep": 1]]])
        try f.writeJSON(f.paths.claudeSettings, ["allowedMcpServers": []])
        let scope = Scope.project(f.project)
        XCTAssertNotNil(try row(f, .computerUse, .allProjects).lock, "There's no switch for every project")
        XCTAssertFalse(try row(f, .computerUse, scope).on)

        try f.engine.setItem(try row(f, .computerUse, scope), on: true, scope: scope)
        let change = f.writer.finishChange()
        XCTAssertTrue(try row(f, .computerUse, scope).on)
        XCTAssertEqual(try entry(f)["enabledMcpServers"] as? [String], ["computer-use"])
        XCTAssertEqual(try entry(f)["disabledMcpServers"] as? [String], ["other"])
        XCTAssertEqual(try entry(f)["keep"] as? Int, 1)
        let local = try f.settings(f.paths.claudeLocal(f.project))
        XCTAssertEqual(local["allowedMcpServers"] as? [[String: String]], [["serverName": "computer-use"]])
        XCTAssertEqual(ProjectCount(try f.inventory(scope), global: try f.inventory(.allProjects).loadedIDs).added(to: nil), 1)

        try f.writer.undo(change)
        XCTAssertFalse(try row(f, .computerUse, scope).on)
        XCTAssertEqual(try Set(entry(f)["disabledMcpServers"] as? [String] ?? []), ["computer-use", "other"])

        try f.engine.setItem(try row(f, .computerUse, scope), on: true, scope: scope)
        try f.engine.resetItem(try row(f, .computerUse, scope), scope: scope)
        XCTAssertFalse(try row(f, .computerUse, scope).on)
        XCTAssertEqual(try entry(f)["enabledMcpServers"] as? [String], [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.paths.claudeLocal(f.project).path))
    }

    func testChromeIsOneSwitchThatAProjectCanOnlyTurnOff() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["other": true])
        let scope = Scope.project(f.project)
        XCTAssertFalse(try row(f, .chrome, .allProjects).on)
        XCTAssertNotNil(try row(f, .chrome, scope).lock, "A project can't turn it on")

        try f.engine.setItem(try row(f, .chrome, .allProjects), on: true, scope: .allProjects)
        let global = try f.settings(f.paths.claudeJson)
        XCTAssertEqual(global[ClaudeBuiltin.chromeDefaultKey] as? Bool, true)
        XCTAssertEqual(global["other"] as? Bool, true)
        XCTAssertTrue(try row(f, .chrome, scope).on)
        XCTAssertNil(try row(f, .chrome, scope).lock)

        try f.engine.setItem(try row(f, .chrome, scope), on: false, scope: scope)
        XCTAssertFalse(try row(f, .chrome, scope).on)
        XCTAssertTrue(try row(f, .chrome, .allProjects).on)
        let local = try f.settings(f.paths.claudeLocal(f.project))
        XCTAssertEqual(local["deniedMcpServers"] as? [[String: String]], [["serverName": "claude-in-chrome"]])

        try f.engine.resetItem(try row(f, .chrome, scope), scope: scope)
        XCTAssertTrue(try row(f, .chrome, scope).on)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.paths.claudeLocal(f.project).path))
    }
}

final class LiveReloadTests: XCTestCase {
    private let computerUse = ClaudeBuiltin.computerUse.rawValue
    private let chrome = ClaudeBuiltin.chrome.rawValue

    private func row(_ f: Fixture, _ builtin: ClaudeBuiltin, _ scope: Scope) throws -> ToolItem {
        try XCTUnwrap((try f.inventory(scope).items[.claude] ?? []).first { $0.id == "claude.builtin.\(builtin.rawValue)" })
    }

    /// An open session in the fixture's project, run by this test's parent process.
    private func openSession(_ f: Fixture, addon: String? = ReloadAddon.version) throws {
        try f.writeJSON(f.paths.openSessions.appendingPathComponent("1.json"), [
            "pid": Int(getppid()), "sessionId": "s1", "cwd": f.project, "updatedAt": 1000, "kind": "interactive",
        ])
        if let addon { try f.write(ReloadAddon.inbox(f.paths).appendingPathComponent("s1.ready"), addon) }
    }

    private func request(_ f: Fixture) throws -> ReloadRequest {
        try JSONDecoder().decode(ReloadRequest.self, from: Data(contentsOf: ReloadAddon.inbox(f.paths).appendingPathComponent("s1.json")))
    }

    func testComputerUseNeverLeavesBySlashDisable() throws {
        var none = LoadedSet(), both = LoadedSet()
        both.builtins = [computerUse, chrome]
        let on = try XCTUnwrap(ReloadRequest.between(none, both, id: "1"))
        XCTAssertEqual(Set(on.run.map(\.args)), ["enable \(computerUse)", "enable \(chrome)"])
        XCTAssertTrue(on.enablesComputerUse)
        XCTAssertEqual(on.disabled, [])

        let off = try XCTUnwrap(ReloadRequest.between(both, none, id: "2"))
        XCTAssertEqual(off.run, [.init(command: "mcp", args: "disable \(chrome)")], "That would turn it off in every project")
        XCTAssertEqual(off.block, [computerUse])
        XCTAssertEqual(off.disabled, [chrome])

        let back = try XCTUnwrap(ReloadRequest.between(none, both, id: "3", blocked: [computerUse]))
        XCTAssertEqual(back.unblock, [computerUse])
        XCTAssertFalse(back.enablesComputerUse, "It's still connected, only refused")
        none.servers = ["a"]
        XCTAssertFalse(try XCTUnwrap(ReloadRequest.between(LoadedSet(), none, id: "4")).needsBuiltins)
    }

    func testTurningComputerUseOnReachesTheSessionAndPutsTheAccountKeyBack() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["projects": [f.project: [:]]])
        try f.writeJSON(f.paths.claudeSettings, ["allowedMcpServers": []])
        try openSession(f)
        let scope = Scope.project(f.project)
        let reload = SessionReload(paths: f.paths, state: f.engine.state)
        var baseline: [OpenSession: LoadedSet] = [:]
        reload.addBaseline(to: &baseline)

        try f.engine.setItem(try row(f, .computerUse, scope), on: true, scope: scope)
        let sent = reload.send(from: baseline)
        XCTAssertEqual(sent.status.waiting, 1)
        XCTAssertEqual(try request(f).run, [.init(command: "mcp", args: "enable \(computerUse)")])
        XCTAssertEqual(PendingReloads(paths: f.paths).load().count, 1)

        // What `/mcp enable computer-use` does in the session, then its answer.
        var json = try f.settings(f.paths.claudeJson)
        json[ClaudeBuiltin.computerUseChoicesKey] = ["org:me": "on"]
        try f.writeJSON(f.paths.claudeJson, json)
        try f.write(ReloadAddon.inbox(f.paths).appendingPathComponent("s1.done"), try request(f).id)

        XCTAssertEqual(reload.collect(), [try request(f).id: true])
        XCTAssertNil(try f.settings(f.paths.claudeJson)[ClaudeBuiltin.computerUseChoicesKey])
        XCTAssertTrue(PendingReloads(paths: f.paths).load().isEmpty)
        XCTAssertTrue(try row(f, .computerUse, scope).on)

        // Off again: nothing to run, the session refuses its tools from now on.
        var again: [OpenSession: LoadedSet] = [:]
        reload.addBaseline(to: &again)
        try f.engine.setItem(try row(f, .computerUse, scope), on: false, scope: scope)
        let off = reload.send(from: again)
        XCTAssertEqual(off.status.reloaded, 1)
        XCTAssertEqual(ReloadInbox(folder: ReloadAddon.inbox(f.paths)).blocked("s1"), [computerUse])
        XCTAssertTrue(PendingReloads(paths: f.paths).load().isEmpty)
    }

    func testAnOlderAddonCantTakeComputerUse() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["projects": [f.project: [:]]])
        try openSession(f, addon: "1")
        let scope = Scope.project(f.project)
        let reload = SessionReload(paths: f.paths, state: f.engine.state)
        var baseline: [OpenSession: LoadedSet] = [:]
        reload.addBaseline(to: &baseline)
        try f.engine.setItem(try row(f, .computerUse, scope), on: true, scope: scope)
        XCTAssertEqual(reload.send(from: baseline).status, .init(reloaded: 0, waiting: 0, unreachable: 1))
    }

    func testOffEverywhereFromSlashMcpLocksTheRow() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, [
            ClaudeBuiltin.computerUseChoicesKey: ["org:me": "off"],
            "projects": [f.project: ["enabledMcpServers": [computerUse]]],
        ])
        let item = try row(f, .computerUse, .project(f.project))
        XCTAssertFalse(item.on)
        XCTAssertTrue(item.lock?.reason.contains("/mcp") == true)
    }

    // MARK: The command

    private func run(_ f: Fixture, _ arguments: String...) -> (code: Int32, text: String, errors: String) {
        var output = LoadoutCommand.Output()
        // Only the test process and its parent, where openSession puts the session, so
        // the agent running the suite (Claude, Codex…) can't change what's tested.
        let processes = {
            ProcessList(entries: [
                getpid(): .init(pid: getpid(), parent: getppid(), args: "xctest"),
                getppid(): .init(pid: getppid(), parent: 1, args: "swift-test"),
            ])
        }
        let code = LoadoutCommand.run(arguments, home: f.home, output: &output, processes: processes)
        return (code, output.text, output.errors)
    }

    func testCommandChangesTheProjectItRunsIn() throws {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["mcpServers": ["figma-local": ["command": "x"], "figma-remote": ["command": "y"], "slack": ["command": "z"]]])
        try f.writeJSON(f.paths.claudeSettings, ["allowedMcpServers": []])
        try openSession(f)

        let status = run(f, "status")
        XCTAssertEqual(status.code, 0)
        XCTAssertTrue(status.text.contains("Claude Code in \(f.project)"), status.text)
        XCTAssertTrue(status.text.contains("off Computer use"), status.text)

        XCTAssertEqual(run(f, "on", "figma").code, 1, "Two rows match")
        XCTAssertTrue(run(f, "on", "figma").errors.contains("Figma Local"))
        XCTAssertTrue(run(f, "on", "nothing").errors.contains("Nothing called"))

        let on = run(f, "on", "slack", "--no-wait")
        XCTAssertEqual(on.code, 0, on.errors)
        XCTAssertTrue(on.text.contains("is on in app"), on.text)
        XCTAssertTrue(on.text.contains("1 open Claude session reloaded"), "A newly allowed server arrives by itself: \(on.text)")
        let item = try XCTUnwrap(try f.inventory(.project(f.project)).items[.claude]?.first { $0.name == "Slack" })
        XCTAssertTrue(item.on)
        XCTAssertFalse(try XCTUnwrap(try f.inventory(.allProjects).items[.claude]?.first { $0.name == "Slack" }).on, "Only this project")

        XCTAssertEqual(run(f, "follow", "slack", "--global").code, 1)
        XCTAssertEqual(run(f, "on", "computer use", "--global").code, 1, "Locked on Global")
        XCTAssertEqual(run(f, "follow", "slack", "--no-wait").code, 0)
        XCTAssertFalse(try XCTUnwrap(try f.inventory(.project(f.project)).items[.claude]?.first { $0.name == "Slack" }).on)
    }

    func testProjectPathIsTheOneClaudeCodeUses() {
        XCTAssertEqual(LoadoutCommand.realPath("/tmp"), "/private/tmp")
        XCTAssertEqual(LoadoutCommand.realPath("/no/such/place/"), "/no/such/place")
    }

    func testOtherToolsSessionsAreFoundByProgram() {
        func entry(_ args: String) -> ProcessList.Entry { .init(pid: 2, parent: 1, args: args) }
        XCTAssertEqual(OtherSessions.harness(of: entry("/opt/x/vendor/codex/codex --yolo")), .codex)
        XCTAssertNil(OtherSessions.harness(of: entry("/opt/x/codex app-server --listen unix://")))
        XCTAssertNil(OtherSessions.harness(of: entry("node /usr/local/bin/codex")), "The launcher; its child is the session")
        XCTAssertEqual(OtherSessions.harness(of: entry("/Users/me/.local/bin/agy")), .antigravity)
        XCTAssertEqual(OtherSessions.harness(of: entry("node /Users/me/.local/share/cursor-agent")), .cursor)
        XCTAssertNil(OtherSessions.harness(of: entry("/Applications/Cursor.app/Contents/MacOS/Cursor")))
        let sessions = [OtherSessions.Session(harness: .codex, pid: 1, folder: "/w/app/src"), .init(harness: .codex, pid: 2, folder: "/w/apple")]
        XCTAssertEqual(OtherSessions.affected(by: .codex, in: .project("/w/app"), sessions: sessions).map(\.pid), [1])
        XCTAssertEqual(OtherSessions.affected(by: .codex, in: .allProjects, sessions: sessions).count, 2)
    }
}

final class BroadRuleTests: XCTestCase {
    private func fixture(_ settings: [String: Any]) throws -> Fixture {
        let f = try Fixture()
        try f.writeJSON(f.paths.claudeJson, ["mcpServers": [
            "figma": ["type": "http", "url": figma],
            "slack": ["type": "http", "url": "https://mcp.slack.com/mcp"],
        ]])
        try f.writeJSON(f.paths.claudeSettings, settings)
        return f
    }

    func testTurningOneOffKeepsTheOthersABroadRuleAllowed() throws {
        let f = try fixture(["allowedMcpServers": [["serverUrl": "https://*/*"]]])
        XCTAssertTrue(try f.item("Slack", .allProjects).on)
        try f.engine.setItem(try f.item("Figma", .allProjects), on: false, scope: .allProjects)
        XCTAssertFalse(try f.item("Figma", .allProjects).on)
        XCTAssertTrue(try f.item("Slack", .allProjects).on)
    }

    func testTurningOneOnKeepsTheOthersABroadRuleBlocked() throws {
        let f = try fixture(["allowedMcpServers": [["serverUrl": "https://*/*"]]])
        try f.writeJSON(f.paths.claudeLocal(f.project), ["deniedMcpServers": [["serverUrl": "https://*/*"]]])
        let scope = Scope.project(f.project)
        XCTAssertFalse(try f.item("Slack", scope).on)
        try f.engine.setItem(try f.item("Figma", scope), on: true, scope: scope)
        XCTAssertTrue(try f.item("Figma", scope).on)
        XCTAssertFalse(try f.item("Slack", scope).on)
    }
}
