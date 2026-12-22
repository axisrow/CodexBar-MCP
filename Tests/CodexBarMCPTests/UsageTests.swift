import Foundation
import MCP
import Testing
@testable import CodexBarMCP

private let fixture = """
[
  {"provider":"zai","source":"api","usage":{"primary":{"usedPercent":84,"windowMinutes":300,"resetsAt":"2030-01-02T15:00:00Z"},"updatedAt":"2030-01-02T14:00:00Z","accountEmail":"secret@example.test"},"pace":{"primary":{"stage":"onTrack","deltaPercent":4,"expectedUsedPercent":80,"willLastToReset":false,"etaSeconds":2760,"summary":"secret@example.test"}},"credits":{"user":"secret@example.test"}},
  {"provider":"codex","source":"oauth","usage":{"secondary":{"usedPercent":25,"windowMinutes":10080,"resetsAt":"2030-01-08T14:00:00Z"},"updatedAt":"2030-01-02T14:00:00Z","identity":{"accountEmail":"secret@example.test"},"extraRateWindows":[{"id":"spark-weekly","label":"secret@example.test","usageKnown":false,"window":{"usedPercent":100,"windowMinutes":10080,"resetsAt":"2030-01-02T15:00:00Z"}}]},"pace":{"secondary":{"stage":"slightlyAhead","deltaPercent":4,"expectedUsedPercent":14,"willLastToReset":false,"etaSeconds":200000}},"openaiDashboard":{"signedInEmail":"secret@example.test"}}
]
"""

struct UsageTests {
    @Test func testDefaultAndOneProvider() {
        let base = ["codexbar", "usage", "--format", "json", "--no-credits"]
        #expect(Usage.arguments(provider: nil) == base)
        #expect(Usage.arguments(provider: "zai") == base + ["--provider", "zai"])
        #expect(Usage.arguments(provider: "future-provider") == base + ["--provider", "future-provider"])
        for input in ["all", "both", "All", "--help", "zai; echo nope", "x/y", "zai\n"] {
            #expect(Usage.arguments(provider: input) == nil)
        }
    }

    @Test func testSanitizesGLMAndCodexAndPreservesPace() throws {
        let value = Usage.response(data: Data(fixture.utf8), exit: 0)
        let providers = try #require(value.objectValue?["providers"]?.arrayValue)
        #expect(providers.compactMap { $0.objectValue?["provider"]?.stringValue } == ["zai", "codex"])
        let glm = providers[0].objectValue
        let glmPace = glm?["pace"]?.objectValue?["primary"]?.objectValue
        #expect(glmPace?["etaSeconds"] == 2760)
        #expect(glmPace?["willLastToReset"] == false)
        #expect(glm?["usage"]?.objectValue?["updatedAt"] == "2030-01-02T14:00:00Z")
        let codex = providers[1].objectValue
        #expect(codex?["pace"]?.objectValue?["secondary"]?.objectValue?["etaSeconds"] == 200000)
        let extra = codex?["usage"]?.objectValue?["extraRateWindows"]?.arrayValue?.first?.objectValue
        #expect(extra?["id"] == "spark-weekly")
        #expect(extra?["window"]?.objectValue?["usageKnown"] == false)
        #expect(extra?["window"]?.objectValue?["usedPercent"] == nil)
        #expect(!(String(decoding: try JSONEncoder().encode(value), as: UTF8.self).contains("secret")))
    }

