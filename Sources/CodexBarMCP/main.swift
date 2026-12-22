import Foundation
import MCP

let server = Server(name: "CodexBar-MCP", version: "0.1.0")
await server.addTool(
    Tool(
        name: "get_usage",
        description: "Read quota and CodexBar's own pace estimates for enabled providers, or one provider. No identities or credentials are returned.",
        inputSchema: [
            "type": "object",
            "properties": [
                "provider": ["type": "string", "pattern": "^[a-z0-9][a-z0-9_-]{0,63}$"]
            ],
            "additionalProperties": false,
        ],
        annotations: [.readOnly(true), .nonDestructive, .openWorld(true)],
        outputSchema: [
            "type": "object",
            "properties": [
                "providers": ["type": "array", "items": ["type": "object"]],
                "error": ["type": "string"],
            ],
            "required": ["providers"],
            "additionalProperties": false,
        ]
    )
) { arguments, _ in
    let value: Value
    if arguments.keys.contains(where: { $0 != "provider" })
        || (arguments["provider"] != nil && arguments["provider"]?.stringValue == nil) {
        value = failure("invalid_provider")
    } else {
        value = await Task.detached {
            getUsage(provider: arguments["provider"]?.stringValue)
        }.value
    }
    let text = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    return .structured(value, content: [.text(text, annotations: nil, meta: nil)])
}

do {
    try await server.start(transport: StdioTransport())
    try await server.waitUntilFinished()
} catch {
    FileHandle.standardError.write(Data("CodexBar-MCP: stdio transport closed with an error.\n".utf8))
    exit(1)
}
