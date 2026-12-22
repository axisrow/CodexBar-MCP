# CodexBar-MCP

Local stdio MCP bridge over the original [CodexBar CLI](https://github.com/steipete/CodexBar/blob/main/docs/cli.md). It neither implements providers nor calculates pace. Install or update CodexBar separately to inherit new providers and behavior. Every query resolves `codexbar` from the process PATH (absolute directories only); an in-place CLI update takes effect on the next query, with no MCP rebuild. No CLI is copied, bundled, or updated by this project. New provider IDs, extra quota windows, and pace rows with the same schema pass through.

## Build and run

Requires Swift 6.2.3+, macOS 15+ or a compatible Linux (glibc) Swift installation, and `codexbar` on PATH. The package pins the official [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk/tree/1.0.0) at 1.0.0. SwiftPM downloads the SDK's dependencies on first build; no Python, UI, HTTP server, or global installation is needed.

```sh
swift build -c release
"$(swift build -c release --show-bin-path)/codexbar-mcp"
```

Use the executable's absolute path as a stdio command in your client. GUI clients may need a PATH that includes CodexBar (e.g. `/opt/homebrew/bin` on Apple Silicon). To follow Mac app updates, use the app's CLI symlink to `CodexBar.app/Contents/Helpers/CodexBarCLI`, not a separate copied binary. This prototype does not register itself in any client. On Linux, run the same build command and install the Linux CodexBar CLI; available providers/sources remain platform-dependent. A Windows client can in principle invoke the Linux binary via `wsl.exe --exec /path/to/codexbar-mcp`. CodexBar and its provider authentication must also work inside that Linux environment; Windows credentials are not automatically inherited. Native Windows and WSL2 are not tested here.

## Tool

- `get_usage({})` invokes `codexbar usage --format json --no-credits`. Default selection follows CodexBar's enabled settings.
- `get_usage({"provider":"zai"})` adds `--provider zai`. IDs are validated; bulk selectors `all` and `both` are rejected.

Returns provider IDs, recognized source labels, quota windows, sample time, and CodexBar's pace estimates in structured JSON and a matching fallback text block. Unknown/missing fields stay absent; unavailable measurements are not invented. If a CLI update changes the format, the bridge returns `invalid_response` (or provider-local `usage_unavailable` when no recognizable measurements were provided) instead of guessing. Account identities, free-form descriptions, credentials, costs, and raw errors are never returned or written to disk. A partial response may contain provider rows plus a short error category. The bridge stops waiting after 25 seconds. CodexBar still controls its configured data acquisition behavior, including upstream fallbacks; this bridge does not change settings or sign in.

## Tests

```sh
swift test
```

Standard debug build tests use synthetic GLM and Codex CLI fixtures and connect to the built executable through a real SDK stdio session. No provider is contacted by the tests.