    @Test func testCategorizesErrorsSafelyAndPreservesPartialResults() {
        #expect(Usage.response(data: Data("secret".utf8), exit: 0) == failure("invalid_response"))
        #expect(Usage.response(data: Data(), exit: 127) == failure("codexbar_not_found"))
        let partial = Usage.response(
            data: Data(#"[{"provider":"codex","error":"secret@example.test"}]"#.utf8), exit: 2
        )
        let partialExpected: Value = [
            "providers": [["provider": "codex", "error": "provider_error"]],
            "error": "provider_unavailable",
        ]
        #expect(partial == partialExpected)
        let changedSchema = Usage.response(data: Data(
            #"[{"provider":"codex","usage":{"updatedAt":"2030-01-02T14:00:00Z","newShape":{"meter":1}}}]"#.utf8
        ), exit: 0)
        let unavailable = changedSchema.objectValue?["providers"]?.arrayValue?.first?.objectValue
        #expect(unavailable?["error"] == "usage_unavailable")
        #expect(unavailable?["usage"] == nil)
    }

    @Test func testSDKOverRealStdio() async throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let serverPath = package.appendingPathComponent(".build/debug/codexbar-mcp")
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let fake = temporary.appendingPathComponent("codexbar")
        let fixtureCommand = """
        #!/bin/sh
        [ "$1 $2 $3 $4" = "usage --format json --no-credits" ] || exit 1
        if [ "$#" -eq 6 ]; then
          [ "$5 $6" = "--provider zai" ] || exit 1
          printf '%s\\n' '{"provider":"zai","pace":{"primary":{"etaSeconds":2760}}}'
        else
          cat <<'JSON'
        \(fixture)
        JSON
        fi
        """
        try Data(fixtureCommand.utf8).write(to: fake)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        let relative = temporary.appendingPathComponent("relative")
        try FileManager.default.createDirectory(at: relative, withIntermediateDirectories: false)
        let shadow = relative.appendingPathComponent("codexbar")
        try Data("#!/bin/sh\nexit 8\n".utf8).write(to: shadow)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shadow.path)
        let toServer = Pipe()
        let fromServer = Pipe()
        let process = Process()
        process.executableURL = serverPath
        process.currentDirectoryURL = temporary
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "relative::" + temporary.path + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment
        process.standardInput = toServer
        process.standardOutput = fromServer
        try process.run()
        defer {
            try? toServer.fileHandleForWriting.close()
            try? fromServer.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }
        let transport = StdioTransport(
            input: .init(rawValue: fromServer.fileHandleForReading.fileDescriptor),
            output: .init(rawValue: toServer.fileHandleForWriting.fileDescriptor)
        )
        let client = Client(name: "CodexBar-MCP tests", version: "0.1.0")
        try await client.connect(transport: transport)
        let tools = try await client.listTools().tools
        #expect(tools.map(\.name) == ["get_usage"])
        #expect(tools.first?.annotations.readOnlyHint == true)
        for (arguments, expected): ([String: Value], [String]) in [
            ([:], ["zai", "codex"]), (["provider": "zai"], ["zai"])
        ] {
            let result = try await client.callTool(name: "get_usage", arguments: arguments)
            #expect(!(result.isError))
            let structured = try #require(result.structuredContent)
            let actual = structured.objectValue?["providers"]?.arrayValue?.compactMap {
                $0.objectValue?["provider"]?.stringValue
            }
            #expect(actual == expected)
            let text = try #require(result.content.first?.textValue)
            #expect(try JSONDecoder().decode(Value.self, from: Data(text.utf8)) == structured)
            #expect(!(text.contains("secret")))
        }
        let rejected = try await client.callTool(name: "get_usage", arguments: ["provider": "all"])
        #expect(rejected.structuredContent == failure("invalid_provider"))
        // Replace the executable in place while the MCP server stays alive.
        let updatedCLI = #"""
        #!/bin/sh
        printf '%s\n' '{"provider":"future-provider","usage":{"extraRateWindows":[{"id":"future-quota","window":{"usedPercent":11,"windowMinutes":900}}]},"pace":{"future-quota":{"stage":"onTrack","etaSeconds":1200}}}'
        """#
        try Data(updatedCLI.utf8).write(to: fake, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        let updated = try await client.callTool(name: "get_usage", arguments: [:])
        let newProvider = updated.structuredContent?.objectValue?["providers"]?.arrayValue?.first?.objectValue
        #expect(newProvider?["provider"] == "future-provider")
        #expect(newProvider?["pace"]?.objectValue?["future-quota"]?.objectValue?["etaSeconds"] == 1200)
        let extra = newProvider?["usage"]?.objectValue?["extraRateWindows"]?.arrayValue?.first?.objectValue
        #expect(extra?["id"] == "future-quota")
        #expect(extra?["window"]?.objectValue?["usedPercent"] == 11)
        await client.disconnect()
    }
}
